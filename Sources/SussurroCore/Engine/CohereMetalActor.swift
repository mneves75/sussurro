import CohereMetal
import Foundation

public enum CohereActorError: LocalizedError {
    case missingModel(String)
    case emptyAudio
    case unsupportedAlignment(String)

    public var errorDescription: String? {
        switch self {
        case let .missingModel(path):
            "Cohere Transcribe weights not found at \(path). Run tools/export.py in ~/dev/cohere-metal first."
        case .emptyAudio:
            "No audible speech samples to transcribe."
        case let .unsupportedAlignment(reason):
            reason
        }
    }
}

public actor CohereMetalActor: TranscriptionEngine {
    private enum LoadedBackend {
        case standard(CohereMetal.Engine)
        case compact(CohereMetal.CompactEngine)
    }

    private struct IndexMetadata: Decodable {
        struct ConfigMeta: Decodable {
            struct EncoderMeta: Decodable {
                let layers: Int?
                let dim: Int?
            }
            let encoder: EncoderMeta?
        }
        struct TensorMeta: Decodable {
            let dtype: String
        }
        let config: ConfigMeta?
        let tensors: [String: TensorMeta]?
    }

    private var folderURL: URL
    private var backend: LoadedBackend?
    private var activeQuantization: QuantizationMode?
    private var activeEncoder: EncoderPreference?
    private var activeBundleKind: ModelBundleKind?
    private var cachedRuntimeInfo: LoadedEngineInfo?
    private var beamSearchEnabled = false
    private var currentStatus: EngineStatus = .unloaded
    private var isInferencing = false

    public init(folderURL: URL? = nil) {
        if let folderURL {
            self.folderURL = folderURL
            return
        }
        #if os(macOS)
        let canonical = Self.defaultModelFolder(for: .nano)
        if Self.inspectModelFolder(canonical).hasRequiredWeights {
            self.folderURL = canonical
        } else {
            self.folderURL = Self.bestAvailableModelFolder().folderURL
        }
        #else
        self.folderURL = Self.bestAvailableModelFolder().folderURL
        #endif
    }

    /// Resolves the canonical storage folder for a Cohere Metal model variant without using volatile `Caches` on iOS.
    public static func defaultModelFolder(for variant: ModelVariant = .nano) -> URL {
        let env = ProcessInfo.processInfo.environment
        if variant == .nano, let override = env["COHERE_METAL_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        if variant == .nanoCompact, let override = env["COHERE_METAL_COMPACT"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }

        #if os(macOS)
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/cohere-metal/\(variant.defaultSubdirectory)", isDirectory: true)
        #else
        if let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: CohereCoreMLModelStore.appGroupIdentifier
        ) {
            let groupFolder = container.appendingPathComponent("cohere-metal/\(variant.defaultSubdirectory)", isDirectory: true)
            if inspectModelFolder(groupFolder).hasRequiredWeights {
                return groupFolder
            }
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("cohere-metal/\(variant.defaultSubdirectory)", isDirectory: true)
        #endif
    }

    /// Returns the bundled `BundledModel/` folder inside `bundle` when complete weights are shipped with the app.
    public static func bundledModelFolder(in bundle: Bundle = .main) -> URL? {
        guard let resourceURL = bundle.resourceURL else { return nil }
        let candidate = resourceURL.appendingPathComponent("BundledModel", isDirectory: true)
        guard inspectModelFolder(candidate).hasRequiredWeights else { return nil }
        return candidate
    }

    /// Total byte size of files inside the bundled model folder, if present.
    public static func bundledModelSizeBytes(in bundle: Bundle = .main) -> Int64? {
        guard let folder = bundledModelFolder(in: bundle),
              let items = try? FileManager.default.contentsOfDirectory(
                  at: folder,
                  includingPropertiesForKeys: [.fileSizeKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return nil
        }
        let total = items.reduce(into: Int64(0)) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            sum += Int64(size)
        }
        return total > 0 ? total : nil
    }

    /// Returns the first installed Metal bundle in preference order, checking app-bundled weights too.
    public static func bestAvailableModelFolder(
        preferred order: [ModelVariant] = [.nanoQ8, .nanoCompact, .nano, .full215B]
    ) -> ModelFolderStatus {
        for variant in order {
            let status = inspectModelFolder(defaultModelFolder(for: variant))
            if status.hasRequiredWeights {
                return status
            }
        }
        if let bundled = bundledModelFolder() {
            return inspectModelFolder(bundled)
        }
        return inspectModelFolder(defaultModelFolder(for: .nano))
    }

    public static func inspectModelFolder(_ folder: URL? = nil) -> ModelFolderStatus {
        let resolvedFolder = folder ?? defaultModelFolder(for: .nano)
        let fm = FileManager.default

        let compactJSON = resolvedFolder.appendingPathComponent("compact.json")
        let compactBin = resolvedFolder.appendingPathComponent("weights.compact.bin")
        let indexURL = resolvedFolder.appendingPathComponent("index.json")

        let isCompactCandidate = fm.fileExists(atPath: compactJSON.path)
            || fm.fileExists(atPath: compactBin.path)
            || (resolvedFolder.lastPathComponent.contains("compact") && !fm.fileExists(atPath: indexURL.path))

        if isCompactCandidate {
            let required = ["compact.json", "weights.compact.bin", "vocab.json"]
            let missing = required.filter { !fm.fileExists(atPath: resolvedFolder.appendingPathComponent($0).path) }
            // cohere-metal's beam kernel reads only a Q4 or trellis-coded decoder embedding.
            let embed = (try? Data(contentsOf: compactJSON))
                .flatMap { try? JSONDecoder().decode(IndexMetadata.self, from: $0) }?
                .tensors?["dec.embed"]?.dtype ?? ""
            return ModelFolderStatus(
                folderURL: resolvedFolder,
                hasRequiredWeights: missing.isEmpty,
                hasNeuralEngineEncoder: false,
                missingFiles: missing,
                hasWordTimestamps: false,
                bundleKind: .compact3Bit,
                hasPreQuantizedDecoder: true,
                decoderSupportsBeam: embed == "q4_g32" || embed.hasPrefix("tr")
            )
        }

        let required = ["weights.bin", "index.json", "vocab.json"]
        let missing = required.filter { !fm.fileExists(atPath: resolvedFolder.appendingPathComponent($0).path) }

        let metadata: IndexMetadata? = {
            guard fm.fileExists(atPath: indexURL.path),
                  let data = try? Data(contentsOf: indexURL) else { return nil }
            return try? JSONDecoder().decode(IndexMetadata.self, from: data)
        }()

        let encDim = metadata?.config?.encoder?.dim
        let encLayers = metadata?.config?.encoder?.layers
        let is215B = (encDim == 1280) || (encLayers == 48)

        let tensors = metadata?.tensors ?? [:]
        let dec0Matrices = [
            "dec.0.self.qkv.w", "dec.0.self.o.w",
            "dec.0.cross.q.w", "dec.0.cross.o.w",
            "dec.0.mlp.gu.w", "dec.0.mlp.down.w"
        ]
        let hasPreQuantizedDecoder = dec0Matrices.contains { name in
            guard let dtype = tensors[name]?.dtype else { return false }
            return dtype == "i8" || dtype == "q4"
        }
        let hasQuantizedEncoder = tensors["enc.0.ff1.gu.w"]?.dtype == "i8"

        let bundleKind: ModelBundleKind = if is215B {
            .full215B
        } else if hasQuantizedEncoder || hasPreQuantizedDecoder {
            .quantized
        } else {
            .standardFP16
        }

        let hasAlignmentFile = fm.fileExists(atPath: resolvedFolder.appendingPathComponent("alignment.json").path)
        let hasAlignmentHead = tensors["align.ctc.w"] != nil
        let hasWordTimestamps = hasAlignmentFile && hasAlignmentHead
        let hasANE = !is215B && fm.fileExists(atPath: resolvedFolder.appendingPathComponent("encoder.mlmodelc").path)

        return ModelFolderStatus(
            folderURL: resolvedFolder,
            hasRequiredWeights: missing.isEmpty,
            hasNeuralEngineEncoder: hasANE,
            missingFiles: missing,
            hasWordTimestamps: hasWordTimestamps,
            bundleKind: bundleKind,
            hasPreQuantizedDecoder: hasPreQuantizedDecoder
        )
    }

    public func status() async -> EngineStatus {
        let check = Self.inspectModelFolder(folderURL)
        if !check.hasRequiredWeights {
            return .missingModel(path: folderURL.path)
        }
        return currentStatus
    }

    public func setModelFolder(_ folderURL: URL) async {
        guard self.folderURL.standardizedFileURL != folderURL.standardizedFileURL else { return }
        await unload()
        self.folderURL = folderURL
    }

    public func setBeamSearchEnabled(_ enabled: Bool) async {
        beamSearchEnabled = enabled
    }

    public func loadedEngineInfo() async -> LoadedEngineInfo? {
        cachedRuntimeInfo
    }

    public func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {
        _ = try ensureBackend(quantization: quantization, encoder: encoder)
    }

    public func keepWarm() async {
        guard !isInferencing, case let .standard(engine) = backend else { return }
        try? engine.keepWarm()
    }

    public func unload() async {
        backend = nil
        activeQuantization = nil
        activeEncoder = nil
        activeBundleKind = nil
        cachedRuntimeInfo = nil
        currentStatus = .unloaded
    }

    public func align(samples: [Float], text: String, language: SupportedLanguage) async throws -> [TimedWord] {
        guard !samples.isEmpty else {
            throw CohereActorError.emptyAudio
        }
        guard language.supportsWordTimestamps else {
            throw CohereActorError.unsupportedAlignment("Word timestamps are not supported for \(language.displayName).")
        }
        let check = Self.inspectModelFolder(folderURL)
        guard check.hasWordTimestamps else {
            throw CohereActorError.unsupportedAlignment("Forced alignment requires a Nano bundle exported with alignment heads.")
        }

        let loaded = try ensureBackend(quantization: activeQuantization ?? .int4, encoder: .gpu)
        guard case let .standard(engine) = loaded else {
            throw CohereActorError.unsupportedAlignment("Forced alignment is not supported on the 3-bit compact model.")
        }

        isInferencing = true
        defer { isInferencing = false }

        let (words, _, _, alignError) = try engine.align(samples, text: text, language: language.rawValue)
        if words.isEmpty, let alignError, !alignError.isEmpty {
            throw CohereActorError.unsupportedAlignment(alignError)
        }
        return words.map { TimedWord(text: $0.text, start: $0.start, end: $0.end) }
    }

    public func transcribe(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        guard !samples.isEmpty else {
            throw CohereActorError.emptyAudio
        }
        let check = Self.inspectModelFolder(folderURL)
        let loaded = try ensureBackend(quantization: quantization, encoder: encoder)
        isInferencing = true
        defer { isInferencing = false }

        let resolvedBackend = activeEncoder ?? encoder
        let effectiveTimestamps = timestamps
            && language.supportsWordTimestamps
            && resolvedBackend != .neuralEngine
            && check.hasWordTimestamps

        return try runSingleChunk(
            loaded,
            samples: samples,
            language: language,
            mode: mode,
            timestamps: effectiveTimestamps
        )
    }

    public func transcribeStreaming(
        samples: [Float],
        sourceName: String,
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference,
        onProgress: @escaping @Sendable (TranscriptionProgress) -> Void
    ) async throws -> TranscriptionResult {
        guard !samples.isEmpty else {
            throw CohereActorError.emptyAudio
        }

        let chunks = AudioChunker.split(samples: samples)
        let totalAudioSeconds = Double(samples.count) / 16_000.0
        let startedAt = Date()

        if chunks.count <= 1 {
            onProgress(TranscriptionProgress(
                sourceName: sourceName,
                stage: .transcribing,
                startedAt: startedAt,
                completedChunks: 0,
                totalChunks: 1,
                processedAudioSeconds: 0,
                totalAudioSeconds: totalAudioSeconds,
                decodeFraction: 1.0
            ))
            try Task.checkCancellation()
            let single = try await transcribe(
                samples: samples,
                language: language,
                mode: mode,
                timestamps: timestamps,
                quantization: quantization,
                encoder: encoder
            )
            onProgress(TranscriptionProgress(
                sourceName: sourceName,
                stage: .transcribing,
                startedAt: startedAt,
                completedChunks: 1,
                totalChunks: 1,
                processedAudioSeconds: totalAudioSeconds,
                totalAudioSeconds: totalAudioSeconds,
                elapsedInferenceSeconds: single.timing.totalMs / 1000.0,
                decodeFraction: 1.0,
                partialText: single.text
            ))
            return single
        }

        let check = Self.inspectModelFolder(folderURL)
        let loaded = try ensureBackend(quantization: quantization, encoder: encoder)
        isInferencing = true
        defer { isInferencing = false }

        let resolvedBackend = activeEncoder ?? encoder
        let effectiveTimestamps = timestamps
            && language.supportsWordTimestamps
            && resolvedBackend != .neuralEngine
            && check.hasWordTimestamps
        let separator = (language == .zh || language == .ja) ? "" : " "

        onProgress(TranscriptionProgress(
            sourceName: sourceName,
            stage: .transcribing,
            startedAt: startedAt,
            completedChunks: 0,
            totalChunks: chunks.count,
            processedAudioSeconds: 0,
            totalAudioSeconds: totalAudioSeconds,
            decodeFraction: 1.0
        ))

        var textParts: [String] = []
        var allWords: [TimedWord] = []
        var alignErrors: [String] = []
        var processedAudioSeconds = 0.0
        var melMs = 0.0
        var encoderMs = 0.0
        var decoderMs = 0.0
        var alignMs = 0.0
        var totalMs = 0.0
        var tokenCount = 0
        let wallStart = ContinuousClock.now

        for chunk in chunks {
            try Task.checkCancellation()
            let slice = samples[chunk.range]
            if !AudioChunker.isSilent(slice) {
                let chunkResult = try runSingleChunk(
                    loaded,
                    samples: Array(slice),
                    language: language,
                    mode: mode,
                    timestamps: effectiveTimestamps
                )
                if !chunkResult.text.isEmpty {
                    textParts.append(chunkResult.text)
                }
                allWords.append(contentsOf: chunkResult.words.map {
                    TimedWord(
                        text: $0.text,
                        start: chunk.startSeconds + $0.start,
                        end: chunk.startSeconds + $0.end
                    )
                })
                if let alignErr = chunkResult.alignmentError, !alignErr.isEmpty {
                    alignErrors.append(alignErr)
                }
                melMs += chunkResult.timing.melMs
                encoderMs += chunkResult.timing.encoderMs
                decoderMs += chunkResult.timing.decoderMs
                alignMs += chunkResult.timing.alignMs
                totalMs += chunkResult.timing.totalMs
                tokenCount += chunkResult.timing.tokenCount
            }

            processedAudioSeconds += chunk.durationSeconds
            let wallElapsed = ContinuousClock.now - wallStart
            let elapsedSeconds = Double(wallElapsed.components.seconds)
                + Double(wallElapsed.components.attoseconds) / 1e18

            onProgress(TranscriptionProgress(
                sourceName: sourceName,
                stage: .transcribing,
                startedAt: startedAt,
                completedChunks: chunk.index + 1,
                totalChunks: chunks.count,
                processedAudioSeconds: processedAudioSeconds,
                totalAudioSeconds: totalAudioSeconds,
                elapsedInferenceSeconds: elapsedSeconds,
                decodeFraction: 1.0,
                partialText: textParts.joined(separator: separator)
            ))
            await Task.yield()
        }

        let timing = TimingMetrics(
            audioSeconds: totalAudioSeconds,
            melMs: melMs,
            encoderMs: encoderMs,
            decoderMs: decoderMs,
            alignMs: alignMs,
            totalMs: totalMs,
            tokenCount: tokenCount
        )
        return TranscriptionResult(
            text: textParts.joined(separator: separator),
            words: allWords,
            timing: timing,
            alignmentError: alignErrors.isEmpty ? nil : alignErrors.joined(separator: " ")
        )
    }

    public func transcribeFile(
        url: URL,
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url)
        return try await transcribe(
            samples: samples,
            language: language,
            mode: mode,
            timestamps: timestamps,
            quantization: quantization,
            encoder: encoder
        )
    }

    private func runSingleChunk(
        _ loaded: LoadedBackend,
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool
    ) throws -> TranscriptionResult {
        let cohereMode: CohereMetal.Engine.Mode = (mode == .verbatim) ? .verbatim : .clean
        let audioSeconds = Double(samples.count) / 16_000.0

        switch loaded {
        case let .compact(compactEngine):
            if beamSearchEnabled && cachedRuntimeInfo?.supportsBeamSearch == true {
                let beam = try compactEngine.transcribeBeam(samples, mode: cohereMode, language: language.rawValue)
                let timing = TimingMetrics(
                    audioSeconds: audioSeconds,
                    melMs: beam.timing.mel * 1000.0,
                    encoderMs: beam.timing.encoder * 1000.0,
                    decoderMs: beam.timing.decoder * 1000.0,
                    alignMs: 0,
                    totalMs: beam.timing.total * 1000.0,
                    tokenCount: beam.timing.tokens
                )
                return TranscriptionResult(text: beam.text, words: [], timing: timing, alignmentError: nil)
            } else {
                let (text, rawTiming) = try compactEngine.transcribe(samples, mode: cohereMode, language: language.rawValue)
                let timing = TimingMetrics(
                    audioSeconds: audioSeconds,
                    melMs: rawTiming.mel * 1000.0,
                    encoderMs: rawTiming.encoder * 1000.0,
                    decoderMs: rawTiming.decoder * 1000.0,
                    alignMs: 0,
                    totalMs: rawTiming.total * 1000.0,
                    tokenCount: rawTiming.tokens
                )
                return TranscriptionResult(text: text, words: [], timing: timing, alignmentError: nil)
            }

        case let .standard(engine):
            if timestamps {
                let transcript = try engine.transcribe(samples, mode: cohereMode, language: language.rawValue, timestamps: true)
                let words = transcript.words.map { TimedWord(text: $0.text, start: $0.start, end: $0.end) }
                let timing = TimingMetrics(
                    audioSeconds: audioSeconds,
                    melMs: transcript.timing.mel * 1000.0,
                    encoderMs: transcript.timing.encoder * 1000.0,
                    decoderMs: transcript.timing.decoder * 1000.0,
                    alignMs: transcript.alignSeconds * 1000.0,
                    totalMs: (transcript.timing.total + transcript.alignSeconds) * 1000.0,
                    tokenCount: transcript.timing.tokens
                )
                return TranscriptionResult(
                    text: transcript.text,
                    words: words,
                    timing: timing,
                    alignmentError: transcript.alignmentError
                )
            } else if beamSearchEnabled && engine.int4Roles.contains(.head) {
                let beam = try engine.transcribeBeam(samples, mode: cohereMode, language: language.rawValue)
                let timing = TimingMetrics(
                    audioSeconds: audioSeconds,
                    melMs: beam.timing.mel * 1000.0,
                    encoderMs: beam.timing.encoder * 1000.0,
                    decoderMs: beam.timing.decoder * 1000.0,
                    alignMs: 0,
                    totalMs: beam.timing.total * 1000.0,
                    tokenCount: beam.timing.tokens
                )
                return TranscriptionResult(text: beam.text, words: [], timing: timing, alignmentError: nil)
            } else {
                let (text, rawTiming) = try engine.transcribe(samples, mode: cohereMode, language: language.rawValue)
                let timing = TimingMetrics(
                    audioSeconds: audioSeconds,
                    melMs: rawTiming.mel * 1000.0,
                    encoderMs: rawTiming.encoder * 1000.0,
                    decoderMs: rawTiming.decoder * 1000.0,
                    alignMs: 0,
                    totalMs: rawTiming.total * 1000.0,
                    tokenCount: rawTiming.tokens
                )
                return TranscriptionResult(text: text, words: [], timing: timing, alignmentError: nil)
            }
        }
    }

    private func ensureBackend(quantization: QuantizationMode, encoder: EncoderPreference) throws -> LoadedBackend {
        let check = Self.inspectModelFolder(folderURL)
        guard check.hasRequiredWeights else {
            currentStatus = .missingModel(path: folderURL.path)
            throw CohereActorError.missingModel(folderURL.path)
        }

        if check.bundleKind == .compact3Bit {
            if case .compact = backend {
                return backend!
            }
            currentStatus = .loading
            do {
                self.backend = nil
                let compact = try CohereMetal.CompactEngine(folder: folderURL)
                let loaded = LoadedBackend.compact(compact)
                self.backend = loaded
                self.activeQuantization = .int4
                self.activeEncoder = .gpu
                self.activeBundleKind = .compact3Bit
                self.cachedRuntimeInfo = LoadedEngineInfo(
                    bundleKind: .compact3Bit,
                    encoderWeights: "3-bit",
                    decoderPrecisionLabel: "Q4",
                    gpuProfile: CohereMetal.GPUProfile.detect(device: compact.device).profile.rawValue,
                    hasWordTimestamps: false,
                    supportsBeamSearch: check.supportsBeamSearch
                )
                self.currentStatus = .ready(quantization: .int4, encoder: .gpu)
                return loaded
            } catch {
                self.backend = nil
                self.activeQuantization = nil
                self.activeEncoder = nil
                self.activeBundleKind = nil
                self.cachedRuntimeInfo = nil
                self.currentStatus = .failed(error.localizedDescription)
                throw error
            }
        }

        let resolvedEncoder: EncoderPreference = (encoder == .neuralEngine && check.supportsNeuralEngine) ? .neuralEngine : .gpu
        if case .standard = backend,
           activeBundleKind == check.bundleKind,
           activeEncoder == resolvedEncoder,
           (check.hasPreQuantizedDecoder || activeQuantization == quantization) {
            return backend!
        }

        currentStatus = .loading
        let precision: CohereMetal.Engine.DecoderPrecision = switch quantization {
        case .int4: .int4
        case .balanced: .balanced
        case .int8: .int8
        }
        let cohereEncoder: CohereMetal.Engine.EncoderBackend = (resolvedEncoder == .neuralEngine) ? .neuralEngine : .gpu

        do {
            // Release previous instance first so mmap/Metal buffers free before reallocating
            self.backend = nil
            let newEngine = try CohereMetal.Engine(folder: folderURL, decoderPrecision: precision, encoder: cohereEncoder)
            let effectiveQuantization = Self.effectiveQuantization(from: newEngine.int4Roles)
            let loaded = LoadedBackend.standard(newEngine)
            self.backend = loaded
            self.activeQuantization = effectiveQuantization
            self.activeEncoder = resolvedEncoder
            self.activeBundleKind = check.bundleKind
            self.cachedRuntimeInfo = LoadedEngineInfo(
                bundleKind: check.bundleKind,
                encoderWeights: newEngine.encoderWeights,
                decoderPrecisionLabel: effectiveQuantization.shortLabel,
                gpuProfile: newEngine.gpuProfile.rawValue,
                hasWordTimestamps: check.hasWordTimestamps,
                supportsBeamSearch: newEngine.int4Roles.contains(.head)
            )
            self.currentStatus = .ready(quantization: effectiveQuantization, encoder: resolvedEncoder)
            return loaded
        } catch {
            self.backend = nil
            self.activeQuantization = nil
            self.activeEncoder = nil
            self.activeBundleKind = nil
            self.cachedRuntimeInfo = nil
            self.currentStatus = .failed(error.localizedDescription)
            throw error
        }
    }

    private static func effectiveQuantization(from int4Roles: Set<CohereMetal.Engine.Role>) -> QuantizationMode {
        if int4Roles.isEmpty {
            return .int8
        }
        if int4Roles == Set(CohereMetal.Engine.Role.allCases) {
            return .int4
        }
        return .balanced
    }
}

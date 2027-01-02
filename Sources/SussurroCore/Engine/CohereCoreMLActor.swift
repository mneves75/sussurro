import CoreML
import Foundation

/// Actor-isolated Core ML runtime for Whisper Notes' Cohere Transcribe 2.0 Nano conversion
/// (`WhisperNotesHQ/cohere-transcribe-2-nano-coreml`, Apache 2.0):
/// - Adaptive `CohereEncoder.mlmodelc` (5 s / 15 s / 35 s enumerated shapes, INT8) on `.cpuAndNeuralEngine`
/// - `NanoCrossKV.mlmodelc` + multifunction `NanoDecoderStep.mlmodelc` (`prefill` + `main`) on `.cpuAndNeuralEngine`
/// - Lazy word timestamps via `NanoCTC.bf16` sparse projection + Viterbi + `NanoBoundary.mlmodelc` (`.cpuOnly`)
public actor CohereCoreMLActor: TranscriptionEngine {
    public static let maxMelFrames = 3_501
    public static let maxEncoderFrames = 438
    public static let melBins = 128
    public static let encoderHiddenDim = 768
    public static let vocabSize = 16_384
    public static let decoderLayers = 4
    public static let kvHeads = 4
    public static let crossHeads = 8
    public static let headDim = 128
    public static let cacheCapacity = 351
    public static let eosTokenID = 3
    public static let maxConsecutiveRepeat = 16
    private static let maskNegInf = Float16(-10_000.0)

    private struct ModelConfig: Decodable {
        struct Tokens: Decodable {
            let languages: [String: Int]
            let transcript_modes: [String: Int]
            let eos: Int
        }
        struct Decoder: Decodable {
            let layers: Int
            let heads: Int
            let kv_heads: Int
            let head_dim: Int
            let cache_length: Int
            let vocab_size: Int
        }
        let sample_rate: Int?
        let mel_frames: Int?
        let encoder_frames: Int?
        let tokens: Tokens
        let decoder: Decoder
    }

    private struct InstallationStamp: Equatable {
        let installed: CohereCoreMLModelStore.Installed
        let encoderModified: Date?
        let decoderModified: Date?
        let crossKVModified: Date?
        let boundaryModified: Date?
        let configModified: Date?
    }

    private struct LoadedRuntime {
        let stamp: InstallationStamp
        let encoder: MLModel
        let crossKV: MLModel
        let prefill: MLModel
        let step: MLModel
        let melFiltersTransposed: [Float]
        let tokenizer: CohereCoreMLTokenizer
        // Reusable scratch tensors across chunks (actor-isolated, serialized per chunk).
        let paddedHidden: MLMultiArray
        let crossBias: MLMultiArray
        let selfKeys: MLMultiArray
        let selfValues: MLMultiArray
        let promptArr: MLMultiArray
        let tokenArr: MLMultiArray
        let posArr: MLMultiArray
    }

    private struct TimingRuntime {
        let stamp: InstallationStamp
        let ctcProjection: CohereCoreMLSparseProjection
        let vocabulary: CohereCoreMLTimingVocabulary
        let boundary: MLModel
    }

    private struct TimingInput {
        let window: CohereCoreMLWindow
        let features: MLMultiArray
        let mask: MLMultiArray
        let timestampHidden: MLMultiArray
        let boundaryHidden: MLMultiArray
    }

    private struct EncodedChunk {
        let crossKeys: MLMultiArray
        let crossValues: MLMultiArray
        let crossBias: MLMultiArray
        let timingInput: TimingInput?
        let timingWarning: String?
    }

    private struct ChunkOutcome {
        let text: String
        let words: [TimedWord]
        let alignmentWarning: String?
        let melMs: Double
        let encMs: Double
        let decMs: Double
        let alignMs: Double
        let tokenCount: Int
    }

    private var modelDirectoryURL: URL
    private var requireMarker: Bool
    private var runtime: LoadedRuntime?
    private var timingRuntime: TimingRuntime?
    private var currentStatus: EngineStatus = .unloaded

    public init(
        modelDirectoryURL: URL = CohereCoreMLModelStore.defaultDirectory(),
        requireMarker: Bool = CohereCoreMLModelStore.overrideDirectory == nil
    ) {
        self.modelDirectoryURL = modelDirectoryURL
        self.requireMarker = requireMarker
    }

    public static func languageTokenID(for language: SupportedLanguage) -> Int32 {
        switch language {
        case .auto: 21
        case .ar: 28
        case .zh: 50
        case .nl: 60
        case .en: 62
        case .fr: 69
        case .de: 76
        case .el: 77
        case .it: 97
        case .ja: 98
        case .ko: 110
        case .pl: 148
        case .pt: 149
        case .es: 169
        case .vi: 194
        }
    }

    public static func promptTokens(for language: SupportedLanguage, mode: TranscriptMode) -> [Int32] {
        let modeToken: Int32 = (mode == .verbatim) ? 221 : 222
        return [13_764, 7, 4, 5, modeToken, languageTokenID(for: language)]
    }

    public static var hasNeuralEngine: Bool {
        MLModel.availableComputeDevices.contains { device in
            if case .neuralEngine = device { return true }
            return false
        }
    }

    /// Inspects `MLComputePlan` to verify at least `minimumRatio` of estimated encoder ops target the Neural Engine.
    public static func encoderNeuralEngineRatio(encoderURL: URL) async -> Double {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        guard let plan = try? await MLComputePlan.load(contentsOf: encoderURL, configuration: config),
              case let .program(program) = plan.modelStructure else {
            return 0
        }
        var neuralWeight = 0.0
        var totalWeight = 0.0
        func walk(_ block: MLModelStructure.Program.Block) {
            for op in block.operations {
                let w = plan.estimatedCost(of: op)?.weight ?? 0
                totalWeight += w
                if case .neuralEngine = plan.deviceUsage(for: op)?.preferred {
                    neuralWeight += w
                }
                op.blocks.forEach(walk)
            }
        }
        program.functions.values.forEach { walk($0.block) }
        guard totalWeight > 0 else { return 0 }
        return neuralWeight / totalWeight
    }

    public func status() async -> EngineStatus {
        guard CohereCoreMLModelStore.installed(in: modelDirectoryURL, requiresMarker: requireMarker) != nil else {
            return .missingModel(path: modelDirectoryURL.path)
        }
        return currentStatus
    }

    public func setModelFolder(_ folderURL: URL) async {
        guard modelDirectoryURL.standardizedFileURL != folderURL.standardizedFileURL else { return }
        await unload()
        modelDirectoryURL = folderURL
        requireMarker = CohereCoreMLModelStore.overrideDirectory == nil
    }

    public func loadedEngineInfo() async -> LoadedEngineInfo? {
        guard let runtime else { return nil }
        return LoadedEngineInfo(
            bundleKind: .coreMLNano,
            encoderWeights: "Core ML INT8 (5/15/35s)",
            decoderPrecisionLabel: "Core ML INT8",
            gpuProfile: "Apple Neural Engine",
            hasWordTimestamps: runtime.stamp.installed.hasTimingAssets,
            supportsBeamSearch: false
        )
    }

    public func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {
        _ = try ensureLoaded()
    }

    public func keepWarm() async {}

    public func unload() async {
        runtime = nil
        timingRuntime = nil
        currentStatus = .unloaded
    }

    public func align(samples: [Float], text: String, language: SupportedLanguage) async throws -> [TimedWord] {
        guard !samples.isEmpty else {
            throw UnsupportedAlignmentError.unsupported("No audible speech samples to align.")
        }
        guard samples.count <= CohereCoreMLWindow.maxSamples else {
            throw UnsupportedAlignmentError.unsupported("Core ML forced alignment supports audio up to 35 seconds.")
        }
        guard let prepared = try CohereCoreMLFrontend.prepareChunkSamples(samples[...]) else {
            throw UnsupportedAlignmentError.unsupported("No audible speech samples to align.")
        }
        let loaded = try ensureLoaded()
        let timing = try ensureTimingLoaded(from: loaded)

        return try autoreleasepool { () throws -> [TimedWord] in
            let (encoded, _, _) = try encodeChunk(prepared, loaded: loaded, keepTimingInputs: true)
            guard let timingInput = encoded.timingInput else {
                throw UnsupportedAlignmentError.unsupported(encoded.timingWarning ?? "Missing Core ML timing outputs.")
            }
            let targets = timing.vocabulary.targets(text: text, language: language.rawValue)
            let alignment = alignTimingInput(
                timingInput,
                targets: targets,
                chunkOffsetSeconds: 0,
                timing: timing
            )
            if alignment.words.isEmpty, let warning = alignment.warning, !warning.isEmpty {
                throw UnsupportedAlignmentError.unsupported(warning)
            }
            return alignment.words
        }
    }

    public func transcribe(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        try await runTranscription(
            samples: samples,
            sourceName: nil,
            language: language,
            mode: mode,
            timestamps: timestamps,
            onProgress: nil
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
        try await runTranscription(
            samples: samples,
            sourceName: sourceName,
            language: language,
            mode: mode,
            timestamps: timestamps,
            onProgress: onProgress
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

    private func runTranscription(
        samples: [Float],
        sourceName: String?,
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        onProgress: (@Sendable (TranscriptionProgress) -> Void)?
    ) async throws -> TranscriptionResult {
        let totalAudioSeconds = Double(samples.count) / CohereCoreMLFrontend.sampleRate
        let startedAt = Date()
        guard !samples.isEmpty else {
            return TranscriptionResult(
                text: "",
                words: [],
                timing: TimingMetrics(audioSeconds: 0, melMs: 0, encoderMs: 0, decoderMs: 0, alignMs: 0, totalMs: 0, tokenCount: 0)
            )
        }
        guard samples.allSatisfy(\.isFinite) else {
            throw CohereCoreMLRuntimeError.invalidAudio
        }
        let loaded = try ensureLoaded()

        guard !CohereCoreMLFrontend.isSilent(samples[...]) else {
            if let sourceName, let onProgress {
                onProgress(TranscriptionProgress(
                    sourceName: sourceName,
                    stage: .transcribing,
                    startedAt: startedAt,
                    completedChunks: 1,
                    totalChunks: 1,
                    processedAudioSeconds: totalAudioSeconds,
                    totalAudioSeconds: totalAudioSeconds,
                    decodeFraction: 1.0,
                    partialText: ""
                ))
            }
            return TranscriptionResult(
                text: "",
                words: [],
                timing: TimingMetrics(audioSeconds: totalAudioSeconds, melMs: 0, encoderMs: 0, decoderMs: 0, alignMs: 0, totalMs: 0, tokenCount: 0)
            )
        }

        var timing: TimingRuntime?
        var alignWarnings: [String] = []
        if timestamps {
            do {
                timing = try ensureTimingLoaded(from: loaded)
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if !message.isEmpty {
                    alignWarnings.append(message)
                }
            }
        }

        let chunks = CohereCoreMLFrontend.splitChunks(samples)
        let prompt = Self.promptTokens(for: language, mode: mode)
        let startAll = ContinuousClock.now

        if let sourceName, let onProgress {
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
        }

        var parts: [String] = []
        parts.reserveCapacity(chunks.count)
        var allWords: [TimedWord] = []
        var processedAudioSeconds = 0.0
        var totalMelMs = 0.0
        var totalEncMs = 0.0
        var totalDecMs = 0.0
        var totalAlignMs = 0.0
        var totalTokens = 0

        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            if let prepared = try CohereCoreMLFrontend.prepareChunkSamples(chunk) {
                let chunkOffsetSeconds = Double(chunk.startIndex) / CohereCoreMLFrontend.sampleRate
                let outcome = try autoreleasepool {
                    try transcribeChunk(
                        prepared,
                        chunkOffsetSeconds: chunkOffsetSeconds,
                        language: language,
                        prompt: prompt,
                        loaded: loaded,
                        timing: timing
                    )
                }
                totalMelMs += outcome.melMs
                totalEncMs += outcome.encMs
                totalDecMs += outcome.decMs
                totalAlignMs += outcome.alignMs
                totalTokens += outcome.tokenCount
                if !outcome.text.isEmpty {
                    parts.append(outcome.text)
                }
                allWords.append(contentsOf: outcome.words)
                if let warning = outcome.alignmentWarning, !warning.isEmpty {
                    alignWarnings.append(warning)
                }
            }

            processedAudioSeconds += Double(chunk.count) / CohereCoreMLFrontend.sampleRate
            if let sourceName, let onProgress {
                onProgress(TranscriptionProgress(
                    sourceName: sourceName,
                    stage: .transcribing,
                    startedAt: startedAt,
                    completedChunks: index + 1,
                    totalChunks: chunks.count,
                    processedAudioSeconds: min(processedAudioSeconds, totalAudioSeconds),
                    totalAudioSeconds: totalAudioSeconds,
                    elapsedInferenceSeconds: durationMs(since: startAll) / 1_000.0,
                    decodeFraction: 1.0,
                    partialText: CohereCoreMLFrontend.joinTranscripts(parts)
                ))
                await Task.yield()
            }
        }

        let totalMs = durationMs(since: startAll)
        return TranscriptionResult(
            text: CohereCoreMLFrontend.joinTranscripts(parts),
            words: allWords,
            timing: TimingMetrics(
                audioSeconds: totalAudioSeconds,
                melMs: totalMelMs,
                encoderMs: totalEncMs,
                decoderMs: totalDecMs,
                alignMs: totalAlignMs,
                totalMs: totalMs,
                tokenCount: totalTokens
            ),
            alignmentError: alignWarnings.isEmpty ? nil : alignWarnings.joined(separator: " ")
        )
    }

    private func ensureLoaded() throws -> LoadedRuntime {
        guard let installed = CohereCoreMLModelStore.installed(in: modelDirectoryURL, requiresMarker: requireMarker) else {
            runtime = nil
            timingRuntime = nil
            currentStatus = .missingModel(path: modelDirectoryURL.path)
            throw CohereCoreMLRuntimeError.modelNotInstalled(modelDirectoryURL.path)
        }
        let stamp = Self.installationStamp(for: installed)
        if let runtime, runtime.stamp == stamp {
            return runtime
        }
        runtime = nil
        timingRuntime = nil

        currentStatus = .loading
        do {
            try Self.validateConfig(at: installed.config)
            let melFiltersTransposed = try CohereCoreMLFrontend.loadTransposedMelFilters(from: installed.melFilters)
            let tokenizer = try CohereCoreMLTokenizer(contentsOf: installed.tokenizer, expectedVocabSize: Self.vocabSize)

            let aneConfig = MLModelConfiguration()
            aneConfig.computeUnits = .cpuAndNeuralEngine
            let encoderModel = try MLModel(contentsOf: installed.encoder, configuration: aneConfig)
            let crossKVModel = try MLModel(contentsOf: installed.crossKV, configuration: aneConfig)

            let prefillConfig = MLModelConfiguration()
            prefillConfig.computeUnits = .cpuAndNeuralEngine
            prefillConfig.functionName = "prefill"
            let prefillModel = try MLModel(contentsOf: installed.decoder, configuration: prefillConfig)

            let stepConfig = MLModelConfiguration()
            stepConfig.computeUnits = .cpuAndNeuralEngine
            stepConfig.functionName = "main"
            let stepModel = try MLModel(contentsOf: installed.decoder, configuration: stepConfig)

            guard Self.hasInputs(encoderModel, expected: ["features", "feature_mask"]),
                  Self.hasInputs(crossKVModel, expected: ["encoder_hidden"]),
                  Self.matchesShape(crossKVModel, input: "encoder_hidden", expected: [1, Self.maxEncoderFrames, Self.encoderHiddenDim]),
                  Self.hasInputs(prefillModel, expected: ["prompt", "cross_keys", "cross_values", "cross_bias"]),
                  Self.matchesShape(prefillModel, input: "prompt", expected: [6]),
                  Self.matchesShape(prefillModel, input: "cross_keys", expected: [Self.decoderLayers, Self.crossHeads, Self.headDim, Self.maxEncoderFrames]),
                  Self.matchesShape(prefillModel, input: "cross_values", expected: [Self.decoderLayers, Self.crossHeads, Self.maxEncoderFrames, Self.headDim]),
                  Self.matchesShape(prefillModel, input: "cross_bias", expected: [1, Self.maxEncoderFrames]),
                  Self.hasInputs(stepModel, expected: ["token", "position", "self_keys", "self_values", "cross_keys", "cross_values", "cross_bias"]),
                  Self.matchesShape(stepModel, input: "token", expected: [1]),
                  Self.matchesShape(stepModel, input: "position", expected: [1]),
                  Self.matchesShape(stepModel, input: "self_keys", expected: [Self.decoderLayers, Self.kvHeads, Self.cacheCapacity, Self.headDim]),
                  Self.matchesShape(stepModel, input: "self_values", expected: [Self.decoderLayers, Self.kvHeads, Self.cacheCapacity, Self.headDim]) else {
                throw CohereCoreMLRuntimeError.invalidModelShape
            }

            let loaded = LoadedRuntime(
                stamp: stamp,
                encoder: encoderModel,
                crossKV: crossKVModel,
                prefill: prefillModel,
                step: stepModel,
                melFiltersTransposed: melFiltersTransposed,
                tokenizer: tokenizer,
                paddedHidden: try Self.denseMultiArray([1, Self.maxEncoderFrames, Self.encoderHiddenDim], .float16),
                crossBias: try Self.denseMultiArray([1, Self.maxEncoderFrames], .float16),
                selfKeys: try Self.denseMultiArray([Self.decoderLayers, Self.kvHeads, Self.cacheCapacity, Self.headDim], .float16),
                selfValues: try Self.denseMultiArray([Self.decoderLayers, Self.kvHeads, Self.cacheCapacity, Self.headDim], .float16),
                promptArr: try Self.denseMultiArray([6], .int32),
                tokenArr: try Self.denseMultiArray([1], .int32),
                posArr: try Self.denseMultiArray([1], .int32)
            )
            self.runtime = loaded
            self.currentStatus = .ready(quantization: .int8, encoder: .neuralEngine)
            return loaded
        } catch {
            self.currentStatus = .failed(error.localizedDescription)
            throw error
        }
    }

    private func ensureTimingLoaded(from loaded: LoadedRuntime) throws -> TimingRuntime {
        if let timingRuntime, timingRuntime.stamp == loaded.stamp {
            return timingRuntime
        }
        let installed = loaded.stamp.installed
        guard let boundaryURL = installed.boundary,
              let ctcWeightsURL = installed.ctcWeights,
              let ctcVocabURL = installed.ctcVocab else {
            throw CohereCoreMLRuntimeError.alignmentFailed("Core ML word timing assets are missing.")
        }
        let ctc = try CohereCoreMLSparseProjection(url: ctcWeightsURL)
        let vocabulary = try CohereCoreMLTimingVocabulary(
            ctcVocabURL: ctcVocabURL,
            tokenizerURL: installed.tokenizer
        )
        let cpuConfig = MLModelConfiguration()
        cpuConfig.computeUnits = .cpuOnly
        let boundary = try MLModel(contentsOf: boundaryURL, configuration: cpuConfig)
        guard Self.hasInputs(boundary, expected: ["features", "feature_mask", "boundary_hidden"]) else {
            throw CohereCoreMLRuntimeError.invalidModelShape
        }
        let loadedTiming = TimingRuntime(
            stamp: loaded.stamp,
            ctcProjection: ctc,
            vocabulary: vocabulary,
            boundary: boundary
        )
        self.timingRuntime = loadedTiming
        return loadedTiming
    }

    private static func installationStamp(for installed: CohereCoreMLModelStore.Installed) -> InstallationStamp {
        func modifiedDate(of url: URL?) -> Date? {
            guard let url else { return nil }
            return try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        return InstallationStamp(
            installed: installed,
            encoderModified: modifiedDate(of: installed.encoder),
            decoderModified: modifiedDate(of: installed.decoder),
            crossKVModified: modifiedDate(of: installed.crossKV),
            boundaryModified: modifiedDate(of: installed.boundary),
            configModified: modifiedDate(of: installed.config)
        )
    }

    private func encodeChunk(
        _ samples: [Float],
        loaded: LoadedRuntime,
        keepTimingInputs: Bool
    ) throws -> (encoded: EncodedChunk, melMs: Double, encMs: Double) {
        let window = try CohereCoreMLWindow(sampleCount: samples.count)
        let tMel0 = ContinuousClock.now
        let (melF32, validMel) = CohereCoreMLFrontend.extractMel(
            samples: samples[...],
            melFiltersTransposed: loaded.melFiltersTransposed
        )
        let melMs = durationMs(since: tMel0)
        guard validMel == window.frames, melF32.count == window.frames * Self.melBins else {
            throw CohereCoreMLRuntimeError.invalidAudio
        }

        let features = try Self.denseMultiArray([1, window.slots, Self.melBins], .float32)
        let mask = try Self.denseMultiArray([1, window.slots], .float32)
        withExtendedLifetime((features, mask)) {
            let featPtr = features.dataPointer.assumingMemoryBound(to: Float.self)
            melF32.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                featPtr.update(from: base, count: buf.count)
            }
            let maskPtr = mask.dataPointer.assumingMemoryBound(to: Float.self)
            for t in 0..<window.frames {
                maskPtr[t] = 1.0
            }
        }

        let tEnc0 = ContinuousClock.now
        let encOut = try loaded.encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "features": MLFeatureValue(multiArray: features),
            "feature_mask": MLFeatureValue(multiArray: mask),
        ]))
        let hidden = try Self.requireOutput(
            encOut,
            name: "encoder_hidden",
            dims: [1, window.encoderSlots, Self.encoderHiddenDim],
            type: .float16
        )

        let padded = loaded.paddedHidden
        let hiddenStrides = hidden.strides.map(\.intValue)
        try withExtendedLifetime((hidden, padded)) {
            let src = hidden.dataPointer.assumingMemoryBound(to: Float16.self)
            let dst = padded.dataPointer.assumingMemoryBound(to: Float16.self)
            if hiddenStrides[2] == 1 {
                let rowBytes = Self.encoderHiddenDim * MemoryLayout<Float16>.size
                for t in 0..<window.validEncoder {
                    let rowSrc = src.advanced(by: t * hiddenStrides[1])
                    guard Self.allFiniteFloat16(rowSrc, count: Self.encoderHiddenDim) else {
                        throw CohereCoreMLRuntimeError.nonFiniteLogits
                    }
                    memcpy(dst.advanced(by: t * Self.encoderHiddenDim), rowSrc, rowBytes)
                }
            } else {
                for t in 0..<window.validEncoder {
                    let srcBase = t * hiddenStrides[1]
                    let dstBase = t * Self.encoderHiddenDim
                    for c in 0..<Self.encoderHiddenDim {
                        let v = src[srcBase + c * hiddenStrides[2]]
                        guard v.isFinite else { throw CohereCoreMLRuntimeError.nonFiniteLogits }
                        dst[dstBase + c] = v
                    }
                }
            }
            let tailCount = (Self.maxEncoderFrames - window.validEncoder) * Self.encoderHiddenDim
            if tailCount > 0 {
                memset(dst.advanced(by: window.validEncoder * Self.encoderHiddenDim), 0, tailCount * MemoryLayout<Float16>.size)
            }
        }

        let crossOut = try loaded.crossKV.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "encoder_hidden": MLFeatureValue(multiArray: padded),
        ]))
        let encMs = durationMs(since: tEnc0)

        let crossKeys = try Self.requireOutput(
            crossOut,
            name: "cross_keys",
            dims: [Self.decoderLayers, Self.crossHeads, Self.headDim, Self.maxEncoderFrames],
            type: .float16
        )
        let crossValues = try Self.requireOutput(
            crossOut,
            name: "cross_values",
            dims: [Self.decoderLayers, Self.crossHeads, Self.maxEncoderFrames, Self.headDim],
            type: .float16
        )
        let crossBias = loaded.crossBias
        withExtendedLifetime(crossBias) {
            let cbPtr = crossBias.dataPointer.assumingMemoryBound(to: Float16.self)
            for t in 0..<Self.maxEncoderFrames {
                cbPtr[t] = t < window.validEncoder ? Float16(0.0) : Self.maskNegInf
            }
        }

        var timingInput: TimingInput?
        var timingWarning: String?
        if keepTimingInputs {
            do {
                let tsHidden = try Self.requireOutput(
                    encOut,
                    name: "timestamp_hidden",
                    dims: [1, window.encoderSlots, Self.encoderHiddenDim],
                    type: .float16
                )
                let bndHidden = try Self.requireOutput(
                    encOut,
                    name: "boundary_hidden",
                    dims: [1, window.encoderSlots, Self.encoderHiddenDim],
                    type: .float16
                )
                timingInput = TimingInput(
                    window: window,
                    features: features,
                    mask: mask,
                    timestampHidden: tsHidden,
                    boundaryHidden: bndHidden
                )
            } catch {
                timingWarning = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }

        return (
            EncodedChunk(
                crossKeys: crossKeys,
                crossValues: crossValues,
                crossBias: crossBias,
                timingInput: timingInput,
                timingWarning: timingWarning
            ),
            melMs,
            encMs
        )
    }

    private func transcribeChunk(
        _ samples: [Float],
        chunkOffsetSeconds: Double,
        language: SupportedLanguage,
        prompt: [Int32],
        loaded: LoadedRuntime,
        timing: TimingRuntime?
    ) throws -> ChunkOutcome {
        let (encoded, melMs, encMs) = try encodeChunk(
            samples,
            loaded: loaded,
            keepTimingInputs: timing != nil
        )

        let tDec0 = ContinuousClock.now
        let selfKeys = loaded.selfKeys
        let selfValues = loaded.selfValues
        let kvBytes = Self.decoderLayers * Self.kvHeads * Self.cacheCapacity * Self.headDim * MemoryLayout<Float16>.size
        withExtendedLifetime((selfKeys, selfValues)) {
            memset(selfKeys.dataPointer, 0, kvBytes)
            memset(selfValues.dataPointer, 0, kvBytes)
        }

        let promptArr = loaded.promptArr
        withExtendedLifetime(promptArr) {
            let ptr = promptArr.dataPointer.assumingMemoryBound(to: Int32.self)
            for i in 0..<6 {
                ptr[i] = prompt[i]
            }
        }

        let prefillOut = try autoreleasepool {
            try loaded.prefill.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                "prompt": MLFeatureValue(multiArray: promptArr),
                "cross_keys": MLFeatureValue(multiArray: encoded.crossKeys),
                "cross_values": MLFeatureValue(multiArray: encoded.crossValues),
                "cross_bias": MLFeatureValue(multiArray: encoded.crossBias),
            ]))
        }
        var nextToken = try Self.consumeDecoderStep(
            prefillOut,
            selfKeys: selfKeys,
            selfValues: selfValues,
            position: 0
        )

        let tokenArr = loaded.tokenArr
        let posArr = loaded.posArr
        let stepProvider = try MLDictionaryFeatureProvider(dictionary: [
            "token": MLFeatureValue(multiArray: tokenArr),
            "position": MLFeatureValue(multiArray: posArr),
            "self_keys": MLFeatureValue(multiArray: selfKeys),
            "self_values": MLFeatureValue(multiArray: selfValues),
            "cross_keys": MLFeatureValue(multiArray: encoded.crossKeys),
            "cross_values": MLFeatureValue(multiArray: encoded.crossValues),
            "cross_bias": MLFeatureValue(multiArray: encoded.crossBias),
        ])

        var generated: [Int] = []
        generated.reserveCapacity(64)
        var prevToken = -1
        var repeatCount = 0
        var stoppedByRepeatGuard = false

        for position in 6...Self.cacheCapacity {
            try Task.checkCancellation()
            if nextToken == Self.eosTokenID { break }
            if nextToken == prevToken {
                repeatCount += 1
                if repeatCount > Self.maxConsecutiveRepeat {
                    stoppedByRepeatGuard = true
                    break
                }
            } else {
                prevToken = nextToken
                repeatCount = 1
            }
            generated.append(nextToken)

            withExtendedLifetime((tokenArr, posArr)) {
                tokenArr.dataPointer.assumingMemoryBound(to: Int32.self)[0] = Int32(nextToken)
                posArr.dataPointer.assumingMemoryBound(to: Int32.self)[0] = Int32(position)
            }
            let stepOut = try autoreleasepool {
                try loaded.step.prediction(from: stepProvider)
            }
            nextToken = try Self.consumeDecoderStep(
                stepOut,
                selfKeys: selfKeys,
                selfValues: selfValues,
                position: position
            )
        }
        if !stoppedByRepeatGuard,
           generated.count == (Self.cacheCapacity - 6 + 1),
           nextToken != Self.eosTokenID,
           nextToken != prevToken || repeatCount < Self.maxConsecutiveRepeat {
            generated.append(nextToken)
        }
        let decMs = durationMs(since: tDec0)

        let transcript = loaded.tokenizer.decodeTranscript(generated)
        let text = transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)

        var words: [TimedWord] = []
        var alignMs = 0.0
        var alignmentWarning: String?
        if timing != nil, !text.isEmpty {
            if let timing, let timingInput = encoded.timingInput {
                let tAlign0 = ContinuousClock.now
                let targets = timing.vocabulary.targets(transcript, language: language.rawValue)
                let alignment = alignTimingInput(
                    timingInput,
                    targets: targets,
                    chunkOffsetSeconds: chunkOffsetSeconds,
                    timing: timing
                )
                alignMs = durationMs(since: tAlign0)
                words = alignment.words
                alignmentWarning = alignment.warning
            } else if let timingWarning = encoded.timingWarning, !timingWarning.isEmpty {
                alignmentWarning = timingWarning
            }
        }

        return ChunkOutcome(
            text: text,
            words: words,
            alignmentWarning: alignmentWarning,
            melMs: melMs,
            encMs: encMs,
            decMs: decMs,
            alignMs: alignMs,
            tokenCount: generated.count
        )
    }

    private func alignTimingInput(
        _ input: TimingInput,
        targets: [CohereCoreMLTargetWord],
        chunkOffsetSeconds: Double,
        timing: TimingRuntime
    ) -> CohereCoreMLAlignmentResult {
        let labels = targets.flatMap(\.labels)
        if labels.isEmpty {
            return CohereCoreMLAlignmentResult(status: .empty, words: [], copies: 0, warning: nil)
        }
        guard let copies = CohereCoreMLCTC.copies(labels: labels, frames: input.window.validEncoder) else {
            return CohereCoreMLAlignmentResult(status: .unaligned, words: [], copies: 0, warning: "Too few CTC frames")
        }

        let anchors: [CohereCoreMLSpan]
        do {
            let classes = [CohereCoreMLTimingVocabulary.blank] + Set(labels).sorted()
            let column = Dictionary(uniqueKeysWithValues: classes.enumerated().map { ($0.element, $0.offset) })
            let targetColumns = labels.compactMap { column[$0] }
            guard targetColumns.count == labels.count else {
                throw CohereCoreMLRuntimeError.alignmentFailed("Unknown CTC class")
            }
            let h = try CohereCoreMLTensorReader.validRows(
                input.timestampHidden,
                count: input.window.validEncoder,
                width: Self.encoderHiddenDim
            )
            let scores = try timing.ctcProjection.logits(h, classes: classes)
            let spans = try CohereCoreMLCTC.viterbi(
                scores,
                columns: classes.count,
                targets: targetColumns,
                copies: copies
            )
            var next = 0
            var grouped: [CohereCoreMLSpan] = []
            grouped.reserveCapacity(targets.count)
            for word in targets {
                let first = spans[next]
                next += word.labels.count
                let last = spans[next - 1]
                guard first.start < input.window.frames else {
                    throw CohereCoreMLRuntimeError.alignmentFailed("Word anchor starts outside audio window")
                }
                grouped.append(CohereCoreMLSpan(start: first.start, end: last.end))
            }
            anchors = grouped
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return CohereCoreMLAlignmentResult(status: .unaligned, words: [], copies: copies, warning: message)
        }

        let capped = anchors.map { CohereCoreMLSpan(start: $0.start, end: min($0.end, input.window.frames)) }
        var refinedTimes = capped
        var warning: String?
        do {
            let boundaryOut = try timing.boundary.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                "features": MLFeatureValue(multiArray: input.features),
                "feature_mask": MLFeatureValue(multiArray: input.mask),
                "boundary_hidden": MLFeatureValue(multiArray: input.boundaryHidden),
            ]))
            let values = try Self.requireOutput(
                boundaryOut,
                name: "boundary_logits",
                dims: [1, input.window.slots, 2],
                type: .float32
            )
            let logits = try CohereCoreMLTensorReader.validRows(values, count: input.window.frames, width: 2)
            if let refined = try CohereCoreMLBoundaries.refine(anchors, logits: logits) {
                refinedTimes = refined
            } else {
                warning = "No ordered placement satisfies the minimum duration"
            }
        } catch {
            warning = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        let timed = targets.indices.map { i in
            let span = refinedTimes[i]
            return TimedWord(
                text: targets[i].text,
                start: chunkOffsetSeconds + Double(span.start) / 100.0,
                end: chunkOffsetSeconds + Double(span.end) / 100.0
            )
        }
        return CohereCoreMLAlignmentResult(
            status: warning == nil ? .boundary : .ctcOnly,
            words: timed,
            copies: copies,
            warning: warning
        )
    }

    private func durationMs(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) * 1_000.0 + Double(elapsed.components.attoseconds) / 1e15
    }

    private static func validateConfig(at url: URL) throws {
        let cfg = try JSONDecoder().decode(ModelConfig.self, from: Data(contentsOf: url))
        guard cfg.tokens.eos == Self.eosTokenID,
              cfg.tokens.transcript_modes["verbatim"] == 221,
              cfg.tokens.transcript_modes["clean"] == 222,
              SupportedLanguage.allCases.allSatisfy({ cfg.tokens.languages[$0.rawValue] == Int(Self.languageTokenID(for: $0)) }),
              cfg.decoder.layers == Self.decoderLayers,
              cfg.decoder.heads == Self.crossHeads,
              cfg.decoder.kv_heads == Self.kvHeads,
              cfg.decoder.head_dim == Self.headDim,
              cfg.decoder.cache_length == Self.cacheCapacity + 1,
              cfg.decoder.vocab_size == Self.vocabSize else {
            throw CohereCoreMLRuntimeError.invalidConfig("Incompatible cohere_v2.json metadata")
        }
        if let sr = cfg.sample_rate, sr != 16_000 {
            throw CohereCoreMLRuntimeError.invalidConfig("Unexpected sample rate \(sr)")
        }
        if let mf = cfg.mel_frames, mf != Self.maxMelFrames {
            throw CohereCoreMLRuntimeError.invalidConfig("Unexpected mel_frames \(mf)")
        }
        if let ef = cfg.encoder_frames, ef != Self.maxEncoderFrames {
            throw CohereCoreMLRuntimeError.invalidConfig("Unexpected encoder_frames \(ef)")
        }
    }

    internal static func denseMultiArray(_ dims: [Int], _ type: MLMultiArrayDataType) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: dims.map { NSNumber(value: $0) }, dataType: type)
        var step = 1
        for i in dims.indices.reversed() {
            guard dims[i] == 1 || array.strides[i].intValue == step else {
                throw CohereCoreMLRuntimeError.invalidModelShape
            }
            step *= dims[i]
        }
        let byteWidth = switch type {
        case .float16: MemoryLayout<Float16>.size
        case .float32, .int32: 4
        default: throw CohereCoreMLRuntimeError.invalidModelShape
        }
        memset(array.dataPointer, 0, step * byteWidth)
        return array
    }

    private static func requireOutput(
        _ result: MLFeatureProvider,
        name: String,
        dims: [Int],
        type: MLMultiArrayDataType
    ) throws -> MLMultiArray {
        guard let tensor = result.featureValue(for: name)?.multiArrayValue else {
            throw CohereCoreMLRuntimeError.missingOutput(name)
        }
        guard tensor.dataType == type, tensor.shape.map(\.intValue) == dims else {
            throw CohereCoreMLRuntimeError.invalidModelShape
        }
        return tensor
    }

    private static func consumeDecoderStep(
        _ result: MLFeatureProvider,
        selfKeys: MLMultiArray,
        selfValues: MLMultiArray,
        position: Int
    ) throws -> Int {
        let count = position == 0 ? 6 : 1
        let dims = [Self.decoderLayers, Self.kvHeads, count, Self.headDim]
        let newKeys = try requireOutput(result, name: "new_keys", dims: dims, type: .float16)
        let newValues = try requireOutput(result, name: "new_values", dims: dims, type: .float16)
        try scatterKV(from: newKeys, into: selfKeys, position: position, count: count)
        try scatterKV(from: newValues, into: selfValues, position: position, count: count)
        let logits = try requireOutput(result, name: "logits", dims: [1, Self.vocabSize], type: .float32)
        return try argmaxFinite(logits)
    }

    /// Vectorized IEEE-754 binary16 finiteness check: an exponent of all 1s (`0x7C00`) marks NaN or ±Inf.
    @inline(__always)
    private static func allFiniteFloat16(_ ptr: UnsafePointer<Float16>, count: Int) -> Bool {
        let raw = UnsafeRawPointer(ptr)
        let expMask = SIMD8<UInt16>(repeating: 0x7C00)
        var i = 0
        let limit = count & ~7
        while i < limit {
            let v = raw.loadUnaligned(fromByteOffset: i * 2, as: SIMD8<UInt16>.self)
            if any((v & expMask) .== expMask) { return false }
            i += 8
        }
        while i < count {
            let bits = raw.loadUnaligned(fromByteOffset: i * 2, as: UInt16.self)
            if (bits & 0x7C00) == 0x7C00 { return false }
            i += 1
        }
        return true
    }

    internal static func scatterKV(
        from src: MLMultiArray,
        into dst: MLMultiArray,
        position: Int,
        count: Int
    ) throws {
        guard (0...Self.cacheCapacity).contains(position) else {
            throw CohereCoreMLRuntimeError.invalidModelShape
        }
        if position == Self.cacheCapacity { return }
        guard position + count <= Self.cacheCapacity else {
            throw CohereCoreMLRuntimeError.invalidModelShape
        }
        let s = src.strides.map(\.intValue)
        try withExtendedLifetime((src, dst)) {
            let srcPtr = src.dataPointer.assumingMemoryBound(to: Float16.self)
            let dstPtr = dst.dataPointer.assumingMemoryBound(to: Float16.self)
            if s[3] == 1 {
                let rowBytes = Self.headDim * MemoryLayout<Float16>.size
                for layer in 0..<Self.decoderLayers {
                    for head in 0..<Self.kvHeads {
                        let dstHeadBase = (layer * Self.kvHeads + head) * Self.cacheCapacity + position
                        for t in 0..<count {
                            let rowSrc = srcPtr.advanced(by: layer * s[0] + head * s[1] + t * s[2])
                            guard Self.allFiniteFloat16(rowSrc, count: Self.headDim) else {
                                throw CohereCoreMLRuntimeError.nonFiniteLogits
                            }
                            memcpy(dstPtr.advanced(by: (dstHeadBase + t) * Self.headDim), rowSrc, rowBytes)
                        }
                    }
                }
            } else {
                for layer in 0..<Self.decoderLayers {
                    for head in 0..<Self.kvHeads {
                        for t in 0..<count {
                            let fromBase = layer * s[0] + head * s[1] + t * s[2]
                            let toBase = ((layer * Self.kvHeads + head) * Self.cacheCapacity + position + t) * Self.headDim
                            for d in 0..<Self.headDim {
                                let value = srcPtr[fromBase + d * s[3]]
                                guard value.isFinite else {
                                    throw CohereCoreMLRuntimeError.nonFiniteLogits
                                }
                                dstPtr[toBase + d] = value
                            }
                        }
                    }
                }
            }
        }
    }

    internal static func argmaxFinite(_ logits: MLMultiArray) throws -> Int {
        guard logits.shape.map(\.intValue) == [1, Self.vocabSize],
              logits.dataType == .float32,
              let stride = logits.strides.last?.intValue else {
            throw CohereCoreMLRuntimeError.invalidModelShape
        }
        return try withExtendedLifetime(logits) {
            let raw = UnsafeRawPointer(logits.dataPointer)
            if stride == 1 {
                let n = Self.vocabSize
                let expMask = SIMD4<UInt32>(repeating: 0x7F80_0000)
                var bestVals = SIMD4<Float>(repeating: -Float.infinity)
                var bestIdxs = SIMD4<Int32>(repeating: 0)
                let step = SIMD4<Int32>(repeating: 4)
                var curIdxs = SIMD4<Int32>(0, 1, 2, 3)
                var anyNonFinite = false

                let vecCount = n / 4
                for v in 0..<vecCount {
                    let vals = raw.loadUnaligned(fromByteOffset: v * 16, as: SIMD4<Float>.self)
                    let bits = unsafeBitCast(vals, to: SIMD4<UInt32>.self)
                    if any((bits & expMask) .== expMask) {
                        anyNonFinite = true
                        break
                    }
                    let gt = vals .> bestVals
                    bestVals.replace(with: vals, where: gt)
                    bestIdxs.replace(with: curIdxs, where: gt)
                    curIdxs &+= step
                }
                if anyNonFinite { throw CohereCoreMLRuntimeError.nonFiniteLogits }

                var bestIdx = Int(bestIdxs[0])
                var bestVal = bestVals[0]
                for lane in 1..<4 {
                    let v = bestVals[lane]
                    let idx = Int(bestIdxs[lane])
                    if v > bestVal || (v == bestVal && idx < bestIdx) {
                        bestVal = v
                        bestIdx = idx
                    }
                }
                return bestIdx
            }
            let ptr = raw.assumingMemoryBound(to: Float.self)
            var bestIdx = 0
            var bestVal = -Float.infinity
            for i in 0..<Self.vocabSize {
                let v = ptr[i * stride]
                guard v.isFinite else { throw CohereCoreMLRuntimeError.nonFiniteLogits }
                if v > bestVal {
                    bestVal = v
                    bestIdx = i
                }
            }
            return bestIdx
        }
    }

    private static func hasInputs(_ model: MLModel, expected: [String]) -> Bool {
        let names = model.modelDescription.inputDescriptionsByName
        return expected.allSatisfy { names[$0] != nil }
    }

    private static func matchesShape(_ model: MLModel, input name: String, expected: [Int]) -> Bool {
        guard let shape = model.modelDescription.inputDescriptionsByName[name]?.multiArrayConstraint?.shape else {
            return false
        }
        return shape.map(\.intValue) == expected
    }
}

import Accelerate
import CoreML
import Foundation

public enum KirinkiCoreMLError: TranscriptionFailure, Equatable, Sendable {
    case missingModel(String)
    case unsupportedLanguage(SupportedLanguage)
    case invalidAudio
    case invalidModelOutput(String)

    var message: String.LocalizationValue {
        switch self {
        case let .missingModel(path):
            "Kirinki-110M Core ML bundle not found at \(path)."
        case .unsupportedLanguage:
            "Kirinki-110M only supports English. Choose Cohere for other languages."
        case .invalidAudio:
            "Audio contains non-finite samples or is invalid."
        case let .invalidModelOutput(reason):
            "Kirinki-110M returned invalid Core ML output: \(reason)."
        }
    }
}

/// English-only Core ML actor wrapping Feanor Labs `Kirinki-110M` (FastConformer-TDT-CTC, CC BY 4.0)
/// + `Kirinki-Edit-14M` (16-class word-edit tagger, Apache 2.0) + `OfflineITNFormatter`.
///
/// Hard invariant: rejects any `language != .en` with `KirinkiCoreMLError.unsupportedLanguage`.
public actor KirinkiCoreMLActor: TranscriptionEngine {
    public static let sampleRate = 16_000
    public static let maxAudioSeconds = 15.0
    public static let maxAudioSamples = 240_000
    public static let chunkOverlapSeconds = 2.0
    public static let chunkStepSamples = 208_000
    public static let frameDurationSeconds = 0.08
    public static let blankID: Int32 = 1024
    public static let decoderHidden = 640
    public static let maxSymbolsPerStep = 10

    public static var defaultPreprocessorComputeUnits: MLComputeUnits {
        #if os(macOS)
        .cpuAndGPU
        #else
        .cpuAndNeuralEngine
        #endif
    }

    private var modelDirectoryURL: URL
    private var requireMarker: Bool
    private var requestedComputeUnits: MLComputeUnits?
    private var fallbackPreprocessorComputeUnits: MLComputeUnits?

    private var preprocessor: MLModel?
    private var decoder: MLModel?
    private var joint: MLModel?
    private var editor: KirinkiEditActor?
    private var vocab: [String] = []
    private var loadedComputeUnits: MLComputeUnits?
    private weak var warmedPreprocessor: MLModel?
    private var currentStatus: EngineStatus = .unloaded

    // Reusable buffers & providers to avoid per-frame allocations inside the TDT loop.
    private var audioSignalBuf: MLMultiArray?
    private var audioLengthBuf: MLMultiArray?
    private var preprocessorProvider: MLDictionaryFeatureProvider?
    private var targetsBuf: MLMultiArray?
    private var targetLengthBuf: MLMultiArray?
    private var hStateBuf: MLMultiArray?
    private var cStateBuf: MLMultiArray?
    private var encStepBuf: MLMultiArray?
    private var encTransposedF32: [Float] = []
    private var encoderDim: Int = 512

    public init(
        modelDirectoryURL: URL = KirinkiCoreMLModelStore.defaultDirectory(),
        requireMarker: Bool = KirinkiCoreMLModelStore.overrideDirectory == nil,
        computeUnits: MLComputeUnits? = nil
    ) {
        self.modelDirectoryURL = modelDirectoryURL
        self.requireMarker = requireMarker
        self.requestedComputeUnits = computeUnits
    }

    private var resolvedPreprocessorComputeUnits: MLComputeUnits {
        fallbackPreprocessorComputeUnits ?? requestedComputeUnits ?? Self.defaultPreprocessorComputeUnits
    }

    private var resolvedEditComputeUnits: MLComputeUnits {
        requestedComputeUnits == .cpuOnly ? .cpuOnly : .cpuAndNeuralEngine
    }

    private var readyStatus: EngineStatus {
        let usesANE = loadedComputeUnits == .cpuAndNeuralEngine || loadedComputeUnits == .all
        return .ready(quantization: .int4, encoder: usesANE ? .neuralEngine : .gpu)
    }

    public func status() async -> EngineStatus {
        guard KirinkiCoreMLModelStore.installed(in: modelDirectoryURL, requiresMarker: requireMarker) != nil else {
            return .missingModel(path: modelDirectoryURL.path)
        }
        return currentStatus
    }

    public func setModelFolder(_ folderURL: URL) async {
        guard modelDirectoryURL.standardizedFileURL != folderURL.standardizedFileURL else { return }
        await unload()
        modelDirectoryURL = folderURL
    }

    public func loadedEngineInfo() async -> LoadedEngineInfo? {
        guard preprocessor != nil else { return nil }
        let unitLabel = switch loadedComputeUnits {
        case .cpuOnly: "CPU"
        case .cpuAndGPU: "GPU"
        default: "ANE"
        }
        return LoadedEngineInfo(
            bundleKind: .kirinki110M,
            encoderWeights: "lut4/lut6-pgc16 (72.8 MB)",
            decoderPrecisionLabel: "TDT + Edit-14M",
            gpuProfile: "Kirinki-110M · \(unitLabel)",
            hasWordTimestamps: true,
            supportsBeamSearch: false
        )
    }

    /// Loads every model and runs each once on silence. Core ML compiles on the first prediction, which takes over a second on
    /// a Mac against about 80 ms for loading, and the first dictation used to wait for it.
    public func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {
        let units = resolvedPreprocessorComputeUnits
        try ensureLoaded(computeUnits: units)
        guard let model = preprocessor, warmedPreprocessor !== model else { return }
        currentStatus = .loading
        do {
            // A file import cancels the reload task that runs this. A half-done warm-up would mark the engine failed.
            _ = try decodeChunk([Float](repeating: 0, count: Self.sampleRate)[...], chunkStartSec: 0, cancellable: false)
            _ = try await editor?.edit("warm up", applyITN: false, computeUnits: resolvedEditComputeUnits)
            guard preprocessor === model else { throw CancellationError() }
            warmedPreprocessor = model
            currentStatus = readyStatus
        } catch {
            if preprocessor === model { currentStatus = .failed(error.localizedDescription) }
            throw error
        }
    }

    public func keepWarm() async {}

    public func unload() async {
        let previousEditor = editor
        preprocessor = nil
        decoder = nil
        joint = nil
        editor = nil
        vocab = []
        audioSignalBuf = nil
        audioLengthBuf = nil
        preprocessorProvider = nil
        targetsBuf = nil
        targetLengthBuf = nil
        hStateBuf = nil
        cStateBuf = nil
        encStepBuf = nil
        encTransposedF32.removeAll(keepingCapacity: false)
        loadedComputeUnits = nil
        currentStatus = .unloaded
        await previousEditor?.unload()
    }

    public func transcribe(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        try await transcribeStreaming(
            samples: samples,
            sourceName: "audio",
            language: language,
            mode: mode,
            timestamps: timestamps,
            quantization: quantization,
            encoder: encoder,
            onProgress: { _ in }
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
        guard language == .en else {
            throw KirinkiCoreMLError.unsupportedLanguage(language)
        }
        let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url)
        return try await transcribeStreaming(
            samples: samples,
            sourceName: url.lastPathComponent,
            language: language,
            mode: mode,
            timestamps: timestamps,
            quantization: quantization,
            encoder: encoder,
            onProgress: { _ in }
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
        // Hard invariant: Kirinki-110M is strictly English-only.
        guard language == .en else {
            throw KirinkiCoreMLError.unsupportedLanguage(language)
        }
        guard !samples.isEmpty else {
            return TranscriptionResult(
                text: "",
                words: [],
                timing: TimingMetrics(audioSeconds: 0, melMs: 0, encoderMs: 0, decoderMs: 0, alignMs: 0, totalMs: 0, tokenCount: 0)
            )
        }
        for s in samples where !s.isFinite {
            throw KirinkiCoreMLError.invalidAudio
        }

        if CohereCoreMLFrontend.isSilent(samples[...]) {
            let sec = Double(samples.count) / Double(Self.sampleRate)
            return TranscriptionResult(
                text: "",
                words: [],
                timing: TimingMetrics(audioSeconds: sec, melMs: 0, encoderMs: 0, decoderMs: 0, alignMs: 0, totalMs: 0, tokenCount: 0)
            )
        }

        try ensureLoaded(computeUnits: resolvedPreprocessorComputeUnits)

        let audioSeconds = Double(samples.count) / Double(Self.sampleRate)
        let startedAt = Date()
        let clock = ContinuousClock()
        let tStart = clock.now

        let starts: [Int]
        if samples.count <= Self.maxAudioSamples {
            starts = [0]
        } else {
            var arr: [Int] = []
            var pos = 0
            while pos < samples.count {
                arr.append(pos)
                if pos + Self.maxAudioSamples >= samples.count { break }
                pos += Self.chunkStepSamples
            }
            starts = arr
        }

        let halfOverlap = Self.chunkOverlapSeconds * 0.5
        func runChunks(emitProgress: Bool) throws -> (tokens: [(id: Int, time: Double)], encMs: Double, decMs: Double) {
            var tokens: [(id: Int, time: Double)] = []
            var encTotal = 0.0
            var decTotal = 0.0
            var partialText = PartialText()
            for (idx, startSample) in starts.enumerated() {
                try Task.checkCancellation()
                // Nothing here suspends, so without a pool per chunk Core ML's autoreleased outputs pile up until the
                // call returns, over 800 MB for an hour of audio.
                try autoreleasepool {
                    let endSample = min(startSample + Self.maxAudioSamples, samples.count)
                    let chunkStart = Double(startSample) / Double(Self.sampleRate)
                    let chunkEnd = Double(endSample) / Double(Self.sampleRate)
                    let (chunkTokens, encMs, decMs) = try decodeChunk(
                        samples[startSample..<endSample],
                        chunkStartSec: chunkStart
                    )
                    encTotal += encMs
                    decTotal += decMs

                    let lo = idx > 0 ? chunkStart + halfOverlap : -1.0
                    let hi = idx + 1 < starts.count ? chunkEnd - halfOverlap : .infinity
                    let kept = chunkTokens.filter { $0.time >= lo && $0.time < hi }
                    tokens += kept

                    if emitProgress {
                        let partial = partialText.append(kept.map(\.id), vocab: vocab)
                        onProgress(TranscriptionProgress(
                            sourceName: sourceName,
                            stage: .transcribing,
                            startedAt: startedAt,
                            completedChunks: idx + 1,
                            totalChunks: starts.count,
                            processedAudioSeconds: min(audioSeconds, chunkEnd),
                            totalAudioSeconds: audioSeconds,
                            elapsedInferenceSeconds: elapsedMs(since: tStart, clock: clock) / 1000.0,
                            decodeFraction: 1.0,
                            partialText: partial
                        ))
                    }
                }
            }
            return (tokens, encTotal, decTotal)
        }

        var (allTokens, totalEncMs, totalDecMs) = try runChunks(emitProgress: true)

        // Guard against ANE driver regressions on palettized lut4/lut6 ops returning all-blank frames.
        if loadedComputeUnits == .cpuAndNeuralEngine,
           allTokens.isEmpty,
           samples.count >= 8_000,
           fallbackPreprocessorComputeUnits == nil {
            let fallback: MLComputeUnits
            #if os(macOS)
            fallback = .cpuAndGPU
            #else
            fallback = .cpuOnly
            #endif
            fallbackPreprocessorComputeUnits = fallback
            try ensureLoaded(computeUnits: fallback)
            (allTokens, totalEncMs, totalDecMs) = try runChunks(emitProgress: true)
        }

        let (rawText, rawWords) = Self.buildTextAndWords(
            vocab: vocab,
            tokens: allTokens,
            audioSeconds: audioSeconds
        )

        var finalText = rawText
        var editMs = 0.0
        if mode == .clean, !rawText.isEmpty {
            try Task.checkCancellation()
            if let editor {
                let edited = try await editor.edit(rawText, applyITN: true, computeUnits: resolvedEditComputeUnits)
                finalText = edited.text
                editMs = edited.editMs
            } else {
                finalText = OfflineITNFormatter.format(rawText)
            }
        }

        let totalMs = elapsedMs(since: tStart, clock: clock)
        let finalWords: [TimedWord]
        if timestamps {
            finalWords = Self.reconcileWords(rawWords: rawWords, finalText: finalText)
        } else {
            finalWords = []
        }

        return TranscriptionResult(
            text: finalText,
            words: finalWords,
            timing: TimingMetrics(
                audioSeconds: audioSeconds,
                melMs: 0,
                encoderMs: totalEncMs,
                decoderMs: totalDecMs,
                alignMs: editMs,
                totalMs: totalMs,
                tokenCount: allTokens.count
            )
        )
    }

    private func ensureLoaded(computeUnits: MLComputeUnits) throws {
        if preprocessor != nil, decoder != nil, joint != nil, loadedComputeUnits == computeUnits {
            return
        }
        guard let installed = KirinkiCoreMLModelStore.installed(in: modelDirectoryURL, requiresMarker: requireMarker) else {
            currentStatus = .missingModel(path: modelDirectoryURL.path)
            throw KirinkiCoreMLError.missingModel(modelDirectoryURL.path)
        }
        currentStatus = .loading
        do {
            vocab = try Self.loadVocab(from: installed.parakeetVocab)
            let preConfig = MLModelConfiguration()
            preConfig.computeUnits = computeUnits
            let cpuConfig = MLModelConfiguration()
            cpuConfig.computeUnits = .cpuOnly
            let pre = try MLModel(contentsOf: installed.preprocessor, configuration: preConfig)
            // Small single-token recurrent steps avoid ANE dispatch overhead and palettized quirks.
            let dec = try MLModel(contentsOf: installed.decoder, configuration: cpuConfig)
            let jnt = try MLModel(contentsOf: installed.joint, configuration: cpuConfig)

            // Resolve input tensor shapes and dtypes dynamically once per load.
            let encDesc = jnt.modelDescription.inputDescriptionsByName["encoder_step"]?.multiArrayConstraint
            if let dims = encDesc?.shape, dims.count >= 2, dims[1].intValue > 0 {
                encoderDim = dims[1].intValue
            }
            let encStepType = encDesc?.dataType ?? .float32
            let hType = dec.modelDescription.inputDescriptionsByName["h_in"]?.multiArrayConstraint?.dataType ?? .float32
            let cType = dec.modelDescription.inputDescriptionsByName["c_in"]?.multiArrayConstraint?.dataType ?? .float32

            let sigBuf = try MLMultiArray(shape: [1, NSNumber(value: Self.maxAudioSamples)], dataType: .float32)
            let lenBuf = try MLMultiArray(shape: [1], dataType: .int32)
            audioSignalBuf = sigBuf
            audioLengthBuf = lenBuf
            preprocessorProvider = try MLDictionaryFeatureProvider(dictionary: [
                "audio_signal": MLFeatureValue(multiArray: sigBuf),
                "audio_length": MLFeatureValue(multiArray: lenBuf),
            ])
            targetsBuf = try MLMultiArray(shape: [1, 1], dataType: .int32)
            targetLengthBuf = try MLMultiArray(shape: [1], dataType: .int32)
            hStateBuf = try MLMultiArray(shape: [1, 1, NSNumber(value: Self.decoderHidden)], dataType: hType)
            cStateBuf = try MLMultiArray(shape: [1, 1, NSNumber(value: Self.decoderHidden)], dataType: cType)
            encStepBuf = try MLMultiArray(shape: [1, NSNumber(value: encoderDim), 1], dataType: encStepType)
            targetLengthBuf?[0] = NSNumber(value: 1)

            if let editURL = installed.editModel, let editVocabURL = installed.editVocab {
                editor = KirinkiEditActor(modelURL: editURL, vocabURL: editVocabURL, configURL: installed.editConfig)
            } else {
                editor = nil
            }

            preprocessor = pre
            decoder = dec
            joint = jnt
            loadedComputeUnits = computeUnits
            currentStatus = readyStatus
        } catch {
            currentStatus = .failed(error.localizedDescription)
            throw error
        }
    }

    /// Not private, so a test can cancel a chunk without the checks around it.
    func decodeChunk(
        _ samples: ArraySlice<Float>,
        chunkStartSec: Double,
        cancellable: Bool = true
    ) throws -> (tokens: [(id: Int, time: Double)], encMs: Double, decMs: Double) {
        guard let preprocessor, let decoder, let joint,
              let audioSignalBuf, let audioLengthBuf,
              let targetsBuf, let targetLengthBuf,
              let hStateBuf, let cStateBuf, let encStepBuf else {
            throw KirinkiCoreMLError.missingModel(modelDirectoryURL.path)
        }

        let n = min(samples.count, Self.maxAudioSamples)
        let audioPtr = audioSignalBuf.dataPointer.assumingMemoryBound(to: Float.self)
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress {
                audioPtr.update(from: base, count: n)
            }
        }
        if n < Self.maxAudioSamples {
            audioPtr.advanced(by: n).initialize(repeating: 0, count: Self.maxAudioSamples - n)
        }
        audioLengthBuf.dataPointer.assumingMemoryBound(to: Int32.self)[0] = Int32(n)

        let clock = ContinuousClock()
        let encStart = clock.now
        let preInput = try preprocessorProvider ?? MLDictionaryFeatureProvider(dictionary: [
            "audio_signal": MLFeatureValue(multiArray: audioSignalBuf),
            "audio_length": MLFeatureValue(multiArray: audioLengthBuf),
        ])
        let preOut = try preprocessor.prediction(from: preInput)
        let encMs = elapsedMs(since: encStart, clock: clock)

        guard let enc = preOut.featureValue(for: "encoder")?.multiArrayValue,
              let encLenArr = preOut.featureValue(for: "encoder_length")?.multiArrayValue,
              enc.shape.count == 3 else {
            throw KirinkiCoreMLError.invalidModelOutput("missing encoder or encoder_length")
        }

        let encDim = enc.shape[1].intValue
        let encMaxFrames = enc.shape[2].intValue
        let rawEncLen = try Self.readScalarInt(encLenArr, name: "encoder_length")
        guard rawEncLen >= 0 else {
            throw KirinkiCoreMLError.invalidModelOutput("negative encoder_length")
        }
        let encLen = min(rawEncLen, encMaxFrames)
        let decStart = clock.now

        zeroArray(hStateBuf)
        zeroArray(cStateBuf)
        targetsBuf.dataPointer.assumingMemoryBound(to: Int32.self)[0] = Self.blankID
        targetLengthBuf.dataPointer.assumingMemoryBound(to: Int32.self)[0] = 1

        var decOut = try decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "targets": MLFeatureValue(multiArray: targetsBuf),
            "target_length": MLFeatureValue(multiArray: targetLengthBuf),
            "h_in": MLFeatureValue(multiArray: hStateBuf),
            "c_in": MLFeatureValue(multiArray: cStateBuf),
        ]))
        guard var decStep = decOut.featureValue(for: "decoder")?.multiArrayValue else {
            throw KirinkiCoreMLError.invalidModelOutput("missing initial decoder output")
        }

        // NeMo RNNT blank-SOS convention: keep h/c at zero until the first non-blank token.
        var curH = hStateBuf
        var curC = cStateBuf

        var tokens: [(id: Int, time: Double)] = []
        var t = 0
        var emittedAtT = 0
        let s1 = enc.strides[1].intValue
        let s2 = enc.strides[2].intValue
        let dstStride = encStepBuf.strides.count > 1 ? encStepBuf.strides[1].intValue : 1
        let copyDim = min(encDim, encoderDim)

        // Pre-transpose contiguous [1, encDim, encMaxFrames] Float32 encoder output once via vDSP_mtrans so each
        // TDT frame step is a single contiguous memcpy instead of a 512-element stride-188 gather.
        let useTransposedF32 = enc.dataType == .float32 && encStepBuf.dataType == .float32
            && s2 == 1 && s1 == encMaxFrames && dstStride == 1 && encLen > 0 && copyDim == encDim
        if useTransposedF32 {
            let needed = encMaxFrames * encDim
            if encTransposedF32.count < needed {
                encTransposedF32 = [Float](repeating: 0, count: needed)
            }
            withExtendedLifetime(enc) {
                let sp = enc.dataPointer.assumingMemoryBound(to: Float.self)
                encTransposedF32.withUnsafeMutableBufferPointer { dstBuf in
                    if let dp = dstBuf.baseAddress {
                        vDSP_mtrans(sp, 1, dp, 1, vDSP_Length(encMaxFrames), vDSP_Length(encDim))
                    }
                }
            }
        }

        var jointProvider = try MLDictionaryFeatureProvider(dictionary: [
            "encoder_step": MLFeatureValue(multiArray: encStepBuf),
            "decoder_step": MLFeatureValue(multiArray: decStep),
        ])

        while t < encLen {
            // Stop waits for a running preview, so leave as soon as it is cancelled.
            if cancellable { try Task.checkCancellation() }
            if useTransposedF32 {
                let dp = encStepBuf.dataPointer.assumingMemoryBound(to: Float.self)
                encTransposedF32.withUnsafeBufferPointer { tb in
                    if let base = tb.baseAddress {
                        memcpy(dp, base.advanced(by: t * encDim), encDim * MemoryLayout<Float>.size)
                    }
                }
            } else {
                copyEncoderSlice(from: enc, frame: t, dim: encDim, s1: s1, s2: s2, into: encStepBuf)
            }
            let jOut = try joint.prediction(from: jointProvider)
            guard let tokArr = jOut.featureValue(for: "token_id")?.multiArrayValue,
                  let durArr = jOut.featureValue(for: "duration")?.multiArrayValue else {
                throw KirinkiCoreMLError.invalidModelOutput("missing token_id or duration")
            }
            let tok = try Self.readScalarInt(tokArr, name: "token_id")
            let dur = try Self.readScalarInt(durArr, name: "duration")
            guard tok >= 0, let tok32 = Int32(exactly: tok) else {
                throw KirinkiCoreMLError.invalidModelOutput("invalid token_id")
            }
            guard dur >= 0 else {
                throw KirinkiCoreMLError.invalidModelOutput("negative duration")
            }
            if tok == Int(Self.blankID) {
                t += max(1, dur)
                emittedAtT = 0
            } else {
                tokens.append((id: tok, time: chunkStartSec + Double(t) * Self.frameDurationSeconds))
                targetsBuf.dataPointer.assumingMemoryBound(to: Int32.self)[0] = tok32
                decOut = try decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                    "targets": MLFeatureValue(multiArray: targetsBuf),
                    "target_length": MLFeatureValue(multiArray: targetLengthBuf),
                    "h_in": MLFeatureValue(multiArray: curH),
                    "c_in": MLFeatureValue(multiArray: curC),
                ]))
                guard let nextDec = decOut.featureValue(for: "decoder")?.multiArrayValue,
                      let nextH = decOut.featureValue(for: "h_out")?.multiArrayValue,
                      let nextC = decOut.featureValue(for: "c_out")?.multiArrayValue else {
                    throw KirinkiCoreMLError.invalidModelOutput("missing decoder state output")
                }
                decStep = nextDec
                curH = nextH
                curC = nextC
                jointProvider = try MLDictionaryFeatureProvider(dictionary: [
                    "encoder_step": MLFeatureValue(multiArray: encStepBuf),
                    "decoder_step": MLFeatureValue(multiArray: decStep),
                ])
                if dur > 0 {
                    t += dur
                    emittedAtT = 0
                } else {
                    emittedAtT += 1
                    if emittedAtT >= Self.maxSymbolsPerStep {
                        t += 1
                        emittedAtT = 0
                    }
                }
            }
        }

        let decMs = elapsedMs(since: decStart, clock: clock)
        return (tokens, encMs, decMs)
    }

    @inline(__always)
    private static func readScalarInt(_ array: MLMultiArray, name: String) throws -> Int {
        guard array.count > 0 else {
            throw KirinkiCoreMLError.invalidModelOutput("empty \(name)")
        }
        return try withExtendedLifetime(array) {
            let raw = UnsafeRawPointer(array.dataPointer)
            switch array.dataType {
            case .int32:
                return Int(raw.loadUnaligned(as: Int32.self))
            case .float32:
                let v = raw.loadUnaligned(as: Float.self)
                guard v.isFinite, v >= Float(Int32.min), v < Float(Int32.max) else {
                    throw KirinkiCoreMLError.invalidModelOutput("non-finite or out-of-range \(name)")
                }
                return Int(Int32(v))
            case .float16:
                let v = raw.loadUnaligned(as: Float16.self)
                guard v.isFinite else {
                    throw KirinkiCoreMLError.invalidModelOutput("non-finite \(name)")
                }
                return Int(v)
            case .double:
                let v = raw.loadUnaligned(as: Double.self)
                guard v.isFinite, v >= Double(Int32.min), v <= Double(Int32.max) else {
                    throw KirinkiCoreMLError.invalidModelOutput("non-finite or out-of-range \(name)")
                }
                return Int(Int32(v))
            default:
                let v = array[0].doubleValue
                guard v.isFinite, v >= Double(Int32.min), v <= Double(Int32.max) else {
                    throw KirinkiCoreMLError.invalidModelOutput("non-finite or out-of-range \(name)")
                }
                return Int(Int32(v))
            }
        }
    }

    private func zeroArray(_ array: MLMultiArray) {
        let count = array.count
        switch array.dataType {
        case .float16:
            array.dataPointer.assumingMemoryBound(to: Float16.self).initialize(repeating: 0, count: count)
        case .float32:
            array.dataPointer.assumingMemoryBound(to: Float.self).initialize(repeating: 0, count: count)
        case .double:
            array.dataPointer.assumingMemoryBound(to: Double.self).initialize(repeating: 0, count: count)
        default:
            for i in 0..<count { array[i] = 0 }
        }
    }

    private func copyEncoderSlice(
        from enc: MLMultiArray,
        frame t: Int,
        dim: Int,
        s1: Int,
        s2: Int,
        into dst: MLMultiArray
    ) {
        let copyDim = min(dim, encoderDim)
        let dStride = dst.strides.count > 1 ? dst.strides[1].intValue : 1
        let base = t * s2
        if enc.dataType == .float32 && dst.dataType == .float32 {
            let sp = enc.dataPointer.assumingMemoryBound(to: Float.self)
            let dp = dst.dataPointer.assumingMemoryBound(to: Float.self)
            for d in 0..<copyDim { dp[d * dStride] = sp[d * s1 + base] }
        } else if enc.dataType == .float16 && dst.dataType == .float32 {
            let sp = enc.dataPointer.assumingMemoryBound(to: Float16.self)
            let dp = dst.dataPointer.assumingMemoryBound(to: Float.self)
            for d in 0..<copyDim { dp[d * dStride] = Float(sp[d * s1 + base]) }
        } else if enc.dataType == .float16 && dst.dataType == .float16 {
            let sp = enc.dataPointer.assumingMemoryBound(to: Float16.self)
            let dp = dst.dataPointer.assumingMemoryBound(to: Float16.self)
            for d in 0..<copyDim { dp[d * dStride] = sp[d * s1 + base] }
        } else if enc.dataType == .float32 && dst.dataType == .float16 {
            let sp = enc.dataPointer.assumingMemoryBound(to: Float.self)
            let dp = dst.dataPointer.assumingMemoryBound(to: Float16.self)
            for d in 0..<copyDim { dp[d * dStride] = Float16(sp[d * s1 + base]) }
        } else {
            for d in 0..<copyDim {
                dst[[0, NSNumber(value: d), 0]] = enc[[0, NSNumber(value: d), NSNumber(value: t)]]
            }
        }
    }

    private func elapsedMs(since start: ContinuousClock.Instant, clock: ContinuousClock) -> Double {
        let dt = clock.now - start
        return Double(dt.components.seconds) * 1000.0 + Double(dt.components.attoseconds) / 1e15
    }

    public static let maxVocabSize = 4_096

    static func loadVocab(from url: URL) throws -> [String] {
        let data = try Data(contentsOf: url)
        if let list = try? JSONDecoder().decode([String].self, from: data) {
            guard list.count <= maxVocabSize else {
                throw KirinkiCoreMLError.invalidModelOutput("vocabulary size \(list.count) exceeds limit \(maxVocabSize)")
            }
            return list
        }
        let dict = try JSONDecoder().decode([String: String].self, from: data)
        guard dict.count <= maxVocabSize else {
            throw KirinkiCoreMLError.invalidModelOutput("vocabulary entry count \(dict.count) exceeds limit \(maxVocabSize)")
        }
        var maxIdx = -1
        var seenIndices = Set<Int>()
        seenIndices.reserveCapacity(dict.count)
        var validated: [(Int, String)] = []
        validated.reserveCapacity(dict.count)
        for (k, v) in dict {
            guard let idx = Int(k), idx >= 0, idx < maxVocabSize else {
                throw KirinkiCoreMLError.invalidModelOutput("vocabulary index out of range: \(k)")
            }
            guard seenIndices.insert(idx).inserted else {
                throw KirinkiCoreMLError.invalidModelOutput("duplicate vocabulary index: \(idx)")
            }
            if idx > maxIdx { maxIdx = idx }
            validated.append((idx, v))
        }
        var arr = [String](repeating: "", count: max(0, maxIdx + 1))
        for (idx, v) in validated {
            arr[idx] = v
        }
        return arr
    }

    /// `detokenize` of every token so far, without reading the whole recording again after each chunk. Words before the
    /// last word start can't change, so they are kept as text.
    struct PartialText {
        private var settled = ""
        private(set) var openTokenIDs: [Int] = []

        mutating func append(_ tokenIDs: [Int], vocab: [String]) -> String {
            openTokenIDs += tokenIDs
            // Cut only before "▁" and an ASCII letter or sign, which no neighbouring piece can join into one character.
            let cut = openTokenIDs.lastIndex { id in
                guard id >= 0, id < vocab.count else { return false }
                var scalars = vocab[id].unicodeScalars.makeIterator()
                guard scalars.next() == "\u{2581}", let next = scalars.next() else { return false }
                return next.isASCII && next.value > 32
            }
            if let cut, cut > 0 {
                settled = Self.join(settled, detokenize(vocab: vocab, tokenIDs: Array(openTokenIDs[..<cut])))
                openTokenIDs.removeFirst(cut)
            }
            return Self.join(settled, detokenize(vocab: vocab, tokenIDs: openTokenIDs))
        }

        private static func join(_ head: String, _ tail: String) -> String {
            head.isEmpty ? tail : tail.isEmpty ? head : head + " " + tail
        }
    }

    static func detokenize(vocab: [String], tokenIDs: [Int]) -> String {
        var joined = ""
        for tid in tokenIDs where tid >= 0 && tid < vocab.count {
            joined += vocab[tid]
        }
        return joined
            .replacingOccurrences(of: "\u{2581}", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    static func buildTextAndWords(
        vocab: [String],
        tokens: [(id: Int, time: Double)],
        audioSeconds: Double
    ) -> (text: String, words: [TimedWord]) {
        var words: [TimedWord] = []
        var currentText = ""
        var currentStart = 0.0

        func flush(endTime: Double) {
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let start = max(0, min(currentStart, audioSeconds))
            let end = max(start, min(max(endTime, start + frameDurationSeconds), audioSeconds))
            words.append(TimedWord(text: trimmed, start: start, end: end))
            currentText = ""
        }

        for tok in tokens where tok.id >= 0 && tok.id < vocab.count {
            let piece = vocab[tok.id]
            if piece.hasPrefix("\u{2581}") {
                flush(endTime: tok.time)
                let clean = piece.replacingOccurrences(of: "\u{2581}", with: "")
                if !clean.isEmpty {
                    currentText = clean
                    currentStart = tok.time
                }
            } else {
                if currentText.isEmpty { currentStart = tok.time }
                currentText += piece
            }
        }
        flush(endTime: audioSeconds)
        return (words.map(\.text).joined(separator: " "), words)
    }

    private static func reconcileWords(rawWords: [TimedWord], finalText: String) -> [TimedWord] {
        let finalTokens = finalText.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !finalTokens.isEmpty else { return [] }
        guard finalTokens.count == rawWords.count else {
            return rawWords
        }
        return zip(rawWords, finalTokens).map { raw, tok in
            TimedWord(id: raw.id, text: tok, start: raw.start, end: raw.end)
        }
    }
}

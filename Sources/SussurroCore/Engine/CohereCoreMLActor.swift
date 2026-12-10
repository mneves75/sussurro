import CoreML
import Foundation

/// Actor-isolated Core ML runtime for Cohere Transcribe 2.0 Nano (`int8` encoder + external-embedding decoder).
/// Runs strictly on `.cpuAndNeuralEngine` (never `.all` / GPU) so memory residency stays on the Neural Engine
/// and out of tight extension dirty RAM, using strict actor isolation.
public actor CohereCoreMLActor: TranscriptionEngine {
    public static let tMel = 3_504
    public static let tEnc = 438
    public static let melBins = 128
    public static let vocabSize = 16_384
    public static let embedDim = 1_024
    public static let decoderLayers = 4
    public static let kvHeads = 4
    public static let crossHeads = 8
    public static let headDim = 128
    public static let maxDecodeTokens = 256
    public static let eosTokenID = 3
    public static let maxConsecutiveRepeat = 16
    private static let maskNegInf = Float16(-10_000.0)

    private struct LoadedRuntime {
        let installed: CohereCoreMLModelStore.Installed
        let encoder: MLModel
        let decoder: MLModel
        let embedTokensData: Data
        let embedScalesData: Data
        let ropeCosData: Data
        let ropeSinData: Data
        let melFiltersTransposed: [Float]
        let tokenizer: CohereCoreMLTokenizer
    }

    private let modelDirectoryURL: URL
    private let requireMarker: Bool
    private var runtime: LoadedRuntime?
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

    public func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {
        _ = try ensureLoaded()
    }

    public func keepWarm() async {}

    public func unload() async {
        runtime = nil
        currentStatus = .unloaded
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
            return TranscriptionResult(
                text: "",
                words: [],
                timing: TimingMetrics(audioSeconds: 0, melMs: 0, encoderMs: 0, decoderMs: 0, alignMs: 0, totalMs: 0, tokenCount: 0)
            )
        }
        let loaded = try ensureLoaded()
        let audioSeconds = Double(samples.count) / CohereCoreMLFrontend.sampleRate
        guard !CohereCoreMLFrontend.isSilent(samples[...]) else {
            return TranscriptionResult(
                text: "",
                words: [],
                timing: TimingMetrics(audioSeconds: audioSeconds, melMs: 0, encoderMs: 0, decoderMs: 0, alignMs: 0, totalMs: 0, tokenCount: 0)
            )
        }

        let chunks = CohereCoreMLFrontend.splitChunks(samples)
        let prompt = Self.promptTokens(for: language, mode: mode)
        let startAll = ContinuousClock.now
        var parts: [String] = []
        parts.reserveCapacity(chunks.count)
        var totalMelMs = 0.0
        var totalEncMs = 0.0
        var totalDecMs = 0.0
        var totalTokens = 0

        for chunk in chunks {
            try Task.checkCancellation()
            guard !CohereCoreMLFrontend.isSilent(chunk) else { continue }
            let outcome = try autoreleasepool {
                try transcribeChunk(chunk, prompt: prompt, loaded: loaded)
            }
            totalMelMs += outcome.melMs
            totalEncMs += outcome.encMs
            totalDecMs += outcome.decMs
            totalTokens += outcome.tokenCount
            if !outcome.text.isEmpty {
                parts.append(outcome.text)
            }
        }

        let totalMs = durationMs(since: startAll)
        let alignmentNote = timestamps ? "Word timestamps require Metal 4 GPU backend." : nil
        return TranscriptionResult(
            text: CohereCoreMLFrontend.joinTranscripts(parts),
            words: [],
            timing: TimingMetrics(
                audioSeconds: audioSeconds,
                melMs: totalMelMs,
                encoderMs: totalEncMs,
                decoderMs: totalDecMs,
                alignMs: 0,
                totalMs: totalMs,
                tokenCount: totalTokens
            ),
            alignmentError: alignmentNote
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

    private func ensureLoaded() throws -> LoadedRuntime {
        if let runtime {
            return runtime
        }
        guard let installed = CohereCoreMLModelStore.installed(in: modelDirectoryURL, requiresMarker: requireMarker) else {
            currentStatus = .missingModel(path: modelDirectoryURL.path)
            throw CohereCoreMLRuntimeError.modelNotInstalled(modelDirectoryURL.path)
        }

        currentStatus = .loading
        do {
            let embedTokensData = try Self.mapFile(
                installed.embedTokens,
                expectedBytes: Self.vocabSize * Self.embedDim
            )
            let embedScalesData = try Self.mapFile(
                installed.embedScales,
                expectedBytes: Self.vocabSize * MemoryLayout<Float16>.size
            )
            let ropeCosData = try Self.mapFile(
                installed.ropeCos,
                expectedBytes: Self.maxDecodeTokens * Self.headDim * MemoryLayout<Float16>.size
            )
            let ropeSinData = try Self.mapFile(
                installed.ropeSin,
                expectedBytes: Self.maxDecodeTokens * Self.headDim * MemoryLayout<Float16>.size
            )
            let melFiltersTransposed = try CohereCoreMLFrontend.loadTransposedMelFilters(from: installed.melFilters)
            let tokenizer = try CohereCoreMLTokenizer(contentsOf: installed.tokenizer, expectedVocabSize: Self.vocabSize)

            let config = MLModelConfiguration()
            config.computeUnits = .cpuAndNeuralEngine
            let encoderModel = try MLModel(contentsOf: installed.encoder, configuration: config)
            let decoderModel = try MLModel(contentsOf: installed.decoder, configuration: config)

            guard Self.matchesShape(encoderModel, input: "mel", expected: [1, Self.tMel, Self.melBins]),
                  Self.matchesShape(decoderModel, input: "token_embed", expected: [1, 1, Self.embedDim]),
                  Self.matchesShape(decoderModel, input: "cross_k", expected: [Self.decoderLayers, Self.crossHeads, Self.tEnc, Self.headDim]) else {
                throw CohereCoreMLRuntimeError.invalidModelShape
            }

            let loaded = LoadedRuntime(
                installed: installed,
                encoder: encoderModel,
                decoder: decoderModel,
                embedTokensData: embedTokensData,
                embedScalesData: embedScalesData,
                ropeCosData: ropeCosData,
                ropeSinData: ropeSinData,
                melFiltersTransposed: melFiltersTransposed,
                tokenizer: tokenizer
            )
            self.runtime = loaded
            self.currentStatus = .ready(quantization: .int8, encoder: .neuralEngine)
            return loaded
        } catch {
            self.currentStatus = .failed(error.localizedDescription)
            throw error
        }
    }

    private struct ChunkOutcome {
        let text: String
        let melMs: Double
        let encMs: Double
        let decMs: Double
        let tokenCount: Int
    }

    private func transcribeChunk(
        _ samples: ArraySlice<Float>,
        prompt: [Int32],
        loaded: LoadedRuntime
    ) throws -> ChunkOutcome {
        let t0 = ContinuousClock.now
        let (melF32, validMel) = CohereCoreMLFrontend.extractMel(
            samples: samples,
            melFiltersTransposed: loaded.melFiltersTransposed
        )
        let melMs = durationMs(since: t0)
        guard validMel > 0 else {
            return ChunkOutcome(text: "", melMs: melMs, encMs: 0, decMs: 0, tokenCount: 0)
        }

        let melArr = try MLMultiArray(shape: [1, NSNumber(value: Self.tMel), NSNumber(value: Self.melBins)], dataType: .float16)
        let m1Arr = try MLMultiArray(shape: [1, 1, NSNumber(value: Self.tMel / 2), 1], dataType: .float16)
        let m2Arr = try MLMultiArray(shape: [1, 1, NSNumber(value: Self.tMel / 4), 1], dataType: .float16)
        let m3Arr = try MLMultiArray(shape: [1, 1, NSNumber(value: Self.tMel / 8), 1], dataType: .float16)
        let emArr = try MLMultiArray(shape: [1, NSNumber(value: Self.tEnc)], dataType: .float16)

        let melPtr = melArr.dataPointer.bindMemory(to: Float16.self, capacity: Self.tMel * Self.melBins)
        memset(melPtr, 0, Self.tMel * Self.melBins * MemoryLayout<Float16>.size)
        let activeMelCount = validMel * Self.melBins
        for i in 0..<activeMelCount {
            melPtr[i] = Float16(melF32[i])
        }

        let (l1, l2, l3) = CohereCoreMLFrontend.subsamplingStepLens(validMel)
        Self.fillBinaryMask(m1Arr, count: Self.tMel / 2, valid: l1)
        Self.fillBinaryMask(m2Arr, count: Self.tMel / 4, valid: l2)
        Self.fillBinaryMask(m3Arr, count: Self.tMel / 8, valid: l3)
        Self.fillBinaryMask(emArr, count: Self.tEnc, valid: l3)

        let tEnc0 = ContinuousClock.now
        let encProvider = try MLDictionaryFeatureProvider(dictionary: [
            "mel": MLFeatureValue(multiArray: melArr),
            "sub_mask1": MLFeatureValue(multiArray: m1Arr),
            "sub_mask2": MLFeatureValue(multiArray: m2Arr),
            "sub_mask3": MLFeatureValue(multiArray: m3Arr),
            "enc_mask": MLFeatureValue(multiArray: emArr),
        ])
        let encOut = try loaded.encoder.prediction(from: encProvider)
        let encMs = durationMs(since: tEnc0)

        guard let srcCK = encOut.featureValue(for: "cross_k")?.multiArrayValue,
              let srcCV = encOut.featureValue(for: "cross_v")?.multiArrayValue else {
            throw CohereCoreMLRuntimeError.missingOutput("cross_kv")
        }

        let ckArr = try MLMultiArray(
            shape: [NSNumber(value: Self.decoderLayers), NSNumber(value: Self.crossHeads), NSNumber(value: Self.tEnc), NSNumber(value: Self.headDim)],
            dataType: .float16
        )
        let cvArr = try MLMultiArray(
            shape: [NSNumber(value: Self.decoderLayers), NSNumber(value: Self.crossHeads), NSNumber(value: Self.tEnc), NSNumber(value: Self.headDim)],
            dataType: .float16
        )
        Self.copyFloat16(from: srcCK, to: ckArr)
        Self.copyFloat16(from: srcCV, to: cvArr)

        let cbArr = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: Self.tEnc)], dataType: .float16)
        let cbPtr = cbArr.dataPointer.bindMemory(to: Float16.self, capacity: Self.tEnc)
        for i in 0..<Self.tEnc {
            cbPtr[i] = i < l3 ? Float16(0.0) : Self.maskNegInf
        }

        let skArr = try MLMultiArray(
            shape: [NSNumber(value: Self.decoderLayers), NSNumber(value: Self.kvHeads), NSNumber(value: Self.maxDecodeTokens), NSNumber(value: Self.headDim)],
            dataType: .float16
        )
        let svArr = try MLMultiArray(
            shape: [NSNumber(value: Self.decoderLayers), NSNumber(value: Self.kvHeads), NSNumber(value: Self.maxDecodeTokens), NSNumber(value: Self.headDim)],
            dataType: .float16
        )
        let cacheCount = Self.decoderLayers * Self.kvHeads * Self.maxDecodeTokens * Self.headDim
        let skPtr = skArr.dataPointer.bindMemory(to: Float16.self, capacity: cacheCount)
        let svPtr = svArr.dataPointer.bindMemory(to: Float16.self, capacity: cacheCount)
        memset(skPtr, 0, cacheCount * MemoryLayout<Float16>.size)
        memset(svPtr, 0, cacheCount * MemoryLayout<Float16>.size)

        let tokEmbArr = try MLMultiArray(shape: [1, 1, NSNumber(value: Self.embedDim)], dataType: .float16)
        let cosArr = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: Self.headDim)], dataType: .float16)
        let sinArr = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: Self.headDim)], dataType: .float16)
        let sbArr = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: Self.maxDecodeTokens + 1)], dataType: .float16)

        let tokEmbPtr = tokEmbArr.dataPointer.bindMemory(to: Float16.self, capacity: Self.embedDim)
        let cosPtr = cosArr.dataPointer.bindMemory(to: Float16.self, capacity: Self.headDim)
        let sinPtr = sinArr.dataPointer.bindMemory(to: Float16.self, capacity: Self.headDim)
        let sbPtr = sbArr.dataPointer.bindMemory(to: Float16.self, capacity: Self.maxDecodeTokens + 1)

        let decProvider = try MLDictionaryFeatureProvider(dictionary: [
            "token_embed": MLFeatureValue(multiArray: tokEmbArr),
            "rope_cos": MLFeatureValue(multiArray: cosArr),
            "rope_sin": MLFeatureValue(multiArray: sinArr),
            "self_k_cache": MLFeatureValue(multiArray: skArr),
            "self_v_cache": MLFeatureValue(multiArray: svArr),
            "self_attn_bias": MLFeatureValue(multiArray: sbArr),
            "cross_k": MLFeatureValue(multiArray: ckArr),
            "cross_v": MLFeatureValue(multiArray: cvArr),
            "cross_attn_bias": MLFeatureValue(multiArray: cbArr),
        ])

        func runStep(tokenID: Int, step: Int) throws -> MLMultiArray {
            guard tokenID >= 0, tokenID < Self.vocabSize else {
                throw CohereCoreMLRuntimeError.nonFiniteLogits
            }
            Self.fillTokenEmbedding(
                tokenID: tokenID,
                embedTokensData: loaded.embedTokensData,
                embedScalesData: loaded.embedScalesData,
                into: tokEmbPtr
            )
            let ropeByteOffset = step * Self.headDim * MemoryLayout<Float16>.size
            let ropeBytes = Self.headDim * MemoryLayout<Float16>.size
            _ = loaded.ropeCosData.withUnsafeBytes { raw in
                memcpy(cosPtr, raw.baseAddress!.advanced(by: ropeByteOffset), ropeBytes)
            }
            _ = loaded.ropeSinData.withUnsafeBytes { raw in
                memcpy(sinPtr, raw.baseAddress!.advanced(by: ropeByteOffset), ropeBytes)
            }
            for i in 0..<Self.maxDecodeTokens {
                sbPtr[i] = i < step ? Float16(0.0) : Self.maskNegInf
            }
            sbPtr[Self.maxDecodeTokens] = Float16(0.0)

            let decOut = try loaded.decoder.prediction(from: decProvider)
            guard let nkArr = decOut.featureValue(for: "new_self_k")?.multiArrayValue,
                  let nvArr = decOut.featureValue(for: "new_self_v")?.multiArrayValue,
                  let logits = decOut.featureValue(for: "logits")?.multiArrayValue else {
                throw CohereCoreMLRuntimeError.missingOutput("decoder")
            }
            Self.scatterSelfKV(from: nkArr, into: skPtr, step: step)
            Self.scatterSelfKV(from: nvArr, into: svPtr, step: step)
            return logits
        }

        let tDec0 = ContinuousClock.now
        var lastLogits: MLMultiArray?
        for (step, tokenID) in prompt.enumerated() {
            lastLogits = try runStep(tokenID: Int(tokenID), step: step)
        }
        guard let initialLogits = lastLogits else {
            return ChunkOutcome(text: "", melMs: melMs, encMs: encMs, decMs: durationMs(since: tDec0), tokenCount: 0)
        }

        var generated: [Int] = []
        generated.reserveCapacity(64)
        var nextToken = try Self.argmaxFinite(initialLogits)
        var step = prompt.count
        var prevToken = -1
        var repeatCount = 0

        while nextToken != Self.eosTokenID {
            if nextToken == prevToken {
                repeatCount += 1
                if repeatCount > Self.maxConsecutiveRepeat { break }
            } else {
                prevToken = nextToken
                repeatCount = 1
            }
            generated.append(nextToken)
            guard step < Self.maxDecodeTokens else { break }
            let logits = try runStep(tokenID: nextToken, step: step)
            nextToken = try Self.argmaxFinite(logits)
            step += 1
        }
        let decMs = durationMs(since: tDec0)
        return ChunkOutcome(
            text: loaded.tokenizer.decode(generated),
            melMs: melMs,
            encMs: encMs,
            decMs: decMs,
            tokenCount: generated.count
        )
    }

    private func durationMs(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) * 1_000.0 + Double(elapsed.components.attoseconds) / 1e15
    }

    private static func fillTokenEmbedding(
        tokenID: Int,
        embedTokensData: Data,
        embedScalesData: Data,
        into dest: UnsafeMutablePointer<Float16>
    ) {
        let scale: Float = embedScalesData.withUnsafeBytes { raw in
            Float(raw.bindMemory(to: Float16.self)[tokenID])
        }
        embedTokensData.withUnsafeBytes { raw in
            let row = raw.baseAddress!
                .advanced(by: tokenID * embedDim)
                .assumingMemoryBound(to: Int8.self)
            for j in 0..<embedDim {
                dest[j] = Float16(Float(row[j]) * scale)
            }
        }
    }

    private static func fillBinaryMask(_ array: MLMultiArray, count: Int, valid: Int) {
        let ptr = array.dataPointer.bindMemory(to: Float16.self, capacity: count)
        for i in 0..<count {
            ptr[i] = i < valid ? Float16(1.0) : Float16(0.0)
        }
    }

    private static func isCompact(_ array: MLMultiArray) -> Bool {
        let shape = array.shape.map(\.intValue)
        let strides = array.strides.map(\.intValue)
        guard shape.count == strides.count else { return false }
        var expected = 1
        for i in stride(from: shape.count - 1, through: 0, by: -1) {
            if shape[i] > 1 && strides[i] != expected { return false }
            expected *= shape[i]
        }
        return true
    }

    private static func copyFloat16(from src: MLMultiArray, to dst: MLMultiArray) {
        let count = dst.count
        let dstPtr = dst.dataPointer.bindMemory(to: Float16.self, capacity: count)
        if src.dataType == .float16 && isCompact(src) && isCompact(dst) {
            memcpy(dstPtr, src.dataPointer, count * MemoryLayout<Float16>.size)
            return
        }
        let s = src.strides.map(\.intValue)
        let srcPtr = src.dataPointer.bindMemory(to: Float16.self, capacity: src.count)
        var outIdx = 0
        for l in 0..<decoderLayers {
            for h in 0..<crossHeads {
                for t in 0..<tEnc {
                    let base = l * s[0] + h * s[1] + t * s[2]
                    for d in 0..<headDim {
                        dstPtr[outIdx] = srcPtr[base + d * s[3]]
                        outIdx += 1
                    }
                }
            }
        }
    }

    private static func scatterSelfKV(from src: MLMultiArray, into dst: UnsafeMutablePointer<Float16>, step: Int) {
        let rowBytes = headDim * MemoryLayout<Float16>.size
        let layerHeads = decoderLayers * kvHeads
        if src.dataType == .float16 && isCompact(src) {
            let srcPtr = src.dataPointer.bindMemory(to: Float16.self, capacity: layerHeads * headDim)
            for lh in 0..<layerHeads {
                memcpy(dst + (lh * maxDecodeTokens + step) * headDim, srcPtr + lh * headDim, rowBytes)
            }
            return
        }
        let s = src.strides.map(\.intValue)
        let srcPtr = src.dataPointer.bindMemory(to: Float16.self, capacity: src.count)
        for l in 0..<decoderLayers {
            for h in 0..<kvHeads {
                let lh = l * kvHeads + h
                let dstRow = dst + (lh * maxDecodeTokens + step) * headDim
                let base = l * s[0] + h * s[1]
                for d in 0..<headDim {
                    dstRow[d] = srcPtr[base + d * s[3]]
                }
            }
        }
    }

    private static func argmaxFinite(_ logits: MLMultiArray) throws -> Int {
        let n = logits.count
        guard n > 0 else { throw CohereCoreMLRuntimeError.nonFiniteLogits }
        var bestIdx = 0
        var bestVal = -Float.infinity
        if logits.dataType == .float16 {
            let ptr = logits.dataPointer.bindMemory(to: Float16.self, capacity: n)
            let stride = logits.strides.last?.intValue ?? 1
            for i in 0..<n {
                let v = Float(ptr[i * stride])
                guard v.isFinite else { throw CohereCoreMLRuntimeError.nonFiniteLogits }
                if v > bestVal {
                    bestVal = v
                    bestIdx = i
                }
            }
            return bestIdx
        }
        if logits.dataType == .float32 {
            let ptr = logits.dataPointer.bindMemory(to: Float.self, capacity: n)
            let stride = logits.strides.last?.intValue ?? 1
            for i in 0..<n {
                let v = ptr[i * stride]
                guard v.isFinite else { throw CohereCoreMLRuntimeError.nonFiniteLogits }
                if v > bestVal {
                    bestVal = v
                    bestIdx = i
                }
            }
            return bestIdx
        }
        throw CohereCoreMLRuntimeError.invalidModelShape
    }

    private static func mapFile(_ url: URL, expectedBytes: Int) throws -> Data {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count == expectedBytes else {
            throw CohereCoreMLRuntimeError.invalidResourceSize(url.lastPathComponent)
        }
        return data
    }

    private static func matchesShape(_ model: MLModel, input name: String, expected: [Int]) -> Bool {
        guard let shape = model.modelDescription.inputDescriptionsByName[name]?.multiArrayConstraint?.shape else {
            return false
        }
        return shape.map(\.intValue) == expected
    }
}

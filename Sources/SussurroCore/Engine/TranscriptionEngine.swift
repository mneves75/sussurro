import Foundation

protocol TranscriptionFailure: LocalizedError {
    var message: String.LocalizationValue { get }
}

extension TranscriptionFailure {
    public var errorDescription: String? { String(localized: message) }
}

public enum EngineStatus: Equatable, Sendable {
    case unloaded
    case loading
    case ready(quantization: QuantizationMode, encoder: EncoderPreference)
    case missingModel(path: String)
    case failed(String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .unloaded: "Model Unloaded"
        case .loading: "Loading Model…"
        case let .ready(q, enc): "\(q.shortLabel) · \(enc == .gpu ? "Metal GPU" : "ANE")"
        case .missingModel: "Model Missing"
        case let .failed(msg): "Error: \(msg)"
        }
    }
}

public enum ModelBundleKind: String, Codable, Equatable, Sendable {
    case standardFP16
    case quantized
    case compact3Bit
    case coreMLNano
    case kirinki110M
    case full215B

    public var displayLabel: String {
        switch self {
        case .standardFP16: "Nano FP16"
        case .quantized: "Nano Q8/Q4"
        case .compact3Bit: "Compact 3-bit"
        case .coreMLNano: "Nano Core ML (ANE)"
        case .kirinki110M: "Kirinki-110M (EN · ANE)"
        case .full215B: "2.15B Full"
        }
    }
}

public struct LoadedEngineInfo: Equatable, Sendable {
    public let bundleKind: ModelBundleKind
    public let encoderWeights: String
    public let decoderPrecisionLabel: String
    public let gpuProfile: String
    public let hasWordTimestamps: Bool
    public let supportsBeamSearch: Bool

    public init(
        bundleKind: ModelBundleKind,
        encoderWeights: String,
        decoderPrecisionLabel: String,
        gpuProfile: String,
        hasWordTimestamps: Bool,
        supportsBeamSearch: Bool
    ) {
        self.bundleKind = bundleKind
        self.encoderWeights = encoderWeights
        self.decoderPrecisionLabel = decoderPrecisionLabel
        self.gpuProfile = gpuProfile
        self.hasWordTimestamps = hasWordTimestamps
        self.supportsBeamSearch = supportsBeamSearch
    }
}

public struct ModelFolderStatus: Equatable, Sendable {
    public let folderURL: URL
    public let hasRequiredWeights: Bool
    public let hasNeuralEngineEncoder: Bool
    public let missingFiles: [String]
    public let hasWordTimestamps: Bool
    public let bundleKind: ModelBundleKind
    public let hasPreQuantizedDecoder: Bool
    /// The compact bundle's decoder embedding format from `compact.json`, such as `q4_g32`, `tr3_g64` or `nf4_g64`.
    public let compactDecoderFormat: String?

    /// cohere-metal's beam kernel reads only a Q4 or trellis-coded compact decoder embedding.
    public var decoderSupportsBeam: Bool {
        guard bundleKind == .compact3Bit else { return true }
        let format = compactDecoderFormat ?? ""
        return format == "q4_g32" || format.hasPrefix("tr")
    }

    /// The compact decoder's format for the runtime label, such as `Q4` or `NF4`.
    public var compactDecoderLabel: String {
        compactDecoderFormat?.split(separator: "_").first.map { $0.uppercased() } ?? "unknown"
    }

    public var supportsNeuralEngine: Bool {
        hasNeuralEngineEncoder && bundleKind != .full215B && bundleKind != .compact3Bit && bundleKind != .coreMLNano && bundleKind != .kirinki110M
    }

    public var supportsDecoderPrecisionSelection: Bool {
        !hasPreQuantizedDecoder && bundleKind != .compact3Bit && bundleKind != .coreMLNano && bundleKind != .kirinki110M
    }

    public var supportsBeamSearch: Bool {
        decoderSupportsBeam && bundleKind != .coreMLNano && bundleKind != .kirinki110M
    }

    public init(
        folderURL: URL,
        hasRequiredWeights: Bool,
        hasNeuralEngineEncoder: Bool,
        missingFiles: [String],
        hasWordTimestamps: Bool = true,
        bundleKind: ModelBundleKind = .standardFP16,
        hasPreQuantizedDecoder: Bool = false,
        compactDecoderFormat: String? = nil
    ) {
        self.folderURL = folderURL
        self.hasRequiredWeights = hasRequiredWeights
        self.hasNeuralEngineEncoder = hasNeuralEngineEncoder
        self.missingFiles = missingFiles
        self.hasWordTimestamps = hasWordTimestamps
        self.bundleKind = bundleKind
        self.hasPreQuantizedDecoder = hasPreQuantizedDecoder
        self.compactDecoderFormat = compactDecoderFormat
    }
}

public enum UnsupportedAlignmentError: LocalizedError, Sendable {
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case let .unsupported(reason): reason
        }
    }
}

public protocol TranscriptionEngine: Sendable {
    func status() async -> EngineStatus
    func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws
    /// Readies the engine that will transcribe `language`, which may not be the selected model. Cheap when it is ready.
    func prepare(for language: SupportedLanguage, quantization: QuantizationMode, encoder: EncoderPreference) async
    func keepWarm() async
    func unload() async
    func setModelVariant(_ variant: ModelVariant) async
    func setModelFolder(_ folderURL: URL) async
    func configure(variant: ModelVariant, folderURL: URL) async
    func setBeamSearchEnabled(_ enabled: Bool) async
    func setPreferKirinkiForEnglish(_ enabled: Bool) async
    func beginModelRemoval(_ variant: ModelVariant) async -> Bool
    func endModelRemoval() async
    func loadedEngineInfo() async -> LoadedEngineInfo?
    func align(samples: [Float], text: String, language: SupportedLanguage) async throws -> [TimedWord]
    func transcribe(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult
    func transcribeFile(
        url: URL,
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult
    func transcribeStreaming(
        samples: [Float],
        sourceName: String,
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference,
        onProgress: @escaping @Sendable (TranscriptionProgress) -> Void
    ) async throws -> TranscriptionResult
}

public extension TranscriptionEngine {
    func prepare(for language: SupportedLanguage, quantization: QuantizationMode, encoder: EncoderPreference) async {
        try? await warmUp(quantization: quantization, encoder: encoder)
    }
    func setModelVariant(_ variant: ModelVariant) async {}
    func setModelFolder(_ folderURL: URL) async {}
    func configure(variant: ModelVariant, folderURL: URL) async {
        await setModelVariant(variant)
        await setModelFolder(folderURL)
    }
    func setBeamSearchEnabled(_ enabled: Bool) async {}
    func setPreferKirinkiForEnglish(_ enabled: Bool) async {}
    func beginModelRemoval(_ variant: ModelVariant) async -> Bool { true }
    func endModelRemoval() async {}
    func loadedEngineInfo() async -> LoadedEngineInfo? { nil }
    func align(samples: [Float], text: String, language: SupportedLanguage) async throws -> [TimedWord] {
        throw UnsupportedAlignmentError.unsupported("Forced alignment is not supported by this engine.")
    }

    func transcribeStreaming(
        samples: [Float],
        sourceName: String,
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference,
        onProgress: @escaping @Sendable (TranscriptionProgress) -> Void
    ) async throws -> TranscriptionResult {
        let totalSec = Double(samples.count) / 16_000.0
        let startedAt = Date()
        onProgress(TranscriptionProgress(
            sourceName: sourceName,
            stage: .transcribing,
            startedAt: startedAt,
            completedChunks: 0,
            totalChunks: 1,
            processedAudioSeconds: 0,
            totalAudioSeconds: totalSec,
            decodeFraction: 1.0
        ))
        let result = try await transcribe(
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
            processedAudioSeconds: totalSec,
            totalAudioSeconds: totalSec,
            elapsedInferenceSeconds: result.timing.totalMs / 1000.0,
            decodeFraction: 1.0,
            partialText: result.text
        ))
        return result
    }
}

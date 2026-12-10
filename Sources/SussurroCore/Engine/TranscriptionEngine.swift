import Foundation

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
        case .loading: "Loading Metal Kernels…"
        case let .ready(q, enc): "\(q.shortLabel) · \(enc == .gpu ? "Metal GPU" : "ANE")"
        case .missingModel: "Model Missing"
        case let .failed(msg): "Error: \(msg)"
        }
    }
}

public struct ModelFolderStatus: Equatable, Sendable {
    public let folderURL: URL
    public let hasRequiredWeights: Bool
    public let hasNeuralEngineEncoder: Bool
    public let missingFiles: [String]

    public init(folderURL: URL, hasRequiredWeights: Bool, hasNeuralEngineEncoder: Bool, missingFiles: [String]) {
        self.folderURL = folderURL
        self.hasRequiredWeights = hasRequiredWeights
        self.hasNeuralEngineEncoder = hasNeuralEngineEncoder
        self.missingFiles = missingFiles
    }
}

public protocol TranscriptionEngine: Sendable {
    func status() async -> EngineStatus
    func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws
    func keepWarm() async
    func unload() async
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

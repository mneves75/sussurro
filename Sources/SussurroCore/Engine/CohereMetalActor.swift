import CohereMetal
import Foundation

public enum CohereActorError: LocalizedError {
    case missingModel(String)
    case emptyAudio

    public var errorDescription: String? {
        switch self {
        case let .missingModel(path):
            "Cohere Transcribe 2.0 Nano weights not found at \(path). Run tools/export.py in ~/dev/cohere-metal first."
        case .emptyAudio:
            "No audible speech samples to transcribe."
        }
    }
}

public actor CohereMetalActor: TranscriptionEngine {
    private let folderURL: URL
    private var engine: CohereMetal.Engine?
    private var activeQuantization: QuantizationMode?
    private var activeEncoder: EncoderPreference?
    private var currentStatus: EngineStatus = .unloaded
    private var isInferencing = false

    public init(folderURL: URL = CohereMetal.Model.defaultFolder) {
        self.folderURL = folderURL
    }

    public static func inspectModelFolder(_ folder: URL = CohereMetal.Model.defaultFolder) -> ModelFolderStatus {
        let required = ["weights.bin", "index.json", "vocab.json", "alignment.json"]
        let fm = FileManager.default
        let missing = required.filter { !fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
        let hasANE = fm.fileExists(atPath: folder.appendingPathComponent("encoder.mlmodelc").path)
        return ModelFolderStatus(
            folderURL: folder,
            hasRequiredWeights: missing.isEmpty,
            hasNeuralEngineEncoder: hasANE,
            missingFiles: missing
        )
    }

    public func status() async -> EngineStatus {
        let check = Self.inspectModelFolder(folderURL)
        if !check.hasRequiredWeights {
            return .missingModel(path: folderURL.path)
        }
        return currentStatus
    }

    public func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {
        _ = try ensureEngine(quantization: quantization, encoder: encoder)
    }

    public func keepWarm() async {
        guard !isInferencing, let engine else { return }
        try? engine.keepWarm()
    }

    public func unload() async {
        engine = nil
        activeQuantization = nil
        activeEncoder = nil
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
            throw CohereActorError.emptyAudio
        }
        let loaded = try ensureEngine(quantization: quantization, encoder: encoder)
        isInferencing = true
        defer { isInferencing = false }

        let cohereMode: CohereMetal.Engine.Mode = (mode == .verbatim) ? .verbatim : .clean
        let audioSeconds = Double(samples.count) / 16_000.0
        // Check resolved backend so GPU fallback preserves word timestamps when encoder.mlmodelc is absent.
        let resolvedBackend = activeEncoder ?? encoder
        let effectiveTimestamps = timestamps && language.supportsWordTimestamps && resolvedBackend != .neuralEngine

        if effectiveTimestamps {
            let transcript = try loaded.transcribe(samples, mode: cohereMode, language: language.rawValue, timestamps: true)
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
        } else {
            let (text, rawTiming) = try loaded.transcribe(samples, mode: cohereMode, language: language.rawValue)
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

    private func ensureEngine(quantization: QuantizationMode, encoder: EncoderPreference) throws -> CohereMetal.Engine {
        let check = Self.inspectModelFolder(folderURL)
        guard check.hasRequiredWeights else {
            currentStatus = .missingModel(path: folderURL.path)
            throw CohereActorError.missingModel(folderURL.path)
        }

        let resolvedEncoder: EncoderPreference = (encoder == .neuralEngine && check.hasNeuralEngineEncoder) ? .neuralEngine : .gpu

        if let engine, activeQuantization == quantization, activeEncoder == resolvedEncoder {
            return engine
        }

        currentStatus = .loading
        let int4Roles: Set<CohereMetal.Engine.Role> = (quantization == .int4) ? Set(CohereMetal.Engine.Role.allCases) : []
        let backend: CohereMetal.Engine.EncoderBackend = (resolvedEncoder == .neuralEngine) ? .neuralEngine : .gpu

        do {
            // Release previous instance first so mmap/Metal buffers free before reallocating
            self.engine = nil
            let newEngine = try CohereMetal.Engine(folder: folderURL, int4: int4Roles, encoder: backend)
            self.engine = newEngine
            self.activeQuantization = quantization
            self.activeEncoder = resolvedEncoder
            self.currentStatus = .ready(quantization: quantization, encoder: resolvedEncoder)
            return newEngine
        } catch {
            self.engine = nil
            self.activeQuantization = nil
            self.activeEncoder = nil
            self.currentStatus = .failed(error.localizedDescription)
            throw error
        }
    }
}

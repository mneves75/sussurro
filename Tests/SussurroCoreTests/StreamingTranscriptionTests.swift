import Foundation
import SussurroCore
import Testing

struct StreamingTranscriptionTests {
    private actor SlowMockEngine: TranscriptionEngine {
        var didStartStreaming = false
        var didObserveCancel = false
        var preparedLanguages: [SupportedLanguage] = []

        func prepare(for language: SupportedLanguage, quantization: QuantizationMode, encoder: EncoderPreference) async {
            preparedLanguages.append(language)
        }

        func status() async -> EngineStatus {
            .ready(quantization: .int4, encoder: .gpu)
        }

        func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {}
        func keepWarm() async {}
        func unload() async {}

        func transcribe(
            samples: [Float],
            language: SupportedLanguage,
            mode: TranscriptMode,
            timestamps: Bool,
            quantization: QuantizationMode,
            encoder: EncoderPreference
        ) async throws -> TranscriptionResult {
            try await Task.sleep(for: .seconds(5))
            return TranscriptionResult(
                text: "unreachable",
                words: [],
                timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 0, totalMs: 3, tokenCount: 1)
            )
        }

        func transcribeFile(
            url: URL,
            language: SupportedLanguage,
            mode: TranscriptMode,
            timestamps: Bool,
            quantization: QuantizationMode,
            encoder: EncoderPreference
        ) async throws -> TranscriptionResult {
            try await transcribe(samples: [], language: language, mode: mode, timestamps: timestamps, quantization: quantization, encoder: encoder)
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
            didStartStreaming = true
            onProgress(TranscriptionProgress(
                sourceName: sourceName,
                stage: .transcribing,
                completedChunks: 0,
                totalChunks: 4,
                processedAudioSeconds: 0,
                totalAudioSeconds: 120,
                partialText: "Iniciando…"
            ))
            do {
                try await Task.sleep(for: .seconds(5))
            } catch is CancellationError {
                didObserveCancel = true
                throw CancellationError()
            }
            return TranscriptionResult(
                text: "unreachable",
                words: [],
                timing: TimingMetrics(audioSeconds: 120, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 0, totalMs: 3, tokenCount: 1)
            )
        }
    }

    @Test func audioChunkerSplitsAtLowEnergyPausesAndDetectsSilence() {
        let sampleRate = 16_000
        let totalSamples = sampleRate * 75 // 75 seconds -> should split into 3 chunks (~30s, ~30s, ~15s)
        var samples = (0..<totalSamples).map { Float(sin(Double($0) * 0.05)) * 0.4 }

        // Place quiet pauses near 27s and 56s inside each 5s search window
        for idx in (27 * sampleRate)..<(27 * sampleRate + 2400) {
            samples[idx] = 0.0001
        }
        for idx in (56 * sampleRate)..<(56 * sampleRate + 2400) {
            samples[idx] = 0.0001
        }

        let chunks = AudioChunker.split(samples: samples)
        #expect(chunks.count == 3)
        #expect(chunks.first?.range.lowerBound == 0)
        #expect(chunks.last?.range.upperBound == totalSamples)
        #expect(abs((chunks[0].startSeconds + chunks[0].durationSeconds) - 27.05) < 0.25)

        let silent = [Float](repeating: 0.0002, count: 16_000)
        #expect(AudioChunker.isSilent(silent[...]))
        #expect(!AudioChunker.isSilent(samples[0..<16_000]))
    }

    /// English can run on Kirinki while another model is selected, so launch has to ready that engine too.
    @MainActor @Test func launchReadiesTheEngineForTheChosenLanguage() async {
        var settings = AppSettings()
        settings.language = .en
        let engine = SlowMockEngine()
        await DictationCoordinator(engine: engine, settings: settings).warmUpEngine()
        #expect(await engine.preparedLanguages == [.en])
    }

    @Test @MainActor func coordinatorCancelTranscriptionAbortsInFlightJobCleanly() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-cancel-\(UUID().uuidString)", isDirectory: true)
        let tmpWAV = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-cancel-src-\(UUID().uuidString).wav")
        defer {
            try? FileManager.default.removeItem(at: tmpDir)
            try? FileManager.default.removeItem(at: tmpWAV)
        }
        try AudioCaptureEngine.writeWAV(samples: [Float](repeating: 0.1, count: 16_000), to: tmpWAV)

        let engine = SlowMockEngine()
        let store = HistoryStore(baseDirectory: tmpDir)
        let coordinator = DictationCoordinator(engine: engine, historyStore: store, settings: AppSettings())

        coordinator.transcribeFile(url: tmpWAV)
        let deadline = ContinuousClock.now + .seconds(5)
        while !(await engine.didStartStreaming), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await engine.didStartStreaming)
        #expect(coordinator.phase.isBusy)

        coordinator.cancelTranscription()
        #expect(coordinator.phase == .idle)

        for _ in 0..<120 {
            if await engine.didObserveCancel { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await engine.didObserveCancel)
        #expect(coordinator.history.isEmpty)
    }
}

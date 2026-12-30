#if os(macOS)
import Foundation
import Testing
@testable import SussurroCore

@MainActor
struct MicrophoneSessionTests {
    private actor Recognizer: TranscriptionEngine {
        var calls: [[Float]] = []

        func status() async -> EngineStatus { .ready(quantization: .int4, encoder: .gpu) }
        func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {}
        func keepWarm() async {}
        func unload() async {}

        func transcribe(samples: [Float], language: SupportedLanguage, mode: TranscriptMode,
                        timestamps: Bool, quantization: QuantizationMode,
                        encoder: EncoderPreference) async throws -> TranscriptionResult {
            calls.append(samples)
            #expect(language == .en && mode == .verbatim)
            return TranscriptionResult(
                text: samples.count > 240_000 ? "full recording" : "recent speech",
                words: [],
                timing: TimingMetrics(audioSeconds: Double(samples.count) / 16_000, melMs: 1, encoderMs: 1,
                                      decoderMs: 1, alignMs: 0, totalMs: 3, tokenCount: 2)
            )
        }

        func transcribeFile(url: URL, language: SupportedLanguage, mode: TranscriptMode,
                            timestamps: Bool, quantization: QuantizationMode,
                            encoder: EncoderPreference) async throws -> TranscriptionResult {
            throw CancellationError()
        }
    }

    private func begin(_ coordinator: DictationCoordinator) throws -> @Sendable () -> Void {
        var interrupt: (@Sendable () -> Void)?
        coordinator.beginRecording(handsFree: false, forcePolish: false,
                                   context: .init(frontmostPID: nil, bundleIdentifier: nil, appName: nil, textBeforeCursor: nil),
                                   focus: nil, caretAnchor: nil) { onLoss, _ in
            interrupt = onLoss
        }
        return try #require(interrupt)
    }

    @Test func interruptedSpeechKeepsWholeRecordingAfterOverlappingPreviews() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recognizer = Recognizer()
        let capture = AudioCaptureEngine()
        var settings = AppSettings()
        settings.audioCuesEnabled = false
        settings.liveAFMPreviewEnabled = false
        settings.saveAudioInHistory = false
        settings.language = .en
        settings.transcriptMode = .verbatim
        let coordinator = DictationCoordinator(engine: recognizer, captureEngine: capture,
                                              historyStore: HistoryStore(baseDirectory: directory), settings: settings)

        let old = try begin(coordinator)
        capture.ingestConvertedSamplesForTesting([Float](repeating: 0.2, count: 16_000))
        old()
        coordinator.cancelRecording()
        let silent = try begin(coordinator)
        capture.ingestConvertedSamplesForTesting([Float](repeating: 0, count: 16_000))
        silent()
        coordinator.stopRecording()
        #expect(coordinator.history.isEmpty)

        let interrupt = try begin(coordinator)
        old()
        let audio = (0..<272_000).map { Float($0) / 272_000 }
        capture.ingestConvertedSamplesForTesting(Array(audio.prefix(256_000)))
        let deadline = ContinuousClock.now + .seconds(6)
        while await recognizer.calls.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(coordinator.phase.isRecording)
        capture.ingestConvertedSamplesForTesting(Array(audio.suffix(16_000)))
        while coordinator.livePreviewTranscript?.confirmed != "recent speech", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(coordinator.livePreviewTranscript?.fullText == "recent speech")
        interrupt()
        interrupt()
        while coordinator.phase.isBusy, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let calls = await recognizer.calls
        try #require(calls.count == 3)
        #expect(calls[0] == Array(audio[16_000..<256_000]))
        #expect(calls[1] == Array(audio.suffix(240_000)))
        #expect(calls[2] == audio)
        let history = await HistoryStore(baseDirectory: directory).loadEntries()
        try #require(history.count == 1)
        #expect(history[0].rawText == "full recording")
        guard case .result(let entry, .savedToHistory) = coordinator.phase else {
            Issue.record("Interrupted speech must be saved without a delivery attempt")
            return
        }
        #expect(entry.id == history[0].id)
        #expect(coordinator.lastPasteVerificationVerdict == nil)
        #expect(capture.snapshotSamples().isEmpty)
    }

    @Test func sameMicrophoneResumesOnlyAfterAllChangesAreResolved() {
        let session = MicrophoneSession(settings: AppSettings())
        let route = CaptureInputRoute(uid: "wireless") { session.interrupt() }
        route.beginChange()
        route.beginChange()
        #expect(route.isOriginalInput("wireless"))
        route.didResume()
        #expect(route.isChanging)
        route.didResume()
        route.interruptIfUnresolved()
        #expect(!session.wasInterrupted)
        #expect(!route.isChanging)

        route.beginChange()
        #expect(!route.isOriginalInput("built-in"))
        #expect(!route.isOriginalInput(nil))
        route.interruptIfUnresolved()
        #expect(session.wasInterrupted)

        let next = MicrophoneSession(settings: AppSettings())
        let restarted = CaptureInputRoute(uid: "wireless") { next.interrupt() }
        route.interruptIfUnresolved()
        #expect(!next.wasInterrupted)
        restarted.beginChange()
        #expect(restarted.isOriginalInput("wireless"))
        // A matching UID alone cannot authorize delivery if Stop races the restart or it failed.
        restarted.interruptIfUnresolved()
        #expect(next.wasInterrupted)
    }

    @Test func slidingSpeechDoesNotRepeatOrLoseAnAgreedPrefix() {
        var preview = LivePreviewStabilizer()
        _ = preview.update(with: "Uma vez o Flamengo sempre")
        _ = preview.update(with: "Uma vez o Flamengo sempre Flamengo")
        let shifted = preview.updateSlidingWindow(with: "o Flamengo sempre Flamengo agora")
        #expect(shifted.confirmed == "Uma vez o Flamengo sempre Flamengo")
        #expect(shifted.volatile == "agora")
        let next = preview.updateSlidingWindow(with: "sempre Flamengo agora e amanhã")
        #expect(next.fullText == "Uma vez o Flamengo sempre Flamengo agora e amanhã")
        let gap = preview.updateSlidingWindow(with: "outra frase sem sobreposição")
        #expect(gap.confirmed.isEmpty)
        #expect(gap.volatile == "outra frase sem sobreposição")
    }

    @Test func earlyDrainCanMissALateFinalSoundAfterAPause() {
        // Replay a 30 ms adaptive floor versus the 120 ms default. A delayed hardware block
        // can contain speech even when every pre-release sample in the last 250 ms was quiet.
        let quiet = [Float](repeating: 0, count: 4_000)
        let speech = [Float](repeating: 0.1, count: 4_000)
        let delayed = [Float](repeating: 0, count: 1_440) + speech
        for recent in [quiet, speech] {
            let adaptiveMs = AudioChunker.isSilent(recent[...]) ? 30 : 120
            let adaptive = delayed.prefix(adaptiveMs * 16)
            let fixed = delayed.prefix(120 * 16)
            #expect(AudioChunker.isSilent(adaptive) == (recent == quiet))
            #expect(!AudioChunker.isSilent(fixed))
        }
    }
}
#endif

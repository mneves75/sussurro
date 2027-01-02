import AVFoundation
import Speech
import SussurroCore

/// A progressive SpeechTranscriber emits replacements for the open segment,
/// followed by a final segment. Its audio timeline is local to one capture.
struct KeyboardPreviewSegments {
    private var confirmed = ""
    private var settledUntil = CMTime.zero
    private var latestStart = CMTime.zero

    mutating func receive(_ text: String, range: CMTimeRange, final: Bool) -> LivePreviewTranscript? {
        guard range.isValid, range.start.isNumeric, range.end.isNumeric,
              range.start >= settledUntil, range.start >= latestStart,
              range.end > range.start else { return nil }
        latestStart = range.start
        let segment = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hypothesis = LivePreviewTranscript(confirmed: confirmed, volatile: segment)
        guard final else { return hypothesis }
        confirmed = hypothesis.fullText
        settledUntil = range.end
        return LivePreviewTranscript(confirmed: confirmed, volatile: "")
    }
}

/// The controller owns the recording and the document checks. This optional
/// consumer can only publish display text and can be discarded independently.
@MainActor
final class KeyboardSpeechPreview {
    typealias Recognize = @Sendable (
        SupportedLanguage, AsyncStream<[Float]>, @escaping @MainActor @Sendable (LivePreviewTranscript) -> Void
    ) async -> Void

    private let recognize: Recognize
    private var consumer: Task<Void, Never>?
    private var jobID: String?
    private var generation = 0
    private var audio: AsyncStream<[Float]>.Continuation?
    private var eligible: (@MainActor () -> Bool)?
    private var update: (@MainActor (LivePreviewTranscript?) -> Void)?
    private var releaseWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    init(recognize: @escaping Recognize = KeyboardSpeechPreview.run) {
        self.recognize = recognize
    }

    isolated deinit { stop() }

    func start(
        jobID: String,
        language: SupportedLanguage,
        isEligible: @escaping @MainActor () -> Bool,
        onUpdate: @escaping @MainActor (LivePreviewTranscript?) -> Void
    ) {
        stop()
        guard consumer == nil, isEligible() else { return }
        self.jobID = jobID
        eligible = isEligible
        update = onUpdate
        // At most 12 * 3072 samples (144 KiB, 2.304 seconds), including
        // startup. A stalled analyzer loses the preview, never a recorded slice.
        let (stream, continuation) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingOldest(12))
        audio = continuation
        consumer = Task { [weak self, generation, recognize] in
            defer {
                self?.consumer = nil
                self?.resumeReleaseWaiters()
            }
            guard !Task.isCancelled else { return }
            await recognize(language, stream) { [weak self] transcript in
                guard let self, self.generation == generation else { return }
                guard eligible?() == true else { fail(); return }
                update?(transcript)
            }
            guard let self, self.generation == generation else { return }
            fail()
        }
    }

    func append(_ samples: [Float], jobID: String) {
        guard self.jobID == jobID, let audio, !samples.isEmpty else { return }
        guard samples.count <= 3072, eligible?() == true,
              case .enqueued = audio.yield(samples) else { fail(); return }
    }

    private func fail() {
        let notify = update
        stop()
        notify?(nil)
    }

    func stop() {
        generation &+= 1
        jobID = nil
        eligible = nil
        update = nil
        audio?.finish()
        audio = nil
        consumer?.cancel()
    }

    var isReleasing: Bool { consumer != nil && jobID == nil }

    /// A cancelled analyzer can take time to unload. The final path avoids loading
    /// Core ML while it is still present and recording never waits on a stuck task.
    func waitForRelease(timeout: Duration = .milliseconds(200)) async {
        guard isReleasing, !Task.isCancelled else { return }
        let waiterID = UUID()
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.resumeReleaseWaiter(waiterID)
        }
        defer { timeoutTask.cancel() }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if !isReleasing || Task.isCancelled {
                    continuation.resume()
                    return
                }
                releaseWaiters[waiterID] = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.resumeReleaseWaiter(waiterID)
            }
        }
    }

    private func resumeReleaseWaiter(_ id: UUID) {
        releaseWaiters.removeValue(forKey: id)?.resume()
    }

    private func resumeReleaseWaiters() {
        let waiters = releaseWaiters
        releaseWaiters.removeAll(keepingCapacity: false)
        for continuation in waiters.values {
            continuation.resume()
        }
    }

    @concurrent
    private static func run(
        language: SupportedLanguage, audio: AsyncStream<[Float]>,
        publish: @escaping @MainActor @Sendable (LivePreviewTranscript) -> Void
    ) async {
        let requested = Locale(identifier: AppleSpeechActor.localeIdentifier(for: language))
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested),
              !Task.isCancelled else { return }
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        guard await AssetInventory.status(forModules: [module]) == .installed,
              let format = await module.availableCompatibleAudioFormats.first(where: {
                  $0.sampleRate == 16_000 && $0.channelCount == 1 &&
                      ($0.commonFormat == .pcmFormatInt16 || $0.commonFormat == .pcmFormatFloat32)
              }), !Task.isCancelled else { return }

        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .utility, modelRetention: .whileInUse))
        let inputs = audio.map { @Sendable samples in
            try Task.checkCancellation()
            return try Self.input(samples, format: format)
        }
        let (updates, continuation) = AsyncStream<LivePreviewTranscript>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let reader = Task {
            defer { continuation.finish() }
            var segments = KeyboardPreviewSegments()
            for try await result in module.results {
                try Task.checkCancellation()
                if let transcript = segments.receive(String(result.text.characters), range: result.range, final: result.isFinal) {
                    continuation.yield(transcript)
                }
            }
        }
        do {
            try await analyzer.start(inputSequence: inputs)
            for await transcript in updates {
                try Task.checkCancellation()
                await publish(transcript)
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {
            // Preview errors are local. The controller keeps the complete audio.
        }
        reader.cancel()
        await analyzer.cancelAndFinishNow()
        _ = await reader.result
    }

    nonisolated static func input(_ samples: [Float], format: AVAudioFormat) throws -> AnalyzerInput {
        let count = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else {
            throw AppleSpeechError.converterFailed
        }
        buffer.frameLength = count
        if let output = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { source in
                if let base = source.baseAddress { output.update(from: base, count: samples.count) }
            }
        } else if let output = buffer.int16ChannelData?[0] {
            for index in samples.indices {
                output[index] = Int16(clamping: Int((min(1, max(-1, samples[index])) * 32_768).rounded()))
            }
        } else {
            throw AppleSpeechError.converterFailed
        }
        return AnalyzerInput(buffer: buffer)
    }
}

import Darwin
import Foundation
@testable import SussurroCore
import Synchronization
import Testing

struct KirinkiPartialTextTests {
    /// Pieces that could join across a cut: lone and doubled word marks, combining marks, line ends and joiners.
    private static let vocab = [
        "\u{2581}hello", "\u{2581}wor", "ld", "s", ".", ",", "\u{2581}", "\u{2581}a", "\u{2581}'s", "\u{2581}4",
        "\u{2581}\u{2581}x", "\u{2581} ", " ", "", "mid\u{2581}dle", "\t\u{2581}", "\u{2581}\r", "\r", "\n",
        "\u{2581}\u{301}", "\u{301}", "\u{301}t", "\u{2581}é", "e", "\u{200D}", "\u{2581}👍", "🏽", "\u{600}", "\u{A0}",
    ]

    @Test func partialTextEqualsDetokenizingEverythingSoFar() {
        var random = SeededGenerator(state: 7)
        var chunks = 0
        for _ in 0..<3_000 {
            var partial = KirinkiCoreMLActor.PartialText()
            var all: [Int] = []
            for _ in 0..<Int.random(in: 1...12, using: &random) {
                // Out-of-range ids are skipped, and a chunk of silence has no tokens.
                let chunk = (0..<Int.random(in: 0...9, using: &random)).map { _ in
                    Int.random(in: -1...Self.vocab.count, using: &random)
                }
                all += chunk
                let got = partial.append(chunk, vocab: Self.vocab)
                let want = KirinkiCoreMLActor.detokenize(vocab: Self.vocab, tokenIDs: all)
                #expect(Array(got.unicodeScalars) == Array(want.unicodeScalars), "tokens \(all)")
                chunks += 1
            }
        }
        #expect(chunks > 15_000)
    }

    /// The tokens read again after a chunk must not grow with the length of the recording.
    @Test func partialTextRereadsOnlyTheLastWord() {
        let vocab = ["\u{2581}we", "ek", "\u{2581}next", "."]
        var partial = KirinkiCoreMLActor.PartialText()
        var text = ""
        for _ in 0..<300 {
            text = partial.append([0, 1, 2, 3, 0], vocab: vocab)
            #expect(partial.openTokenIDs == [0])
        }
        #expect(text.split(separator: " ").count == 900)
    }

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}

/// Real weights: cancellation and memory of the decode loop.
@Suite(.serialized, .enabled(if: KirinkiCoreMLModelStore.installed(requiresMarker: false) != nil))
struct KirinkiLongAudioIntegrationTests {
    private static func makeActor() throws -> KirinkiCoreMLActor {
        let installed = try #require(KirinkiCoreMLModelStore.installed(requiresMarker: false))
        return KirinkiCoreMLActor(modelDirectoryURL: installed.directory, requireMarker: false)
    }

    private static func speech(seconds: Int) async throws -> [Float] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let clip = try await AudioFileDecoder.decode16kMonoFloat(
            url: root.appendingPathComponent("ios/SussurroIOSTests/Fixtures/en_us_sample.wav")
        )
        var samples: [Float] = []
        samples.reserveCapacity(seconds * KirinkiCoreMLActor.sampleRate)
        while samples.count < seconds * KirinkiCoreMLActor.sampleRate {
            samples += clip.prefix(seconds * KirinkiCoreMLActor.sampleRate - samples.count)
        }
        return samples
    }

    private static func transcribe(
        _ actor: KirinkiCoreMLActor,
        _ samples: [Float],
        mode: TranscriptMode = .verbatim,
        onProgress: @escaping @Sendable (TranscriptionProgress) -> Void = { _ in }
    ) async throws -> TranscriptionResult {
        try await actor.transcribeStreaming(
            samples: samples, sourceName: "test", language: .en, mode: mode, timestamps: true,
            quantization: .int4, encoder: .neuralEngine, onProgress: onProgress
        )
    }

    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        _ = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return Double(info.phys_footprint) / 1_048_576
    }

    /// Stop waits for a running preview, which is a single chunk.
    @Test func cancelStopsADecodeInsideItsChunkAndTheNextOneIsWhole() async throws {
        let actor = try Self.makeActor()
        let samples = try await Self.speech(seconds: 15)
        let reference = try await Self.transcribe(actor, samples)
        let clock = ContinuousClock()
        var fastest = Duration.seconds(60)
        for _ in 0..<3 {
            let start = clock.now
            _ = try await Self.transcribe(actor, samples)
            fastest = min(fastest, clock.now - start)
        }

        var cancelled = 0
        let attempts = 8
        for _ in 0..<attempts {
            let preview = Task { try await Self.transcribe(actor, samples) }
            try await Task.sleep(for: fastest / 4)
            preview.cancel()
            do {
                _ = try await preview.value
            } catch is CancellationError {
                cancelled += 1
            }
        }
        #expect(cancelled * 2 > attempts, "only \(cancelled) of \(attempts) cancelled decodes stopped early")

        let after = try await Self.transcribe(actor, samples)
        #expect(!after.text.isEmpty)
        #expect(after.text == reference.text)
        #expect(after.words.map(\.start) == reference.words.map(\.start))
        await actor.unload()
    }

    @Test func cancelAfterDecodingSkipsTheCleanup() async throws {
        let actor = try Self.makeActor()
        let samples = try await Self.speech(seconds: 6)
        let task = Task {
            try await Self.transcribe(actor, samples, mode: .clean) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try await !Self.transcribe(actor, samples, mode: .clean).text.isEmpty)
        await actor.unload()
    }

    /// A file import cancels the reload task that warms the engine up.
    @Test func aCancelledWarmUpStillFinishes() async throws {
        let actor = try Self.makeActor()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await actor.warmUp(quantization: .int4, encoder: .neuralEngine)
        }
        try await task.value
        guard case .ready = await actor.status() else {
            Issue.record("status after a cancelled warm-up: \(await actor.status())")
            return
        }
        await actor.unload()
    }

    /// Without a pool per chunk the footprint climbed about 3 MB with each chunk until the call returned.
    @Test func memoryStaysFlatWhileALongRecordingDecodes() async throws {
        let actor = try Self.makeActor()
        let samples = try await Self.speech(seconds: 1_800)
        _ = try await Self.transcribe(actor, Array(samples.prefix(15 * KirinkiCoreMLActor.sampleRate)))
        let marks = Mutex<[Double]>([])
        _ = try await Self.transcribe(actor, samples) { _ in
            let now = Self.footprintMB()
            marks.withLock { $0.append(now) }
        }
        let footprint = marks.withLock { $0 }
        let first = try #require(footprint.first)
        let peak = try #require(footprint.max())
        print("[KIRINKI-MEMORY] \(footprint.count) chunks, footprint \(Int(first)) MB at the first, \(Int(peak)) MB at most")
        #expect(footprint.count > 100)
        #expect(peak - first < 220, "footprint grew \(Int(peak - first)) MB while decoding")
        await actor.unload()
    }
}

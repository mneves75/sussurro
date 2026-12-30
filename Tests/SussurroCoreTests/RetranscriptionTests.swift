import Foundation
import SussurroCore
import Testing

struct RetranscriptionTests {
    @Test func reviewedTranscriptRequiresTheSameLiveRowAndClip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = HistoryStore(baseDirectory: root)
        let other = HistoryStore(baseDirectory: root)
        let timing = TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1)
        let entry = HistoryEntry(
            rawText: "old", finalText: "Old", language: .en, mode: .clean, polishMode: .off,
            quantization: .int4, sourceName: "test", audioFileName: "clip.m4a",
            words: [TimedWord(text: "Old", start: 0, end: 1)], timing: timing
        )
        let result = TranscriptionResult(text: "new", words: [TimedWord(text: "New", start: 0, end: 1)], timing: timing)
        try await app.prepend(entry, maxEntries: 10)
        #expect(try await app.replaceTranscript(expected: entry, result: result, finalText: "New", polishMode: .off) == nil)
        try Data([1]).write(to: app.clipsDirectory.appendingPathComponent("clip.m4a"))
        #expect(try await app.replaceTranscript(expected: entry, result: result, finalText: "  ", polishMode: .off) == nil)
        #expect(await other.loadWords(for: entry.id) == entry.words)
        let saved = try await app.replaceTranscript(expected: entry, result: result, finalText: "New", polishMode: .off)
        let changed = try #require(saved?.first)
        #expect(changed.finalText == "New")
        #expect(await other.loadWords(for: entry.id) == result.words)
        #expect(try await other.replaceTranscript(expected: entry, result: result, finalText: "Stale", polishMode: .off) == nil)
        #expect(await app.loadEntries().first?.finalText == "New")
        _ = try await other.deleteEntries(ids: [entry.id], maxEntries: 10)
        #expect(try await app.replaceTranscript(expected: changed, result: result, finalText: "Lost", polishMode: .off) == nil)
        #expect(await app.loadEntries().isEmpty)
    }
}

import Foundation
import SussurroCore
import Testing

/// A single undecodable entry (schema drift, partial write, manual edit) must never cause the next save to
/// overwrite the whole history file with one entry.
struct HistoryStoreResilienceTests {

    @Test func appAndKeyboardShareHistoryAcrossConcurrentWritesAndStaleSync() async throws {
        let base = makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let app = HistoryStore(baseDirectory: base)
        let keyboard = HistoryStore(baseDirectory: base)
        let a = makeEntry("app")
        let b = makeEntry("keyboard")
        async let first = app.prepend(a, maxEntries: 10)
        async let second = keyboard.prepend(b, maxEntries: 10)
        _ = try await (first, second)
        let stale = SyncSnapshot(entries: [a], updatedAt: Date())
        let saved = try await app.reconcileHistory(with: stale, maxEntries: 10)
        #expect(Set(saved.map(\.id)) == [a.id, b.id])
        // The keyboard can be killed after saving text but before dropping the audio log.
        let clip = app.newClipDestination(id: b.id, ext: "m4a")
        let temp = base.appendingPathComponent("recovered.m4a")
        try Data([1, 2, 3]).write(to: temp)
        #expect(await app.commitClip(from: temp, entryID: b.id, fileName: clip.fileName))
        let reloaded = await keyboard.loadEntries()
        #expect(reloaded.first { $0.id == b.id }?.audioFileName == clip.fileName)
        #expect(try Data(contentsOf: clip.url) == Data([1, 2, 3]))
        _ = try await app.deleteEntries(ids: [a.id], maxEntries: 10)
        try Data([4]).write(to: temp)
        let removed = keyboard.newClipDestination(id: a.id, ext: "m4a")
        #expect(await !keyboard.commitClip(from: temp, entryID: a.id, fileName: removed.fileName))
        #expect(!FileManager.default.fileExists(atPath: removed.url.path))
        #expect(await keyboard.loadEntries().map(\.id) == [b.id])
    }

    @Test func failedSaveKeepsPreviousMedia() async throws {
        let base = makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = HistoryStore(baseDirectory: base)
        let old = makeEntry("old")
        let words = store.wordsDirectory.appendingPathComponent("\(old.id.uuidString).json")
        try Data([1]).write(to: words)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("history.json"), withIntermediateDirectories: false)
        do {
            try await store.saveEntries([makeEntry("new"), old], maxEntries: 1)
            Issue.record("Expected history write failure")
        } catch {
            #expect(FileManager.default.fileExists(atPath: words.path))
        }
    }

    private func makeEntry(_ text: String) -> HistoryEntry {
        HistoryEntry(
            rawText: text,
            finalText: text,
            language: .pt,
            mode: .clean,
            polishMode: .off,
            quantization: .int4,
            sourceName: "test",
            words: [],
            timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1)
        )
    }

    private func makeBase() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-history-resilience-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func oneUndecodableEntryIsSkippedNotTheWholeHistory() async throws {
        let base = makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = HistoryStore(baseDirectory: base)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let good = try encoder.encode([makeEntry("primeira"), makeEntry("segunda")])
        var array = try #require(try JSONSerialization.jsonObject(with: good) as? [Any])
        array.insert(["id": "not-a-uuid", "futureField": 42], at: 1)
        try JSONSerialization.data(withJSONObject: array).write(to: base.appendingPathComponent("history.json"))

        let loaded = await store.loadEntries()
        #expect(loaded.map(\.finalText) == ["primeira", "segunda"])

        // The next save drops the bad row from history.json, so its original bytes must survive in a backup.
        try await store.saveEntries(loaded, maxEntries: 50)
        let files = try FileManager.default.contentsOfDirectory(atPath: base.path)
        let backup = try #require(files.first { $0.hasPrefix("history.corrupt-") })
        let backupText = try String(contentsOf: base.appendingPathComponent(backup), encoding: .utf8)
        #expect(backupText.contains("futureField"))
    }

    @Test func recoveryCopiesDoNotPileUpAndAreRemovedOnClear() async throws {
        let base = makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = HistoryStore(baseDirectory: base)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var array = try #require(try JSONSerialization.jsonObject(with: encoder.encode([makeEntry("ok")])) as? [Any])
        array.append(["id": "bad"])
        try JSONSerialization.data(withJSONObject: array).write(to: base.appendingPathComponent("history.json"))

        for _ in 0..<3 { _ = await store.loadEntries() }
        let copies = { try FileManager.default.contentsOfDirectory(atPath: base.path).filter { $0.hasPrefix("history.corrupt-") } }
        #expect(try copies().count == 1)

        await store.removeRecoveryCopies()
        #expect(try copies().isEmpty)
    }

    @Test func unparseableHistoryFileIsQuarantinedBeforeAnySave() async throws {
        let base = makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = HistoryStore(baseDirectory: base)
        let original = Data("{ truncated garbage".utf8)
        try original.write(to: base.appendingPathComponent("history.json"))

        let loaded = await store.loadEntries()
        #expect(loaded.isEmpty)
        try await store.saveEntries([makeEntry("nova")], maxEntries: 50)

        let files = try FileManager.default.contentsOfDirectory(atPath: base.path)
        let quarantined = try #require(files.first { $0.hasPrefix("history.corrupt-") && $0.hasSuffix(".json") })
        #expect(try Data(contentsOf: base.appendingPathComponent(quarantined)) == original)
        let attrs = try FileManager.default.attributesOfItem(atPath: base.appendingPathComponent(quarantined).path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }
}

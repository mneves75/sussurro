import CryptoKit
import Darwin
import Foundation

/// Serialized actor managing local transcript history, audio clips, and per-entry word timestamp sidecars.
public actor HistoryStore {
    public nonisolated let baseDirectory: URL
    public nonisolated let clipsDirectory: URL
    public nonisolated let wordsDirectory: URL
    private let historyFileURL: URL
    private let canonicalClipsPath: String
    private let canonicalWordsPath: String
    private var knownEntryIDs: Set<UUID> = []
    private let historyDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
    private let plainEncoder = JSONEncoder()
    private let plainDecoder = JSONDecoder()

    private static let fastImportExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aiff", "aif", "aac", "flac", "caf"
    ]

    public init(baseDirectory: URL? = nil) {
        let root: URL
        if let baseDirectory {
            root = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            root = appSupport.appendingPathComponent("Sussurro", isDirectory: true)
        }
        self.baseDirectory = root
        self.clipsDirectory = root.appendingPathComponent("clips", isDirectory: true)
        self.wordsDirectory = root.appendingPathComponent("words", isDirectory: true)
        self.historyFileURL = root.appendingPathComponent("history.json")
        let fm = FileManager.default
        let dirAttrs: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try? fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: dirAttrs)
        try? fm.createDirectory(at: clipsDirectory, withIntermediateDirectories: true, attributes: dirAttrs)
        try? fm.createDirectory(at: wordsDirectory, withIntermediateDirectories: true, attributes: dirAttrs)
        try? fm.setAttributes(dirAttrs, ofItemAtPath: root.path)
        try? fm.setAttributes(dirAttrs, ofItemAtPath: clipsDirectory.path)
        try? fm.setAttributes(dirAttrs, ofItemAtPath: wordsDirectory.path)
        let resolvedClips = clipsDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        self.canonicalClipsPath = resolvedClips.hasSuffix("/") ? resolvedClips : resolvedClips + "/"
        let resolvedWords = wordsDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        self.canonicalWordsPath = resolvedWords.hasSuffix("/") ? resolvedWords : resolvedWords + "/"
    }

    // App and keyboard have independent actors. Lock a stable sibling, since an atomic
    // history.json replacement changes the inode while another process is waiting.
    private func withHistoryLock<T>(_ operation: () throws -> T) throws -> T {
        let fd = open(baseDirectory.appendingPathComponent(".history.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return try operation()
    }

    public func loadEntries() -> [HistoryEntry] {
        (try? withHistoryLock { try readEntries() }) ?? []
    }

    private func readEntries() throws -> [HistoryEntry] {
        guard FileManager.default.fileExists(atPath: historyFileURL.path) else { return [] }
        let data = try Data(contentsOf: historyFileURL)
        guard let slots = try? historyDecoder.decode([LossyHistorySlot].self, from: data) else {
            // Unreadable or not a JSON array: move it aside so the next save cannot overwrite the user's history.
            quarantineHistoryFile()
            knownEntryIDs = []
            return []
        }
        let entries = slots.compactMap(\.entry)
        if entries.count != slots.count, !backUpHistoryBytes(data) {
            // Rows we cannot decode (newer schema, partial write) vanish on the next save. If their bytes cannot be
            // copied aside, move the whole file aside instead so nothing can overwrite the only original.
            quarantineHistoryFile()
        }
        knownEntryIDs = Set(entries.map(\.id))

        // Transparently migrate legacy inline `words` into per-entry sidecars so future saves stay < 1 ms.
        if entries.contains(where: { !$0.words.isEmpty }) {
            for entry in entries where !entry.words.isEmpty {
                do { try saveWords(entry.words, for: entry.id) } catch { return entries }
            }
            let compacted = entries.map { $0.strippingInlineWords() }
            try? writeCompactHistoryFile(compacted)
            return compacted
        }
        return entries
    }

    public func saveEntries(_ entries: [HistoryEntry], maxEntries: Int) throws {
        _ = try withHistoryLock { try commitEntries(entries, maxEntries: maxEntries) }
    }

    @discardableResult
    public func prepend(_ entry: HistoryEntry, maxEntries: Int) throws -> [HistoryEntry] {
        try withHistoryLock {
            try commitEntries([entry] + readEntries().filter { $0.id != entry.id }, maxEntries: maxEntries)
        }
    }

    /// Compare the reviewed row under the same process lock as deletion and keyboard writes.
    /// History stores dates at whole-second precision and word timing in a separate file.
    public func replaceTranscript(
        expected: HistoryEntry, result: TranscriptionResult, finalText: String, polishMode: PolishMode
    ) throws -> [HistoryEntry]? {
        try withHistoryLock {
            var entries = try readEntries()
            guard let index = entries.firstIndex(where: { $0.id == expected.id }),
                  !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  clipURL(for: expected.audioFileName) != nil else { return nil }
            let current = entries[index]
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .sortedKeys
            guard try encoder.encode(current) == encoder.encode(expected.strippingInlineWords()) else { return nil }
            entries[index] = HistoryEntry(
                id: current.id, createdAt: current.createdAt, rawText: result.text, finalText: finalText,
                language: current.language, mode: current.mode, polishMode: polishMode, quantization: .int4,
                sourceName: current.sourceName, audioFileName: current.audioFileName,
                words: result.words, timing: result.timing
            )
            // Commit text and timing together first. A crash before compaction is recoverable
            // through the same inline-word migration as a legacy history.
            try writeCompactHistoryFile(entries)
            if result.words.isEmpty {
                removeWordsIfPresent(for: current.id)
            } else if (try? saveWords(result.words, for: current.id)) != nil {
                try? writeCompactHistoryFile(entries.map { $0.strippingInlineWords() })
            }
            return entries
        }
    }

    public func reconcileHistory(with snapshot: SyncSnapshot, maxEntries: Int) throws -> [HistoryEntry] {
        try withHistoryLock {
            let current = SyncSnapshot(entries: try readEntries(), updatedAt: Date())
            let merged = CloudSyncMerger.reconcile(current: current, syncResult: snapshot, maxEntries: maxEntries)
            return try commitEntries(merged.entries, maxEntries: maxEntries)
        }
    }

    public func deleteEntries(ids: Set<UUID>, maxEntries: Int) throws -> [HistoryEntry] {
        try withHistoryLock {
            let entries = try readEntries()
            let kept = try commitEntries(entries.filter { !ids.contains($0.id) }, maxEntries: maxEntries)
            for item in entries where ids.contains(item.id) {
                removeAudioIfPresent(for: item)
                removeWordsIfPresent(for: item.id)
            }
            return kept
        }
    }

    @discardableResult
    private func commitEntries(_ entries: [HistoryEntry], maxEntries: Int) throws -> [HistoryEntry] {
        let limit = max(1, maxEntries)
        let kept = Array(entries.prefix(limit))
        for item in kept where !item.words.isEmpty {
            try saveWords(item.words, for: item.id)
        }
        try writeCompactHistoryFile(kept.map { $0.strippingInlineWords() })
        knownEntryIDs = Set(kept.map(\.id))
        for item in entries.dropFirst(limit) where !knownEntryIDs.contains(item.id) {
            removeAudioIfPresent(for: item)
            removeWordsIfPresent(for: item.id)
        }
        return kept
    }

    public func deleteEntryAndSave(_ entry: HistoryEntry, remaining: [HistoryEntry], maxEntries: Int) throws {
        try saveEntries(remaining, maxEntries: maxEntries)
        knownEntryIDs.remove(entry.id)
        removeAudioIfPresent(for: entry)
        removeWordsIfPresent(for: entry.id)
    }

    public func saveWords(_ words: [TimedWord], for entryID: UUID) throws {
        guard let url = containedWordsURL(for: entryID) else { return }
        if words.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let data = try plainEncoder.encode(words)
        try writeProtectedData(data, to: url)
    }

    public func loadWords(for entryID: UUID) -> [TimedWord] {
        guard let url = containedWordsURL(for: entryID),
              let data = try? Data(contentsOf: url) else {
            return []
        }
        return (try? plainDecoder.decode([TimedWord].self, from: data)) ?? []
    }

    public func clipURL(for fileName: String?) -> URL? {
        guard let url = containedClipURL(for: fileName) else { return nil }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public nonisolated func newClipDestination(id: UUID, ext: String = "wav") -> (fileName: String, url: URL) {
        let cleanExt = ext.filter { $0.isLetter || $0.isNumber }.lowercased()
        let safeExt = cleanExt.isEmpty ? "wav" : cleanExt
        let name = "\(id.uuidString).\(safeExt)"
        return (name, clipsDirectory.appendingPathComponent(name))
    }

    public func removeAudioIfPresent(for entry: HistoryEntry) {
        guard let url = containedClipURL(for: entry.audioFileName) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    public func removeWordsIfPresent(for entryID: UUID) {
        guard let url = containedWordsURL(for: entryID) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    public func clearAllAudio() throws {
        knownEntryIDs.removeAll()
        if let attrs = try? FileManager.default.attributesOfItem(atPath: clipsDirectory.path),
           (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
            throw NSError(domain: "dev.mneves.Sussurro.HistoryStore", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Refusing to enumerate symlinked clips directory."
            ])
        }
        let files = try FileManager.default.contentsOfDirectory(at: clipsDirectory, includingPropertiesForKeys: nil)
        for url in files {
            if url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(canonicalClipsPath) {
                try FileManager.default.removeItem(at: url)
            }
        }

        if let wordAttrs = try? FileManager.default.attributesOfItem(atPath: wordsDirectory.path),
           (wordAttrs[.type] as? FileAttributeType) != .typeSymbolicLink,
           let wordFiles = try? FileManager.default.contentsOfDirectory(at: wordsDirectory, includingPropertiesForKeys: nil) {
            for url in wordFiles where url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(canonicalWordsPath) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Atomically publishes an encoded clip only if its owning `HistoryEntry` is still present in history.
    @discardableResult
    public func commitClip(from tempURL: URL, entryID: UUID, fileName: String) -> Bool {
        defer { try? FileManager.default.removeItem(at: tempURL) }
        guard let destURL = containedClipURL(for: fileName) else { return false }
        do {
            return try withHistoryLock {
                // Another process may have removed the row since encoding began.
                var entries = try readEntries()
                guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return false }
                if let expected = entries[index].audioFileName {
                    guard expected == fileName else { return false }
                } else {
                    // The keyboard saved text before it was interrupted. Reserve the same name on every retry.
                    guard fileName == newClipDestination(id: entryID, ext: "m4a").fileName else { return false }
                    entries[index].audioFileName = fileName
                    try commitEntries(entries, maxEntries: entries.count)
                }
                applyFilePermissionsAndProtection(to: tempURL)
                return rename(tempURL.path, destURL.path) == 0
            }
        } catch {
            return false
        }
    }

    /// Fast-copies compatible local audio files directly into the clips vault to skip minute-long PCM re-encoding.
    @discardableResult
    public func importExistingAudioClip(
        from sourceURL: URL,
        entryID: UUID,
        maxCopyBytes: Int64 = 64 * 1024 * 1024
    ) -> String? {
        guard knownEntryIDs.contains(entryID), sourceURL.isFileURL else {
            return nil
        }
        let resolvedSource = sourceURL.resolvingSymlinksInPath().standardizedFileURL
        guard let values = try? resolvedSource.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true else {
            return nil
        }
        let size = Int64(values.fileSize ?? 0)
        guard size > 0, size <= maxCopyBytes else {
            return nil
        }
        let ext = resolvedSource.pathExtension.lowercased()
        guard Self.fastImportExtensions.contains(ext) else {
            return nil
        }

        let dest = newClipDestination(id: entryID, ext: ext)
        guard let safeDest = containedClipURL(for: dest.fileName) else {
            return nil
        }
        if resolvedSource.path == safeDest.path {
            return dest.fileName
        }

        try? FileManager.default.removeItem(at: safeDest)
        do {
            try FileManager.default.copyItem(at: resolvedSource, to: safeDest)
            applyFilePermissionsAndProtection(to: safeDest)
            return dest.fileName
        } catch {
            return nil
        }
    }

    public func totalClipsBytes() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: clipsDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return 0
        }
        return files.reduce(into: Int64(0)) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            sum += Int64(size)
        }
    }

    /// Content-addressed, so reloading the same damaged file never piles up copies. Returns whether the bytes are safe.
    private func backUpHistoryBytes(_ data: Data) -> Bool {
        let digest = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        let dest = baseDirectory.appendingPathComponent("history.corrupt-\(digest).json")
        if FileManager.default.fileExists(atPath: dest.path) { return true }
        guard (try? writeProtectedData(data, to: dest, overwrite: false)) != nil else { return false }
        return true
    }

    /// Explicit "Clear History" must not leave transcripts behind in recovery copies.
    public func removeRecoveryCopies() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: baseDirectory.path)) ?? []
        for name in names where name.hasPrefix("history.corrupt-") && name.hasSuffix(".json") {
            try? FileManager.default.removeItem(at: baseDirectory.appendingPathComponent(name))
        }
    }

    private func quarantineHistoryFile() {
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let dest = baseDirectory.appendingPathComponent("history.corrupt-\(stamp).json")
        guard (try? FileManager.default.moveItem(at: historyFileURL, to: dest)) != nil else { return }
        applyFilePermissionsAndProtection(to: dest)
    }

    private func writeCompactHistoryFile(_ entries: [HistoryEntry]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(entries)
        try writeProtectedData(data, to: historyFileURL)
    }

    private func writeProtectedData(_ data: Data, to url: URL, overwrite: Bool = true) throws {
        var options: Data.WritingOptions = overwrite ? [.atomic] : [.withoutOverwriting]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try data.write(to: url, options: options)
        applyFilePermissionsAndProtection(to: url)
    }

    private func applyFilePermissionsAndProtection(to url: URL) {
        _ = chmod(url.path, 0o600)
        #if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        #endif
    }

    private func containedClipURL(for fileName: String?) -> URL? {
        containedURL(fileName: fileName, in: clipsDirectory, canonicalPrefix: canonicalClipsPath)
    }

    private func containedWordsURL(for entryID: UUID) -> URL? {
        containedURL(fileName: "\(entryID.uuidString).json", in: wordsDirectory, canonicalPrefix: canonicalWordsPath)
    }

    private func containedURL(fileName: String?, in directory: URL, canonicalPrefix: String) -> URL? {
        guard let fileName, !fileName.isEmpty,
              !fileName.contains("/"), !fileName.contains("\\"),
              fileName != ".", fileName != ".." else {
            return nil
        }
        let candidate = directory.appendingPathComponent(fileName)
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: candidate.path),
           (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
            return nil
        }
        let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.path.hasPrefix(canonicalPrefix) else {
            return nil
        }
        return resolved
    }
}

/// Decodes one history element without failing the whole array, so a single bad entry is skipped instead of
/// discarding (and later overwriting) every other entry.
private struct LossyHistorySlot: Decodable {
    let entry: HistoryEntry?

    init(from decoder: Decoder) throws {
        entry = try? HistoryEntry(from: decoder)
    }
}

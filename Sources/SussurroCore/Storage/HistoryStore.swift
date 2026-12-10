import Darwin
import Foundation

/// Serialized actor managing local transcript history and clip files with strict path containment and private permissions.
public actor HistoryStore {
    public nonisolated let baseDirectory: URL
    public nonisolated let clipsDirectory: URL
    private let historyFileURL: URL
    private let canonicalClipsPath: String
    private var knownEntryIDs: Set<UUID> = []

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
        self.historyFileURL = root.appendingPathComponent("history.json")
        let fm = FileManager.default
        let dirAttrs: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try? fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: dirAttrs)
        try? fm.createDirectory(at: clipsDirectory, withIntermediateDirectories: true, attributes: dirAttrs)
        try? fm.setAttributes(dirAttrs, ofItemAtPath: root.path)
        try? fm.setAttributes(dirAttrs, ofItemAtPath: clipsDirectory.path)
        let resolvedClips = clipsDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        self.canonicalClipsPath = resolvedClips.hasSuffix("/") ? resolvedClips : resolvedClips + "/"
    }

    public func loadEntries() -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: historyFileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entries = (try? decoder.decode([HistoryEntry].self, from: data)) ?? []
        knownEntryIDs = Set(entries.map(\.id))
        return entries
    }

    public func saveEntries(_ entries: [HistoryEntry], maxEntries: Int) throws {
        let limit = max(1, maxEntries)
        let kept = Array(entries.prefix(limit))
        knownEntryIDs = Set(kept.map(\.id))
        let dropped = entries.dropFirst(limit)
        for item in dropped {
            removeAudioIfPresent(for: item)
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(kept)
        try data.write(to: historyFileURL, options: .atomic)
        _ = chmod(historyFileURL.path, 0o600)
    }

    public func deleteEntryAndSave(_ entry: HistoryEntry, remaining: [HistoryEntry], maxEntries: Int) throws {
        try saveEntries(remaining, maxEntries: maxEntries)
        knownEntryIDs.remove(entry.id)
        removeAudioIfPresent(for: entry)
    }

    public func clipURL(for fileName: String?) -> URL? {
        guard let url = containedClipURL(for: fileName) else { return nil }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public nonisolated func newClipDestination(id: UUID, ext: String = "wav") -> (fileName: String, url: URL) {
        let cleanExt = ext.filter(\.isLetter)
        let safeExt = cleanExt.isEmpty ? "wav" : cleanExt
        let name = "\(id.uuidString).\(safeExt)"
        return (name, clipsDirectory.appendingPathComponent(name))
    }

    public func removeAudioIfPresent(for entry: HistoryEntry) {
        guard let url = containedClipURL(for: entry.audioFileName) else { return }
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
    }

    /// Atomically publishes an encoded clip only if its owning `HistoryEntry` is still present in history.
    @discardableResult
    public func commitClip(from tempURL: URL, entryID: UUID, fileName: String) -> Bool {
        defer { try? FileManager.default.removeItem(at: tempURL) }
        guard knownEntryIDs.contains(entryID),
              let destURL = containedClipURL(for: fileName) else {
            return false
        }
        try? FileManager.default.removeItem(at: destURL)
        do {
            try FileManager.default.moveItem(at: tempURL, to: destURL)
            _ = chmod(destURL.path, 0o600)
            return true
        } catch {
            return false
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

    private func containedClipURL(for fileName: String?) -> URL? {
        guard let fileName, !fileName.isEmpty,
              !fileName.contains("/"), !fileName.contains("\\"),
              fileName != ".", fileName != ".." else {
            return nil
        }
        let candidate = clipsDirectory.appendingPathComponent(fileName)
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: candidate.path),
           (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
            return nil
        }
        let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.path.hasPrefix(canonicalClipsPath) else {
            return nil
        }
        return resolved
    }
}

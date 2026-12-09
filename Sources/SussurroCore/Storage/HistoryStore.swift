import Foundation

public final class HistoryStore: Sendable {
    public let baseDirectory: URL
    public let clipsDirectory: URL
    private let historyFileURL: URL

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
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: clipsDirectory, withIntermediateDirectories: true)
    }

    public func loadEntries() -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: historyFileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([HistoryEntry].self, from: data)) ?? []
    }

    @concurrent
    public func saveEntriesAsync(_ entries: [HistoryEntry], maxEntries: Int) async {
        saveEntries(entries, maxEntries: maxEntries)
    }

    public func saveEntries(_ entries: [HistoryEntry], maxEntries: Int) {
        let limit = max(1, maxEntries)
        let kept = Array(entries.prefix(limit))
        let dropped = entries.dropFirst(limit)
        for item in dropped {
            removeAudioIfPresent(for: item)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(kept) {
            try? data.write(to: historyFileURL, options: .atomic)
        }
    }

    public func clipURL(for fileName: String?) -> URL? {
        guard let safeName = sanitizedClipName(fileName) else { return nil }
        let url = clipsDirectory.appendingPathComponent(safeName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func newClipDestination(id: UUID, ext: String = "wav") -> (fileName: String, url: URL) {
        let cleanExt = ext.filter(\.isLetter)
        let safeExt = cleanExt.isEmpty ? "wav" : cleanExt
        let name = "\(id.uuidString).\(safeExt)"
        return (name, clipsDirectory.appendingPathComponent(name))
    }

    public func removeAudioIfPresent(for entry: HistoryEntry) {
        guard let safeName = sanitizedClipName(entry.audioFileName) else { return }
        let url = clipsDirectory.appendingPathComponent(safeName)
        try? FileManager.default.removeItem(at: url)
    }

    public func clearAllAudio() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: clipsDirectory, includingPropertiesForKeys: nil) else { return }
        for url in files {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func sanitizedClipName(_ fileName: String?) -> String? {
        guard let fileName, !fileName.isEmpty else { return nil }
        let base = URL(fileURLWithPath: fileName).lastPathComponent
        guard !base.isEmpty, base != ".", base != ".." else { return nil }
        return base
    }
}

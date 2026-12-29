import Darwin
import Foundation

/// Bounded persistent personal learned-words store inspired by Hex's `LearnedWordsStore` (MIT).
/// Keeps up to `maxWords` / `maxBytes` inside App Group `UserDefaults` so custom terms,
/// technical names, and words accepted by the user are never autocorrected away.
@MainActor
public final class LearnedWordsStore {
    public static let defaultsKey = "sussurro.keyboard.learnedWords"
    public static let pendingKey = "sussurro.keyboard.learnedWords.pending"
    public static let maxWordBytes = 128
    public static let maxWords = 10_000
    public static let maxBytes = 256 * 1024
    public static let sessionsToLearn = 3
    public static let shortWordKeepsToLearn = 2
    public static let maxPending = 300
    public static let pendingDays = 60
    public static let rejectionsKey = "sussurro.keyboard.rejections"

    public struct PendingWord: Codable, Equatable, Sendable {
        public var sessions: Int
        public var keeps: Int
        public var lastSeenDay: Int
        public var lastSessionID: Int

        public init(sessions: Int = 0, keeps: Int = 0, lastSeenDay: Int = 0, lastSessionID: Int = -1) {
            self.sessions = sessions
            self.keeps = keeps
            self.lastSeenDay = lastSeenDay
            self.lastSessionID = lastSessionID
        }
    }

    private struct RejectionEntry: Codable, Equatable {
        var typed: String
        var correction: String
        var soft: Int
        var hard: Int
        var lastSoftAt: TimeInterval
        var lastHardAt: TimeInterval
    }

    private struct RejectionEnvelope: Codable {
        var gen: String
        var entries: [String: RejectionEntry]
    }

    /// Durable per-namespace epoch token in a no-backup file inside the shared App Group container
    /// (`group.dev.mneves.sussurro` is declared in host and keyboard entitlements). Cross-process commits
    /// are serialized by `flock`. Lock failures or epoch-write failures fail closed and never restamp a
    /// stale write with a newly rotated token.
    private final class EpochStore {
        let directory: URL?
        let fileName: String

        init(directory: URL?, namespace: String) {
            self.directory = directory
            self.fileName = "rejections-epoch-\(String(Self.fnvHex(namespace), radix: 16)).json"
        }

        static func fnvHex(_ s: String) -> UInt64 {
            var h: UInt64 = 0xcbf29ce484222325
            for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
            return h
        }

        @discardableResult
        func ensureDir() -> Bool {
            guard let directory else { return false }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDir) && isDir.boolValue
            } catch {
                return false
            }
        }

        func fileURL() -> URL? { directory?.appendingPathComponent(fileName) }

        func readToken() -> String? {
            guard let url = fileURL(), let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = obj["token"] as? String, !token.isEmpty else { return nil }
            return token
        }

        @discardableResult
        func writeToken(_ token: String) -> Bool {
            guard ensureDir(), let url = fileURL() else { return false }
            guard let data = try? JSONSerialization.data(withJSONObject: ["token": token]),
                  (try? data.write(to: url, options: .atomic)) != nil else { return false }
            var mutableURL = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            do {
                try mutableURL.setResourceValues(values)
            } catch {
                try? FileManager.default.removeItem(at: url)
                return false
            }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            guard let readBack = try? url.resourceValues(forKeys: [.isExcludedFromBackupKey]),
                  readBack.isExcludedFromBackup == true else { return false }
            return readToken() == token
        }

        /// Runs `body` exclusively or returns `nil` without executing `body` when the lock cannot be acquired.
        func withLock<T>(_ body: () -> T) -> T? {
            guard ensureDir(), let directory else { return nil }
            let lockPath = directory.appendingPathComponent("rejections-epoch.lock").path
            let fd = Darwin.open(lockPath, O_CREAT | O_RDWR, 0o600)
            guard fd >= 0 else { return nil }
            guard flock(fd, LOCK_EX) == 0 else {
                Darwin.close(fd)
                return nil
            }
            defer {
                flock(fd, LOCK_UN)
                Darwin.close(fd)
            }
            return body()
        }
    }

    private static let maxRejections = 2_000
    private static let maxRejectionBytes = 128 * 1024
    private static let hardDecayDays = 180.0
    private static let defaultNamespace = CohereCoreMLModelStore.appGroupIdentifier

    private let defaults: UserDefaults?
    private let epochs: EpochStore
    private var words: [String] = []
    private var lowerSet: Set<String> = []
    private var pending: [String: PendingWord] = [:]
    private var rejections: [String: RejectionEntry] = [:]
    private var rejectionsGen = ""
    private var rejectionsMutation = 0
    private var cachedRejectionsKey: (mutation: Int, minute: Int, gen: String)?
    private var cachedRejectionsValue: Set<RejectedCorrectionPair> = []
    private var hasPersistedPendingBytes = false

    public convenience init(suiteName: String? = CohereCoreMLModelStore.appGroupIdentifier) {
        self.init(suiteName: suiteName, namespace: nil, generationDirectory: nil)
    }

    public convenience init(suiteName: String?, namespace: String? = nil, generationDirectory: URL? = nil) {
        let ns = namespace ?? suiteName ?? Self.defaultNamespace
        self.init(defaults: suiteName.map { UserDefaults(suiteName: $0) } ?? .standard,
                  namespace: ns, generationDirectory: generationDirectory)
    }

    public convenience init(defaults: UserDefaults?) {
        self.init(defaults: defaults, namespace: Self.defaultNamespace, generationDirectory: nil)
    }

    public init(defaults: UserDefaults?, namespace: String = CohereCoreMLModelStore.appGroupIdentifier,
                generationDirectory: URL? = nil) {
        self.defaults = defaults
        self.epochs = EpochStore(directory: generationDirectory ?? Self.defaultEpochDirectory(), namespace: namespace)
        reload()
    }

    private static func defaultEpochDirectory() -> URL? {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: CohereCoreMLModelStore.appGroupIdentifier) {
            return group.appendingPathComponent("Library/Application Support/KeyboardRejections", isDirectory: true)
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent("SussurroKeyboardEpochFallback", isDirectory: true)
    }

    private static func isUsableToken(_ token: String) -> Bool {
        !token.isEmpty && !token.hasPrefix("unpersisted-")
    }

    private func writeFreshTokenLocked() -> String {
        let candidate = UUID().uuidString
        return epochs.writeToken(candidate) ? candidate : "unpersisted-\(UUID().uuidString)"
    }

    private func failClosedRejectionsInMemory() {
        rejections = [:]
        rejectionsMutation &+= 1
        cachedRejectionsKey = nil
        cachedRejectionsValue = []
    }

    public func reload(prunePersisted: Bool = false) {
        if epochs.withLock({ reloadLocked(prunePersisted: prunePersisted) }) == nil {
            failClosedRejectionsInMemory()
        }
    }

    private func reloadLocked(prunePersisted: Bool) {
        rejectionsMutation &+= 1
        cachedRejectionsKey = nil
        cachedRejectionsValue = []
        guard let defaults else {
            words = []
            lowerSet = []
            pending = [:]
            rejections = [:]
            rejectionsGen = epochs.readToken() ?? writeFreshTokenLocked()
            hasPersistedPendingBytes = false
            return
        }
        if let stored = defaults.stringArray(forKey: Self.defaultsKey) {
            words = stored.suffix(Self.maxWords).filter { $0.utf8.count <= Self.maxWordBytes }
            lowerSet = Set(words.map { $0.lowercased() })
        } else {
            words = []
            lowerSet = []
        }
        if let data = defaults.data(forKey: Self.pendingKey),
           let decoded = try? JSONDecoder().decode([String: PendingWord].self, from: data) {
            pending = decoded.filter { $0.key.utf8.count <= Self.maxWordBytes }
            prunePendingIfNeeded()
            if prunePersisted, pending != decoded {
                if pending.isEmpty {
                    defaults.removeObject(forKey: Self.pendingKey)
                } else if let encoded = try? JSONEncoder().encode(pending) {
                    defaults.set(encoded, forKey: Self.pendingKey)
                }
            }
        } else {
            pending = [:]
        }
        hasPersistedPendingBytes = defaults.object(forKey: Self.pendingKey) != nil

        // Missing epoch file: mint a durable token now (fresh install persists it; a backup-restored
        // UserDefaults without its excluded epoch file gets a new non-matching token and stays inactive).
        let token = epochs.readToken() ?? writeFreshTokenLocked()
        rejectionsGen = token
        let envelope = defaults.data(forKey: Self.rejectionsKey).flatMap {
            try? JSONDecoder().decode(RejectionEnvelope.self, from: $0)
        }
        if Self.isUsableToken(token), let env = envelope, env.gen == token {
            rejections = env.entries
            let decoded = env.entries
            pruneRejections(now: Date().timeIntervalSince1970)
            if prunePersisted, rejections != decoded { saveRejectionsLocked(token: token) }
        } else {
            rejections = [:]
        }
    }

    public var count: Int { words.count }
    public var pendingCount: Int { pending.count }
    public var hasStoredData: Bool { !words.isEmpty || !pending.isEmpty || hasPersistedPendingBytes || defaults?.object(forKey: Self.rejectionsKey) != nil }

    public func allWords() -> [String] {
        words
    }

    public func contains(_ word: String) -> Bool {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return lowerSet.contains(trimmed.lowercased())
    }

    public func matchingPrefix(_ prefix: String, limit: Int = 6) -> [String] {
        let lowerPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lowerPrefix.isEmpty, limit > 0 else { return [] }
        var matches: [String] = []
        for word in words {
            if word.lowercased().hasPrefix(lowerPrefix), word.lowercased() != lowerPrefix {
                matches.append(word)
                if matches.count >= limit { break }
            }
        }
        return matches
    }

    /// Explicitly adds a word to the persistent custom dictionary (long-press learn or left-slot keep).
    public func learnExplicitly(_ rawWord: String) {
        guard rawWord.utf8.count <= Self.maxWordBytes else { return }
        let trimmed = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        if trimmed.count == 2 {
            let key = trimmed.lowercased()
            guard !lowerSet.contains(key) else { return }
            var entry = pending[key] ?? PendingWord()
            entry.keeps += 1
            entry.lastSeenDay = currentEpochDay()
            if entry.keeps >= Self.shortWordKeepsToLearn {
                promote(trimmed)
                pending.removeValue(forKey: key)
            } else {
                pending[key] = entry
                prunePendingIfNeeded()
                save()
            }
            return
        }
        promote(trimmed)
        pending.removeValue(forKey: trimmed.lowercased())
    }

    /// Records a word left standing by the user in `sessionID`; learns after `sessionsToLearn` distinct sessions.
    public func recordStandingWord(_ rawWord: String, sessionID: Int, at now: Date = Date()) {
        guard rawWord.utf8.count <= Self.maxWordBytes else { return }
        let trimmed = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3,
              trimmed.rangeOfCharacter(from: .decimalDigits) == nil,
              !contains(trimmed) else {
            return
        }
        let day = Int(now.timeIntervalSince1970 / 86_400)
        let key = trimmed.lowercased()
        var entry = pending[key] ?? PendingWord()
        if entry.lastSeenDay > 0, (day - entry.lastSeenDay) > Self.pendingDays {
            entry = PendingWord()
        }
        if entry.lastSessionID != sessionID {
            entry.sessions += 1
            entry.lastSessionID = sessionID
        }
        entry.lastSeenDay = day
        if entry.sessions >= Self.sessionsToLearn {
            promote(trimmed)
            pending.removeValue(forKey: key)
        } else {
            pending[key] = entry
            prunePendingIfNeeded()
            save()
        }
    }

    public func remove(_ word: String) {
        let key = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        words.removeAll { $0.lowercased() == key }
        lowerSet.remove(key)
        pending.removeValue(forKey: key)
        save()
    }

    /// Two-tier negative learning modelled on `TextInputCore`'s rejections database: a first revert is
    /// soft only (session suppression lives in the controller); repeating the rejection of the same
    /// `(typed, correction)` pair promotes hard rejections that decay logarithmically
    /// (`days < 4^(hard - 1)` within 180 days, so 1 hard rejection lasts 1 day, 2 last 4, 3 last 16).
    public func recordCorrectionRejection(typed: String, correction: String, at now: Date = Date()) {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let c = correction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard t.count >= 2, c.count >= 2, t.utf8.count <= 128, c.utf8.count <= 128, t != c,
              !t.contains(where: \.isNewline), !c.contains(where: \.isNewline) else { return }
        let wrote: Bool = epochs.withLock { () -> Bool in
            if epochs.readToken() != rejectionsGen || !Self.isUsableToken(rejectionsGen) {
                reloadLocked(prunePersisted: false)
            }
            let epoch = now.timeIntervalSince1970
            let key = "\(t.utf8.count):\(t)\(c)"
            var entry = rejections[key] ?? RejectionEntry(typed: t, correction: c, soft: 0, hard: 0, lastSoftAt: 0, lastHardAt: 0)
            if entry.lastSoftAt > 0, epoch - entry.lastSoftAt > Double(Self.pendingDays) * 86_400 {
                entry = RejectionEntry(typed: t, correction: c, soft: 0, hard: 0, lastSoftAt: 0, lastHardAt: 0)
            }
            entry.soft += 1
            entry.lastSoftAt = epoch
            if entry.soft >= 2 {
                entry.hard = min(8, entry.hard + 1)
                entry.lastHardAt = epoch
            }
            rejections[key] = entry
            pruneRejections(now: epoch)
            // Re-check inside lock immediately before write: never restamp with a rotated epoch token.
            guard let token = epochs.readToken(), token == rejectionsGen, Self.isUsableToken(token) else {
                return false
            }
            saveRejectionsLocked(token: token)
            return true
        } ?? false
        if !wrote {
            failClosedRejectionsInMemory()
        }
    }

    public func rejectedPairs() -> Set<RejectedCorrectionPair> {
        if let token = epochs.readToken(), token == rejectionsGen, Self.isUsableToken(token) {
            let minute = Int(Date().timeIntervalSince1970 / 60)
            if let key = cachedRejectionsKey, key.mutation == rejectionsMutation, key.minute == minute, key.gen == rejectionsGen {
                return cachedRejectionsValue
            }
            let value = computeRejectedPairs(at: Date().timeIntervalSince1970)
            cachedRejectionsKey = (rejectionsMutation, minute, rejectionsGen)
            cachedRejectionsValue = value
            return value
        }
        reload()
        return computeRejectedPairs(at: Date().timeIntervalSince1970)
    }

    public func rejectedPairs(at now: Date) -> Set<RejectedCorrectionPair> {
        if let token = epochs.readToken(), token == rejectionsGen, Self.isUsableToken(token) {
            return computeRejectedPairs(at: now.timeIntervalSince1970)
        }
        reload()
        return computeRejectedPairs(at: now.timeIntervalSince1970)
    }

    private func computeRejectedPairs(at epoch: TimeInterval) -> Set<RejectedCorrectionPair> {
        var result: Set<RejectedCorrectionPair> = []
        for entry in rejections.values where entry.hard >= 1 {
            let days = (epoch - entry.lastHardAt) / 86_400
            guard days <= Self.hardDecayDays, days < pow(4.0, Double(min(entry.hard, 8) - 1)) else { continue }
            result.insert(RejectedCorrectionPair(typed: entry.typed, correction: entry.correction))
        }
        return result
    }

    public func clearAll() {
        let locked: Bool = epochs.withLock { () -> Bool in
            // Rotate durable epoch token first (if writable), then always delete persisted keys inside lock.
            rejectionsGen = writeFreshTokenLocked()
            words.removeAll()
            lowerSet.removeAll()
            pending.removeAll()
            rejections = [:]
            rejectionsMutation &+= 1
            cachedRejectionsKey = nil
            cachedRejectionsValue = []
            hasPersistedPendingBytes = false
            if let defaults {
                defaults.removeObject(forKey: Self.defaultsKey)
                defaults.removeObject(forKey: Self.pendingKey)
                defaults.removeObject(forKey: Self.rejectionsKey)
            }
            return true
        } ?? false
        if !locked {
            // Lock unavailable: fail closed in memory and still remove persisted keys (never write anything).
            rejectionsGen = "unpersisted-\(UUID().uuidString)"
            words.removeAll()
            lowerSet.removeAll()
            pending.removeAll()
            failClosedRejectionsInMemory()
            hasPersistedPendingBytes = false
            if let defaults {
                defaults.removeObject(forKey: Self.defaultsKey)
                defaults.removeObject(forKey: Self.pendingKey)
                defaults.removeObject(forKey: Self.rejectionsKey)
            }
        }
    }

    private func promote(_ word: String) {
        let key = word.lowercased()
        guard lowerSet.insert(key).inserted else { return }
        words.append(word)
        enforceBudgets()
        save()
    }

    private func enforceBudgets() {
        if words.count > Self.maxWords {
            let overflow = words.count - Self.maxWords
            let dropped = words.prefix(overflow)
            for item in dropped {
                lowerSet.remove(item.lowercased())
            }
            words.removeFirst(overflow)
        }
        var totalBytes = words.reduce(into: 0) { $0 += $1.utf8.count + 4 }
        while totalBytes > Self.maxBytes, !words.isEmpty {
            let removed = words.removeFirst()
            lowerSet.remove(removed.lowercased())
            totalBytes -= (removed.utf8.count + 4)
        }
    }

    private func prunePendingIfNeeded() {
        let cutoff = currentEpochDay() - Self.pendingDays
        pending = pending.filter { $0.value.lastSeenDay == 0 || $0.value.lastSeenDay >= cutoff }
        if pending.count > Self.maxPending {
            let sortedKeys = pending
                .sorted { $0.value.lastSeenDay < $1.value.lastSeenDay }
                .prefix(pending.count - Self.maxPending)
                .map(\.key)
            for k in sortedKeys {
                pending.removeValue(forKey: k)
            }
        }
    }

    private func save() {
        guard let defaults else { return }
        defaults.set(words, forKey: Self.defaultsKey)
        if pending.isEmpty {
            defaults.removeObject(forKey: Self.pendingKey)
            hasPersistedPendingBytes = false
        } else if let encoded = try? JSONEncoder().encode(pending) {
            defaults.set(encoded, forKey: Self.pendingKey)
            hasPersistedPendingBytes = true
        }
    }

    private func pruneRejections(now: TimeInterval) {
        rejectionsMutation &+= 1
        let staleCutoff = now - 86_400
        let hardCutoff = now - Self.hardDecayDays * 86_400
        rejections = rejections.filter { _, e in
            (e.hard >= 1 && e.lastHardAt >= hardCutoff) || (e.soft >= 1 && e.lastSoftAt >= staleCutoff)
        }
        if rejections.count > Self.maxRejections {
            let keep = rejections.sorted { max($0.value.lastHardAt, $0.value.lastSoftAt) > max($1.value.lastHardAt, $1.value.lastSoftAt) }
                .prefix(Self.maxRejections).map(\.key)
            rejections = rejections.filter { keep.contains($0.key) }
        }
        while let data = try? JSONEncoder().encode(rejections), data.count > Self.maxRejectionBytes, !rejections.isEmpty {
            let keepCount = max(0, min(rejections.count - 1, rejections.count / 2))
            let newest = rejections.sorted { max($0.value.lastHardAt, $0.value.lastSoftAt) > max($1.value.lastHardAt, $1.value.lastSoftAt) }
                .prefix(keepCount).map(\.key)
            let newestSet = Set(newest)
            rejections = rejections.filter { newestSet.contains($0.key) }
        }
    }

    private func saveRejectionsLocked(token: String) {
        guard let defaults else { return }
        guard !rejections.isEmpty, Self.isUsableToken(token), token == rejectionsGen,
              let data = try? JSONEncoder().encode(RejectionEnvelope(gen: token, entries: rejections)),
              data.count <= Self.maxRejectionBytes else {
            if rejections.isEmpty { defaults.removeObject(forKey: Self.rejectionsKey) }
            return
        }
        defaults.set(data, forKey: Self.rejectionsKey)
        cachedRejectionsKey = nil
        cachedRejectionsValue = []
    }

    private func currentEpochDay() -> Int {
        Int(Date().timeIntervalSince1970 / 86_400)
    }
}

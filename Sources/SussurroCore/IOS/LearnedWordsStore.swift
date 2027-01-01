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

    struct Generation<Value: Codable>: Codable {
        var gen: String
        var entries: Value
    }

    // Selective erasure publishes all three envelopes, even for empty categories.
    // A missing envelope in this generation means the defaults cache has not caught up.
    private static let retainedPrefix = "retained-"
    private var requiresAllEnvelopes: Bool { generation.hasPrefix(Self.retainedPrefix) }

    private static let clearPendingKey = "sussurro.keyboard.clearPending"

    /// Durable per-namespace epoch token in a no-backup file inside the shared App Group container
    /// (`group.dev.mneves.sussurro` is declared in host and keyboard entitlements). Cross-process commits
    /// are serialized by `flock`. Lock failures or epoch-write failures fail closed and never restamp a
    /// stale write with a newly rotated token.
    private final class EpochStore {
        private struct VerifiedStamp: Equatable {
            let dev: dev_t
            let ino: UInt64
            let ctimeSec: Int
            let ctimeNsec: Int
            let mtimeSec: Int
            let mtimeNsec: Int
            let size: off_t
        }

        let directory: URL?
        let fileName: String
        private let cachedFilePath: String?
        private var verified: (stamp: VerifiedStamp, token: String)?

        init(directory: URL?, namespace: String) {
            self.directory = directory
            let name = "rejections-epoch-\(String(Self.fnvHex(namespace), radix: 16)).json"
            self.fileName = name
            self.cachedFilePath = directory?.appendingPathComponent(name).path
        }

        static func fnvHex(_ s: String) -> UInt64 {
            var h: UInt64 = 0xcbf29ce484222325
            for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
            return h
        }

        private static func statStamp(at path: String) -> VerifiedStamp? {
            var st = stat()
            guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
            return VerifiedStamp(
                dev: st.st_dev,
                ino: st.st_ino,
                ctimeSec: st.st_ctimespec.tv_sec,
                ctimeNsec: st.st_ctimespec.tv_nsec,
                mtimeSec: st.st_mtimespec.tv_sec,
                mtimeNsec: st.st_mtimespec.tv_nsec,
                size: st.st_size
            )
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
            guard let url = fileURL(), let path = cachedFilePath else { return nil }
            for _ in 0..<2 {
                guard let stamp = Self.statStamp(at: path) else {
                    verified = nil
                    return nil
                }
                // Fast path: unchanged (dev, ino, ctime, mtime, size) means neither content,
                // atomic replacement, unlink nor xattr backup-exclusion changed since verification.
                if let verified, verified.stamp == stamp {
                    return verified.token
                }
                verified = nil
                guard (try? url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) == true,
                      let data = try? Data(contentsOf: url),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let token = obj["token"] as? String, !token.isEmpty else { return nil }
                if let postStamp = Self.statStamp(at: path), postStamp == stamp {
                    verified = (postStamp, token)
                    return token
                }
            }
            return nil
        }

        @discardableResult
        func writeToken(_ token: String) -> Bool {
            verified = nil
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
            guard readToken() == token else {
                try? FileManager.default.removeItem(at: url)
                return false
            }
            return true
        }

        func invalidate() -> Bool {
            verified = nil
            guard let url = fileURL() else { return false }
            return Darwin.unlink(url.path) == 0 || errno == ENOENT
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
    private var generation = ""
    private var rejectionsMutation = 0
    private var cachedRejectionsKey: (mutation: Int, minute: Int, gen: String)?
    private var cachedRejectionsValue: Set<RejectedCorrectionPair> = []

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
        self.epochs = EpochStore(directory: generationDirectory ?? Self.defaultEpochDirectory(namespace: namespace), namespace: namespace)
        reload()
    }

    private static func defaultEpochDirectory(namespace: String) -> URL? {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: CohereCoreMLModelStore.appGroupIdentifier) {
            return group.appendingPathComponent("Library/Application Support/KeyboardRejections", isDirectory: true)
        }
        #if os(iOS)
        guard namespace != defaultNamespace else { return nil }
        #endif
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

    private func resetMemory() {
        words = []
        lowerSet = []
        pending = [:]
        generation = ""
        failClosedRejectionsInMemory()
    }

    private var lastPreferences: Data?
    private var learningAllowed = false

    /// A notification can lag behind the next key. Decode only when the shared value changes.
    private var allowsLearning: Bool {
        guard let defaults else { return false }
        guard let data = defaults.data(forKey: IOSKeyboardPreferences.storageKey) else {
            return defaults.object(forKey: IOSKeyboardPreferences.storageKey) == nil
        }
        if data != lastPreferences {
            lastPreferences = data
            learningAllowed = (try? JSONDecoder().decode(IOSKeyboardPreferences.self, from: data))?.typing.learnsTyping == true
        }
        return learningAllowed
    }

    private var isCurrent: Bool {
        Self.isUsableToken(generation) && defaults?.bool(forKey: Self.clearPendingKey) != true
            && epochs.readToken() == generation
    }

    @discardableResult
    public func reload(prunePersisted: Bool = false) -> Bool {
        let previous = generation
        if epochs.withLock({ reloadLocked(prunePersisted: prunePersisted) }) == nil {
            resetMemory()
        }
        return previous != generation
    }

    private func load<Value: Codable>(_ type: Value.Type, key: String) -> Value? {
        guard let data = defaults?.data(forKey: key),
              let envelope = try? JSONDecoder().decode(Generation<Value>.self, from: data),
              envelope.gen == generation else { return nil }
        return envelope.entries
    }

    private func reloadLocked(prunePersisted: Bool) {
        resetMemory()
        if defaults?.bool(forKey: Self.clearPendingKey) == true {
            guard clearLocked() else { return }
        }
        generation = epochs.readToken() ?? writeFreshTokenLocked()
        guard Self.isUsableToken(generation) else { return }

        let stored = load([String].self, key: Self.defaultsKey)
        let waiting = load([String: PendingWord].self, key: Self.pendingKey)
        let rejected = load([String: RejectionEntry].self, key: Self.rejectionsKey)
        // The epoch file may be visible before App Group preferences. Refuse writes,
        // including pruning, until a later reload sees the complete retained set.
        if requiresAllEnvelopes, stored == nil || waiting == nil || rejected == nil {
            resetMemory()
            return
        }
        if let stored {
            words = stored.suffix(Self.maxWords).filter { $0.utf8.count <= Self.maxWordBytes }
            lowerSet = Set(words.map { $0.lowercased() })
        }
        if let decoded = waiting {
            pending = decoded.filter { $0.key.utf8.count <= Self.maxWordBytes }
            prunePendingIfNeeded()
            if prunePersisted, pending != decoded { savePendingLocked() }
        }
        if let decoded = rejected {
            rejections = decoded
            pruneRejections(now: Date().timeIntervalSince1970)
            if prunePersisted, rejections != decoded { saveRejectionsLocked(token: generation) }
        }
    }

    /// Keep this token with a staged observation. Erasing even one item invalidates earlier work.
    public var currentGeneration: String? { isCurrent ? generation : nil }

    public struct Review: Sendable {
        public let words: [String]
        public let pendingCount: Int
        public let pairs: [RejectedCorrectionPair]
        public let hasStoredData: Bool
    }

    public func review() -> Review {
        reload()
        let active = computeRejectedPairs(at: Date().timeIntervalSince1970)
        return Review(words: words, pendingCount: pending.count,
                      pairs: active.sorted { ($0.typed, $0.correction) < ($1.typed, $1.correction) },
                      hasStoredData: hasStoredData)
    }

    public var count: Int { allWords().count }
    public var pendingCount: Int {
        if !isCurrent { reload() }
        return pending.count
    }
    public var hasStoredData: Bool {
        [Self.defaultsKey, Self.pendingKey, Self.rejectionsKey, Self.clearPendingKey].contains {
            defaults?.object(forKey: $0) != nil
        }
    }

    public func allWords() -> [String] {
        if !isCurrent { reload() }
        return words
    }

    public func contains(_ word: String) -> Bool {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if !isCurrent { reload() }
        return lowerSet.contains(trimmed.lowercased())
    }

    public func matchingPrefix(_ prefix: String, limit: Int = 6) -> [String] {
        let lowerPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lowerPrefix.isEmpty, limit > 0 else { return [] }
        var matches: [String] = []
        for word in allWords() {
            if word.lowercased().hasPrefix(lowerPrefix), word.lowercased() != lowerPrefix {
                matches.append(word)
                if matches.count >= limit { break }
            }
        }
        return matches
    }

    /// Explicitly adds a word to the persistent custom dictionary (long-press learn or left-slot keep).
    public func learnExplicitly(_ rawWord: String, generation: String? = nil) {
        guard rawWord.utf8.count <= Self.maxWordBytes else { return }
        let trimmed = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        updateVocabulary(expectedGeneration: generation) { learnLocked(trimmed) }
    }

    private func learnLocked(_ trimmed: String) {
        if trimmed.count == 2 {
            let key = trimmed.lowercased()
            guard !lowerSet.contains(key) else { return }
            var entry = pending[key] ?? PendingWord()
            entry.keeps += 1
            entry.lastSeenDay = currentEpochDay()
            if entry.keeps >= Self.shortWordKeepsToLearn {
                promote(trimmed)
            } else {
                pending[key] = entry
                prunePendingIfNeeded()
            }
            return
        }
        promote(trimmed)
    }

    /// Records a word left standing by the user in `sessionID`; learns after `sessionsToLearn` distinct sessions.
    public func recordStandingWord(_ rawWord: String, sessionID: Int, at now: Date = Date(),
                                   generation: String? = nil) {
        guard rawWord.utf8.count <= Self.maxWordBytes else { return }
        let trimmed = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3,
              trimmed.rangeOfCharacter(from: .decimalDigits) == nil else { return }
        updateVocabulary(expectedGeneration: generation) {
            guard !lowerSet.contains(trimmed.lowercased()) else { return }
            recordLocked(trimmed, sessionID: sessionID, at: now)
        }
    }

    private func recordLocked(_ trimmed: String, sessionID: Int, at now: Date) {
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
        } else {
            pending[key] = entry
            prunePendingIfNeeded()
        }
    }

    @discardableResult
    public func remove(_ word: String) -> Bool {
        let key = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return false }
        return erase {
            words.removeAll { $0.lowercased() == key }
            lowerSet.remove(key)
            pending.removeValue(forKey: key)
        }
    }

    @discardableResult
    public func removeRejection(_ pair: RejectedCorrectionPair) -> Bool {
        erase {
            rejections.removeValue(forKey: Self.rejectionKey(pair.typed, pair.correction))
        }
    }

    private static func rejectionKey(_ typed: String, _ correction: String) -> String {
        "\(typed.utf8.count):\(typed)\(correction)"
    }

    // A second instance may have added unrelated entries since the review screen opened.
    // Read under the same lock and encode the retained entries before retiring the old generation.
    private func erase(_ change: () -> Void) -> Bool {
        guard let defaults else { return false }
        let saved = epochs.withLock {
            reloadLocked(prunePersisted: false)
            guard isCurrent else { return false }
            change()
            if words.isEmpty && pending.isEmpty && rejections.isEmpty { return clearLocked() }
            let next = Self.retainedPrefix + UUID().uuidString
            let encoder = JSONEncoder()
            guard let keptWords = try? encoder.encode(Generation(gen: next, entries: words)),
                  let keptPending = try? encoder.encode(Generation(gen: next, entries: pending)),
                  let keptPairs = try? encoder.encode(Generation(gen: next, entries: rejections)),
                  keptPairs.count <= Self.maxRejectionBytes,
                  isCurrent, epochs.writeToken(next) else { return false }
            generation = next
            defaults.set(keptWords, forKey: Self.defaultsKey)
            defaults.set(keptPending, forKey: Self.pendingKey)
            defaults.set(keptPairs, forKey: Self.rejectionsKey)
            return true
        }
        if saved != true { resetMemory() }
        return saved == true
    }

    /// Two-tier negative learning modelled on `TextInputCore`'s rejections database: a first revert is
    /// soft only (session suppression lives in the controller); repeating the rejection of the same
    /// `(typed, correction)` pair promotes hard rejections that decay logarithmically
    /// (`days < 4^(hard - 1)` within 180 days, so 1 hard rejection lasts 1 day, 2 last 4, 3 last 16).
    public func recordCorrectionRejection(typed: String, correction: String, at now: Date = Date(),
                                           generation expected: String? = nil) {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let c = correction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard t.count >= 2, c.count >= 2, t.utf8.count <= 128, c.utf8.count <= 128, t != c,
              !t.contains(where: \.isNewline), !c.contains(where: \.isNewline) else { return }
        let wrote: Bool = epochs.withLock { () -> Bool in
            if !isCurrent {
                reloadLocked(prunePersisted: false)
                guard isCurrent else { return false }
            }
            guard allowsLearning, expected == nil || expected == generation else { return false }
            let epoch = now.timeIntervalSince1970
            let key = Self.rejectionKey(t, c)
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
            guard isCurrent else {
                return false
            }
            saveRejectionsLocked(token: generation)
            return true
        } ?? false
        if !wrote { resetMemory() }
    }

    public func suggestionSnapshot() -> (words: [String], rejections: Set<RejectedCorrectionPair>, generation: String?) {
        guard allowsLearning else { return ([], [], nil) }
        let pairs = rejectedPairs()
        return (words, pairs, Self.isUsableToken(generation) ? generation : nil)
    }

    public func rejectedPairs() -> Set<RejectedCorrectionPair> {
        if isCurrent {
            let minute = Int(Date().timeIntervalSince1970 / 60)
            if let key = cachedRejectionsKey, key.mutation == rejectionsMutation, key.minute == minute, key.gen == generation {
                return cachedRejectionsValue
            }
            let value = computeRejectedPairs(at: Date().timeIntervalSince1970)
            cachedRejectionsKey = (rejectionsMutation, minute, generation)
            cachedRejectionsValue = value
            return value
        }
        reload()
        return computeRejectedPairs(at: Date().timeIntervalSince1970)
    }

    public func rejectedPairs(at now: Date) -> Set<RejectedCorrectionPair> {
        if isCurrent {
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

    /// A failed clear remains pending. Other writers must finish it before using the old generation.
    @discardableResult
    public func clearAll() -> Bool {
        resetMemory()
        defaults?.set(true, forKey: Self.clearPendingKey)
        if let cleared = epochs.withLock({ clearLocked() }) { return cleared }
        removePreferences()
        return false
    }

    private func removePreferences() {
        for key in [Self.defaultsKey, Self.pendingKey, Self.rejectionsKey] {
            defaults?.removeObject(forKey: key)
        }
    }

    private func clearLocked() -> Bool {
        generation = writeFreshTokenLocked()
        removePreferences()
        guard Self.isUsableToken(generation) || epochs.invalidate() else { return false }
        defaults?.removeObject(forKey: Self.clearPendingKey)
        return defaults != nil
    }

    private func promote(_ word: String) {
        let key = word.lowercased()
        guard lowerSet.insert(key).inserted else { return }
        pending.removeValue(forKey: key)
        words.append(word)
        enforceBudgets()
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

    private func updateVocabulary(expectedGeneration: String? = nil, _ update: () -> Void) {
        guard let defaults else { return }
        let saved = epochs.withLock {
            if !isCurrent { reloadLocked(prunePersisted: false) }
            guard allowsLearning, isCurrent, expectedGeneration == nil || expectedGeneration == generation else { return false }
            let previous = words
            update()
            if previous != words {
                if words.isEmpty && !requiresAllEnvelopes {
                    defaults.removeObject(forKey: Self.defaultsKey)
                } else {
                    guard let data = try? JSONEncoder().encode(Generation(gen: generation, entries: words)) else { return false }
                    defaults.set(data, forKey: Self.defaultsKey)
                }
            }
            savePendingLocked()
            return true
        }
        if saved != true { resetMemory() }
    }

    private func savePendingLocked() {
        if pending.isEmpty && !requiresAllEnvelopes {
            defaults?.removeObject(forKey: Self.pendingKey)
        } else if let data = try? JSONEncoder().encode(Generation(gen: generation, entries: pending)) {
            defaults?.set(data, forKey: Self.pendingKey)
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
        if rejections.isEmpty && !requiresAllEnvelopes {
            defaults.removeObject(forKey: Self.rejectionsKey)
            return
        }
        guard Self.isUsableToken(token), token == generation,
              let data = try? JSONEncoder().encode(Generation(gen: token, entries: rejections)),
              data.count <= Self.maxRejectionBytes else { return }
        defaults.set(data, forKey: Self.rejectionsKey)
        cachedRejectionsKey = nil
        cachedRejectionsValue = []
    }

    private func currentEpochDay() -> Int {
        Int(Date().timeIntervalSince1970 / 86_400)
    }
}

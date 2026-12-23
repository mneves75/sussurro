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

    private let defaults: UserDefaults?
    private var words: [String] = []
    private var lowerSet: Set<String> = []
    private var pending: [String: PendingWord] = [:]
    private var hasPersistedPendingBytes = false

    public convenience init(suiteName: String? = CohereCoreMLModelStore.appGroupIdentifier) {
        self.init(defaults: suiteName.map { UserDefaults(suiteName: $0) } ?? .standard)
    }

    public init(defaults: UserDefaults?) {
        self.defaults = defaults
        reload()
    }

    public func reload(prunePersisted: Bool = false) {
        guard let defaults else {
            words = []
            lowerSet = []
            pending = [:]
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
    }

    public var count: Int { words.count }
    public var pendingCount: Int { pending.count }
    public var hasStoredData: Bool { !words.isEmpty || !pending.isEmpty || hasPersistedPendingBytes }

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

    public func clearAll() {
        words.removeAll()
        lowerSet.removeAll()
        pending.removeAll()
        hasPersistedPendingBytes = false
        if let defaults {
            defaults.removeObject(forKey: Self.defaultsKey)
            defaults.removeObject(forKey: Self.pendingKey)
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

    private func currentEpochDay() -> Int {
        Int(Date().timeIntervalSince1970 / 86_400)
    }
}

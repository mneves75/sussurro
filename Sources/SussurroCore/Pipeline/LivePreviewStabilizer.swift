import Foundation

/// Two-tone live dictation preview split into stabilized prefix words (`confirmed`)
/// and tentative trailing words still subject to ASR revision (`volatile`).
public struct LivePreviewTranscript: Equatable, Sendable {
    public let confirmed: String
    public let volatile: String

    public init(confirmed: String, volatile: String) {
        self.confirmed = confirmed
        self.volatile = volatile
    }

    public var isEmpty: Bool {
        confirmed.isEmpty && volatile.isEmpty
    }

    public var separatorBetweenParts: String {
        guard !confirmed.isEmpty, !volatile.isEmpty else { return "" }
        if Self.isSpacelessScript(confirmed) && Self.isSpacelessScript(volatile) {
            return ""
        }
        return " "
    }

    public var fullText: String {
        "\(confirmed)\(separatorBetweenParts)\(volatile)"
    }

    /// Keeps the floating caret capsule compact while preserving the trailing live words being spoken.
    public func windowed(maxCharacters: Int = 140) -> LivePreviewTranscript {
        guard maxCharacters > 0 else { return self }
        let total = fullText
        guard total.count > maxCharacters else { return self }

        if volatile.count >= maxCharacters {
            let suffixLen = max(1, maxCharacters - 2)
            let truncated = "… " + String(volatile.suffix(suffixLen)).trimmingCharacters(in: .whitespaces)
            return LivePreviewTranscript(confirmed: "", volatile: truncated)
        }

        let sepCount = separatorBetweenParts.count
        let budgetForConfirmed = maxCharacters - volatile.count - sepCount - 2 // reserve "… "
        guard budgetForConfirmed > 4, !confirmed.isEmpty else {
            return LivePreviewTranscript(confirmed: "", volatile: volatile)
        }

        if Self.isSpacelessScript(confirmed) {
            let kept = String(confirmed.suffix(budgetForConfirmed))
            return LivePreviewTranscript(confirmed: "…\(kept)", volatile: volatile)
        }

        let words = confirmed.split(whereSeparator: \.isWhitespace).map(String.init)
        var keptWords: [String] = []
        var used = 0
        for word in words.reversed() {
            let cost = word.count + (keptWords.isEmpty ? 0 : 1)
            if used + cost > budgetForConfirmed {
                break
            }
            keptWords.append(word)
            used += cost
        }
        if keptWords.isEmpty {
            return LivePreviewTranscript(confirmed: "…" + confirmed.suffix(budgetForConfirmed), volatile: volatile)
        }
        let windowedConfirmed = "… " + keptWords.reversed().joined(separator: " ")
        return LivePreviewTranscript(confirmed: windowedConfirmed, volatile: volatile)
    }

    private static func isSpacelessScript(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace) else { return false }
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF, // Hiragana / Katakana
                 0x4E00...0x9FFF, // CJK Unified Ideographs
                 0x3400...0x4DBF: // CJK Extension A
                return true
            default:
                continue
            }
        }
        return false
    }
}

/// Stabilizes rolling ASR hypotheses using LocalAgreement-2 across consecutive preview ticks.
public struct LivePreviewStabilizer: Sendable {
    private var previousWords: [String] = []
    private var previousNormalized: [String] = []
    private var previousRaw: String = ""
    private var confirmedWordCount: Int = 0
    private var confirmedCharCount: Int = 0

    public init() {}

    public mutating func reset() {
        previousWords.removeAll(keepingCapacity: false)
        previousNormalized.removeAll(keepingCapacity: false)
        previousRaw = ""
        confirmedWordCount = 0
        confirmedCharCount = 0
    }

    /// Once the audio window slides, the beginning of the next hypothesis may be
    /// in the middle of the last one. Keep a prefix only at a unique word overlap.
    /// The final transcription always starts from the complete audio.
    mutating func updateSlidingWindow(with hypothesis: String) -> LivePreviewTranscript {
        let words = hypothesis.split(whereSeparator: \.isWhitespace).map(String.init)
        let normalized = words.map(Self.normalizeWord)
        guard normalized.count >= 2, confirmedWordCount > 0 else { return update(with: hypothesis) }
        var overlap = 1
        var anchor: Int?
        for index in max(0, confirmedWordCount - 96)...min(confirmedWordCount, previousNormalized.count) {
            let count = zip(previousNormalized[index...], normalized).prefix(while: { $0 == $1 }).count
            if count > overlap {
                overlap = count
                anchor = index
            } else if count == overlap {
                anchor = nil
            }
        }
        guard let anchor, anchor > 0 else { return update(with: hypothesis) }
        return update(with: (previousWords.prefix(anchor) + words).joined(separator: " "))
    }

    public mutating func update(with hypothesis: String) -> LivePreviewTranscript {
        let trimmed = hypothesis.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return LivePreviewTranscript(confirmed: "", volatile: "")
        }

        let words = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.count == 1, words[0].count >= 4, Self.containsSpacelessScript(words[0]) {
            return updateSpaceless(with: words[0])
        }

        let normalized = words.map(Self.normalizeWord)
        let agreedCount = Self.commonPrefixLength(previousNormalized, normalized)

        // Preserve monotonic confirmed prefix only as long as the latest hypothesis still agrees with it.
        var preservedConfirmed = 0
        let limit = min(confirmedWordCount, previousNormalized.count, normalized.count)
        while preservedConfirmed < limit && previousNormalized[preservedConfirmed] == normalized[preservedConfirmed] {
            preservedConfirmed += 1
        }
        if preservedConfirmed < confirmedWordCount {
            preservedConfirmed = agreedCount
        }

        let nextConfirmed = min(words.count, max(preservedConfirmed, agreedCount))
        previousWords = words
        previousNormalized = normalized
        previousRaw = trimmed
        confirmedWordCount = nextConfirmed
        confirmedCharCount = 0

        let confirmed = words.prefix(nextConfirmed).joined(separator: " ")
        let volatile = words.dropFirst(nextConfirmed).joined(separator: " ")
        return LivePreviewTranscript(confirmed: confirmed, volatile: volatile)
    }

    private mutating func updateSpaceless(with current: String) -> LivePreviewTranscript {
        let prevChars = Array(previousRaw)
        let currChars = Array(current)
        let agreed = Self.commonPrefixLength(prevChars, currChars)

        var preserved = 0
        let limit = min(confirmedCharCount, prevChars.count, currChars.count)
        while preserved < limit && prevChars[preserved] == currChars[preserved] {
            preserved += 1
        }
        if preserved < confirmedCharCount {
            preserved = agreed
        }

        let nextConfirmed = min(currChars.count, max(preserved, agreed))
        previousRaw = current
        previousWords = [current]
        previousNormalized = [current]
        confirmedCharCount = nextConfirmed
        confirmedWordCount = 0

        let confirmed = String(currChars.prefix(nextConfirmed))
        let volatile = String(currChars.dropFirst(nextConfirmed))
        return LivePreviewTranscript(confirmed: confirmed, volatile: volatile)
    }

    private static func normalizeWord(_ word: String) -> String {
        let stripped = word.trimmingCharacters(in: .punctuationCharacters).lowercased()
        return stripped.isEmpty ? word.lowercased() : stripped
    }

    private static func commonPrefixLength<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        let count = min(a.count, b.count)
        var i = 0
        while i < count && a[i] == b[i] {
            i += 1
        }
        return i
    }

    private static func containsSpacelessScript(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF,
                 0x4E00...0x9FFF,
                 0x3400...0x4DBF:
                return true
            default:
                continue
            }
        }
        return false
    }
}

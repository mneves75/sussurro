import Foundation
import Synchronization

/// Single-pass O(N) scanner returning UTF-16 `NSRange`s for URLs, email addresses, and backtick code spans
/// so replacement rules never mangle links, emails, or identifiers inside code blocks.
public enum ProtectedSpanScanner {
    private static let linkAndEmailRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:https?://|www\.)[^\s<>\"']+|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
        options: [.caseInsensitive]
    )
    private static let backtickRunRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"`+"#,
        options: []
    )

    /// Each supported span requires a period (www or email), colon (scheme)
    /// or backtick. Avoid running both regular expressions on plain prose.
    static func protectsEnd(of text: String) -> Bool {
        guard text.utf8.contains(where: {
            $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: "`")
        }) else { return false }
        let end = text.utf16.count
        return protectedRanges(in: text).contains { NSMaxRange($0) == end }
    }

    public static func protectedRanges(in text: String) -> [NSRange] {
        guard !text.isEmpty else { return [] }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var spans: [NSRange] = []

        if let linkAndEmailRegex {
            for match in linkAndEmailRegex.matches(in: text, range: fullRange) {
                let adjusted = trimTrailingURLPunctuation(in: nsText, range: match.range)
                if adjusted.length > 0 {
                    spans.append(adjusted)
                }
            }
        }

        if let backtickRunRegex {
            let runs = backtickRunRegex.matches(in: text, range: fullRange).map(\.range)
            if !runs.isEmpty {
                var nextByLength: [Int: Int] = [:]
                var closingIndex = [Int?](repeating: nil, count: runs.count)
                for idx in runs.indices.reversed() {
                    let len = runs[idx].length
                    closingIndex[idx] = nextByLength[len]
                    nextByLength[len] = idx
                }

                var i = 0
                while i < runs.count {
                    let open = runs[i]
                    if let closeIdx = closingIndex[i] {
                        let close = runs[closeIdx]
                        spans.append(NSRange(location: open.location, length: NSMaxRange(close) - open.location))
                        i = closeIdx + 1
                    } else {
                        // Unclosed backtick run protects through the end of the text safely.
                        spans.append(NSRange(location: open.location, length: fullRange.length - open.location))
                        break
                    }
                }
            }
        }

        guard spans.count > 1 else { return spans }
        let sorted = spans.sorted {
            if $0.location != $1.location { return $0.location < $1.location }
            return $0.length > $1.length
        }
        var merged: [NSRange] = []
        merged.reserveCapacity(sorted.count)
        for span in sorted {
            if let last = merged.last, span.location <= NSMaxRange(last) {
                let end = max(NSMaxRange(last), NSMaxRange(span))
                merged[merged.count - 1] = NSRange(location: last.location, length: end - last.location)
            } else {
                merged.append(span)
            }
        }
        return merged
    }

    private static func trimTrailingURLPunctuation(in nsText: NSString, range: NSRange) -> NSRange {
        var length = range.length
        let trailingPunctuation = Set<unichar>([46, 44, 59, 58, 33, 63]) // . , ; : ! ?
        while length > 0 {
            let ch = nsText.character(at: range.location + length - 1)
            if trailingPunctuation.contains(ch) {
                length -= 1
                continue
            }
            if ch == 41 { // ')' — strip only when unmatched inside the URL itself
                var openCount = 0
                var closeCount = 0
                for idx in 0..<length {
                    let c = nsText.character(at: range.location + idx)
                    if c == 40 { openCount += 1 } else if c == 41 { closeCount += 1 }
                }
                if closeCount > openCount {
                    length -= 1
                    continue
                }
            }
            break
        }
        return NSRange(location: range.location, length: length)
    }

    public static func intersects(_ range: NSRange, protectedSpans: [NSRange]) -> Bool {
        for span in protectedSpans {
            if span.location >= NSMaxRange(range) { break }
            if NSIntersectionRange(range, span).length > 0 {
                return true
            }
        }
        return false
    }
}

public enum ReplacementDictionary {
    private struct CacheKey: Hashable, Sendable {
        let find: String
        let wholeWord: Bool
        let caseSensitive: Bool
    }

    private static let regexCache = Mutex<[CacheKey: NSRegularExpression]>([:])
    private static let maxCachedPatterns = 512

    public static func apply(_ text: String, rules: [ReplacementRule]) -> String {
        apply(text, rules: rules, vocabulary: [])
    }

    public static func apply(_ text: String, rules: [ReplacementRule], vocabulary: [String]) -> String {
        guard !text.isEmpty else { return text }
        var output = text
        for rule in rules where rule.isEnabled && !rule.find.isEmpty {
            output = applySingle(output, rule: rule)
        }
        if !vocabulary.isEmpty {
            output = FuzzyVocabularyMatcher.apply(output, vocabulary: vocabulary)
        }
        return output
    }

    private static func compiledRegex(for rule: ReplacementRule) -> NSRegularExpression? {
        let key = CacheKey(find: rule.find, wholeWord: rule.wholeWord, caseSensitive: rule.caseSensitive)
        if let cached = regexCache.withLock({ $0[key] }) {
            return cached
        }
        let escaped = NSRegularExpression.escapedPattern(for: rule.find)
        let pattern = rule.wholeWord
            ? "(?<![\\p{L}\\p{N}_])\(escaped)(?![\\p{L}\\p{N}_])"
            : escaped
        let options: NSRegularExpression.Options = rule.caseSensitive ? [] : [.caseInsensitive]
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        regexCache.withLock { cache in
            if cache.count >= maxCachedPatterns {
                cache.removeAll(keepingCapacity: true)
            }
            cache[key] = regex
        }
        return regex
    }

    private static func applySingle(_ input: String, rule: ReplacementRule) -> String {
        guard let regex = compiledRegex(for: rule) else {
            return input
        }

        let nsInput = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: nsInput.length))
        guard !matches.isEmpty else { return input }

        let protectedSpans = ProtectedSpanScanner.protectedRanges(in: input)
        let eligibleMatches = protectedSpans.isEmpty
            ? matches
            : matches.filter { !ProtectedSpanScanner.intersects($0.range, protectedSpans: protectedSpans) }
        guard !eligibleMatches.isEmpty else { return input }

        let result = NSMutableString(string: input)
        for match in eligibleMatches.reversed() {
            let matchedText = nsInput.substring(with: match.range)
            let replacement = rule.preserveCase
                ? adaptCase(of: rule.replace, matching: matchedText)
                : rule.replace
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }

    private static func adaptCase(of replacement: String, matching source: String) -> String {
        guard !source.isEmpty, !replacement.isEmpty else { return replacement }
        let letters = source.filter(\.isLetter)
        if !letters.isEmpty && letters.allSatisfy(\.isUppercase) {
            return replacement.uppercased()
        }
        if let first = source.first, first.isUppercase {
            return replacement.prefix(1).uppercased() + replacement.dropFirst()
        }
        return replacement
    }
}

/// Fuzzy n-gram + phonetic (Soundex + Levenshtein) matcher inspired by Handy's custom-word corrector,
/// respecting `ProtectedSpanScanner` ranges and preserving exact whitespace/newlines and outer punctuation.
public enum FuzzyVocabularyMatcher {
    private typealias Match = (canonical: String, score: Double)

    private struct VocabKey {
        let canonical: String
        let bytes: [UInt8]
        let soundexCode: String?
    }

    /// Myers' bit-vector Levenshtein distance. The candidate has at most 50
    /// ASCII bytes, so one word stores an entire column of the edit matrix.
    private struct ASCIIPattern {
        let length: Int
        let lastBit: UInt64
        let equalityMasks: [UInt64]

        init(_ candidate: String) {
            length = candidate.utf8.count
            lastBit = 1 << (length - 1)
            var masks = [UInt64](repeating: 0, count: 128)
            for (index, byte) in candidate.utf8.enumerated() {
                masks[Int(byte)] |= 1 << index
            }
            equalityMasks = masks
        }

        func distance(to bytes: [UInt8]) -> Int {
            var positive = UInt64.max
            var negative: UInt64 = 0
            var distance = length
            for byte in bytes {
                let equal = equalityMasks[Int(byte)]
                let vertical = equal | negative
                let horizontal = (((equal & positive) &+ positive) ^ positive) | equal
                let increase = negative | ~(horizontal | positive)
                let decrease = positive & horizontal
                if increase & lastBit != 0 { distance += 1 }
                if decrease & lastBit != 0 { distance -= 1 }

                let shiftedIncrease = (increase << 1) | 1
                let shiftedDecrease = decrease << 1
                positive = shiftedDecrease | ~(vertical | shiftedIncrease)
                negative = shiftedIncrease & vertical
            }
            return distance
        }
    }

    private struct Token {
        let raw: String
        let range: NSRange
        let leadingPunct: String
        let core: String
        let trailingPunct: String
        let key: String
        let protected: Bool
    }

    private static let nonWhitespaceRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\S+"#,
        options: []
    )

    public static func soundex(_ word: String) -> String {
        let scalars = word.uppercased().unicodeScalars.filter { $0.value >= 65 && $0.value <= 90 }
        guard let first = scalars.first else { return "" }

        func code(for scalar: UnicodeScalar) -> Character? {
            switch scalar.value {
            case 66, 70, 80, 86: return "1" // B, F, P, V
            case 67, 71, 74, 75, 81, 83, 88, 90: return "2" // C, G, J, K, Q, S, X, Z
            case 68, 84: return "3" // D, T
            case 76: return "4" // L
            case 77, 78: return "5" // M, N
            case 82: return "6" // R
            default: return nil
            }
        }

        var result = String(first)
        var lastCode = code(for: first)
        for scalar in scalars.dropFirst() {
            if scalar.value == 72 || scalar.value == 87 { // H, W do not separate identical codes
                continue
            }
            let current = code(for: scalar)
            if let current, current != lastCode {
                result.append(current)
                if result.count == 4 { break }
            }
            lastCode = current
        }
        while result.count < 4 {
            result.append("0")
        }
        return result
    }

    public static func levenshteinDistance(_ a: String, _ b: String) -> Int {
        let lhs = Array(a.unicodeScalars)
        let rhs = Array(b.unicodeScalars)
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }

        var prev = Array(0...rhs.count)
        var curr = Array(repeating: 0, count: rhs.count + 1)

        for (i, lc) in lhs.enumerated() {
            curr[0] = i + 1
            for (j, rc) in rhs.enumerated() {
                let cost = lc == rc ? 0 : 1
                curr[j + 1] = min(
                    prev[j + 1] + 1,
                    curr[j] + 1,
                    prev[j] + cost
                )
            }
            swap(&prev, &curr)
        }
        return prev[rhs.count]
    }

    public static func apply(_ text: String, vocabulary: [String], threshold: Double = 0.28) -> String {
        guard !text.isEmpty, !vocabulary.isEmpty, let regex = nonWhitespaceRegex else { return text }

        let keys = buildVocabularyKeys(vocabulary)
        guard !keys.isEmpty else { return text }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        let protectedSpans = ProtectedSpanScanner.protectedRanges(in: text)
        let tokens: [Token] = matches.map { match in
            let raw = nsText.substring(with: match.range)
            let (leading, core, trailing) = splitOuterPunctuation(raw)
            let isProtected = !protectedSpans.isEmpty && ProtectedSpanScanner.intersects(match.range, protectedSpans: protectedSpans)
            return Token(
                raw: raw,
                range: match.range,
                leadingPunct: leading,
                core: core,
                trailingPunct: trailing,
                key: normalizeASCIIKey(core),
                protected: isProtected
            )
        }

        struct ReplacementEdit {
            let range: NSRange
            let text: String
        }

        var edits: [ReplacementEdit] = []
        var matchesByKey: [String: Match?] = [:]
        var i = 0
        while i < tokens.count {
            if tokens[i].protected {
                i += 1
                continue
            }

            var best: (n: Int, canonical: String, score: Double)?
            for n in stride(from: 3, through: 1, by: -1) {
                guard i + n <= tokens.count else { continue }
                let slice = tokens[i..<(i + n)]
                if slice.contains(where: \.protected) { continue }
                if n > 1 {
                    var crossesBoundary = false
                    for k in i..<(i + n - 1) {
                        if !tokens[k].trailingPunct.isEmpty || !tokens[k + 1].leadingPunct.isEmpty {
                            crossesBoundary = true
                            break
                        }
                        let gapStart = NSMaxRange(tokens[k].range)
                        let gapEnd = tokens[k + 1].range.location
                        if gapEnd > gapStart {
                            let gap = nsText.substring(with: NSRange(location: gapStart, length: gapEnd - gapStart))
                            if gap.contains("\n") || gap.contains("\r") {
                                crossesBoundary = true
                                break
                            }
                        }
                    }
                    if crossesBoundary { continue }
                }

                guard !slice.contains(where: { $0.key.isEmpty }) else { continue }
                let candidateKey = slice.map(\.key).joined()
                let match: Match?
                if let cached = matchesByKey[candidateKey] {
                    match = cached
                } else {
                    match = bestMatch(for: candidateKey, keys: keys, threshold: threshold)
                    if matchesByKey.count < 2_048 {
                        matchesByKey.updateValue(match, forKey: candidateKey)
                    }
                }
                guard let match else { continue }
                if best == nil || match.score < best!.score {
                    best = (n, match.canonical, match.score)
                }
            }

            if let chosen = best {
                let first = tokens[i]
                let last = tokens[i + chosen.n - 1]
                let combinedRange = NSRange(
                    location: first.range.location,
                    length: NSMaxRange(last.range) - first.range.location
                )
                let cased = preserveCasePattern(originalCore: first.core, canonical: chosen.canonical)
                edits.append(ReplacementEdit(
                    range: combinedRange,
                    text: "\(first.leadingPunct)\(cased)\(last.trailingPunct)"
                ))
                i += chosen.n
            } else {
                i += 1
            }
        }

        guard !edits.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for edit in edits.reversed() {
            mutable.replaceCharacters(in: edit.range, with: edit.text)
        }
        return mutable as String
    }

    private static func buildVocabularyKeys(_ vocabulary: [String]) -> [VocabKey] {
        var out: [VocabKey] = []
        for word in vocabulary {
            let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let primary = normalizeASCIIKey(trimmed)
            if isSupportedFuzzyKey(primary) {
                out.append(VocabKey(
                    canonical: trimmed,
                    bytes: Array(primary.utf8),
                    soundexCode: isASCIIAlphabetic(primary) && primary.count >= 4 ? soundex(primary) : nil
                ))
            }
            if trimmed.contains("&") {
                let expanded = normalizeASCIIKey(trimmed.replacingOccurrences(of: "&", with: " and "))
                if isSupportedFuzzyKey(expanded), expanded != primary {
                    out.append(VocabKey(
                        canonical: trimmed,
                        bytes: Array(expanded.utf8),
                        soundexCode: isASCIIAlphabetic(expanded) && expanded.count >= 4 ? soundex(expanded) : nil
                    ))
                }
            }
        }
        return out
    }

    private static func bestMatch(
        for candidate: String,
        keys: [VocabKey],
        threshold: Double
    ) -> Match? {
        guard isSupportedFuzzyKey(candidate), candidate.utf8.count <= 50 else { return nil }
        let pattern = ASCIIPattern(candidate)
        let candidateIsAlpha = isASCIIAlphabetic(candidate) && pattern.length >= 4
        let candidateSoundex = candidateIsAlpha ? soundex(candidate) : nil

        var bestCanonical: String?
        var bestScore = Double.greatestFiniteMagnitude

        for entry in keys {
            let maxLen = Double(max(pattern.length, entry.bytes.count))
            let lenDiff = Double(abs(pattern.length - entry.bytes.count))
            let maxAllowedDiff = max(2.0, maxLen * 0.25)
            guard lenDiff <= maxAllowedDiff else { continue }

            let dist = pattern.distance(to: entry.bytes)
            let baseScore = maxLen > 0 ? Double(dist) / maxLen : 1.0
            let phoneticBoost = (candidateSoundex != nil && entry.soundexCode == candidateSoundex)
            let score = phoneticBoost ? baseScore * 0.3 : baseScore

            if score < threshold && score < bestScore {
                bestScore = score
                bestCanonical = entry.canonical
            }
        }
        guard let bestCanonical else { return nil }
        return (bestCanonical, bestScore)
    }

    private static func normalizeASCIIKey(_ input: String) -> String {
        var result = ""
        for scalar in input.unicodeScalars {
            if scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar)) {
                result.append(Character(scalar).lowercased())
            } else if !scalar.isASCII {
                return ""
            }
        }
        return result
    }

    private static func isSupportedFuzzyKey(_ key: String) -> Bool {
        !key.isEmpty && key.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
    }

    private static func isASCIIAlphabetic(_ key: String) -> Bool {
        !key.isEmpty && key.unicodeScalars.allSatisfy {
            ($0.value >= 97 && $0.value <= 122) || ($0.value >= 65 && $0.value <= 90)
        }
    }

    private static func splitOuterPunctuation(_ word: String) -> (String, String, String) {
        let scalars = Array(word.unicodeScalars)
        let alnum = CharacterSet.alphanumerics
        guard let firstIdx = scalars.firstIndex(where: { alnum.contains($0) }),
              let lastIdx = scalars.lastIndex(where: { alnum.contains($0) }),
              firstIdx <= lastIdx else {
            return (word, "", "")
        }
        let leading = String(String.UnicodeScalarView(scalars[..<firstIdx]))
        let core = String(String.UnicodeScalarView(scalars[firstIdx...lastIdx]))
        let trailing = String(String.UnicodeScalarView(scalars[(lastIdx + 1)...]))
        return (leading, core, trailing)
    }

    private static func preserveCasePattern(originalCore: String, canonical: String) -> String {
        let letters = originalCore.filter(\.isLetter)
        if !letters.isEmpty && letters.allSatisfy(\.isUppercase) {
            return canonical.uppercased()
        }
        // Preserve canonical mixed/lower casing (e.g. "iPhone", "cohere-metal") unless source starts uppercase and canonical started lowercase.
        if let origFirst = originalCore.first, origFirst.isUppercase,
           let canonFirst = canonical.first, canonFirst.isLowercase {
            return canonical.prefix(1).uppercased() + canonical.dropFirst()
        }
        return canonical
    }
}

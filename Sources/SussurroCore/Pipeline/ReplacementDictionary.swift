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
    private static let simNaoBytes = Array("sim/nao".utf8)

    /// Whether the text ends inside a link, an email address, code, a path or a name like “@joao”, “#sao” and “valor_nao”.
    public static func protectsEnd(of text: String) -> Bool {
        let start = text.lastIndex(where: \.isWhitespace).map(text.index(after:)) ?? text.startIndex
        let chunk = text[start...]
        // A leading underscore only starts WhatsApp italics, and “sim/nao” is neither a link nor a path.
        // Byte checks avoid Foundation String.range per character on every keystroke.
        let bytes = chunk.utf8
        var hasMarker = false, hasSlash = false, isSimNao = bytes.count == 7, hasUnderAfterFirst = false
        for (i, b) in bytes.enumerated() {
            if b == 64 || b == 35 || b == 36 || b == 92 { hasMarker = true }
            if b == 47 { hasSlash = true }
            if i > 0, b == 95 { hasUnderAfterFirst = true }
            if isSimNao {
                let folded = (b >= 65 && b <= 90) ? b + 32 : b
                if folded != Self.simNaoBytes[i] { isSimNao = false }
            }
        }
        if hasMarker || hasUnderAfterFirst || (hasSlash && !isSimNao) { return true }
        // Each remaining span requires a period (www), colon (scheme) or backtick.
        // Avoid running both regular expressions on plain prose.
        guard text.utf8.contains(where: {
            $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: "`")
        }) else { return false }
        let end = text.utf16.count
        return protectedRanges(in: text).contains { NSMaxRange($0) == end }
    }

    public static func protectedRanges(in text: String) -> [NSRange] {
        // The regexes cost 100 times this scan, so they only look where a span can be.
        let (words, hasBacktick) = spanCandidates(in: text)
        guard hasBacktick || !words.isEmpty else { return [] }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var spans: [NSRange] = []

        if let linkAndEmailRegex {
            for word in words {
                for match in linkAndEmailRegex.matches(in: text, range: word) {
                    let adjusted = trimTrailingURLPunctuation(in: nsText, range: match.range)
                    if adjusted.length > 0 {
                        spans.append(adjusted)
                    }
                }
            }
        }

        if hasBacktick, let backtickRunRegex {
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

    /// The words that may hold a link or an address, as UTF-16 ranges, and whether there is any backtick.
    /// Every link or address holds “://”, “www.” or “@” and never crosses a space or a line feed.
    static func spanCandidates(in text: String) -> (words: [NSRange], hasBacktick: Bool) {
        var words: [NSRange] = []
        var hasBacktick = false, isCandidate = false
        var start = 0, offset = 0 // UTF-16
        var window: UInt32 = 0 // the last four bytes
        for byte in text.utf8 {
            window = window << 8 | UInt32(byte)
            if byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\n") {
                if isCandidate { words.append(NSRange(location: start, length: offset - start)) }
                isCandidate = false
                start = offset + 1
            } else if byte == UInt8(ascii: "`") {
                hasBacktick = true
            } else if byte == UInt8(ascii: "@")
                || window & 0xFF_FFFF == 0x3A_2F2F // "://"
                || window | 0x2020_2000 == 0x7777_772E { // "www.", "WWW."
                isCandidate = true
            }
            if byte & 0xC0 != 0x80 { offset += byte >= 0xF0 ? 2 : 1 }
        }
        if isCandidate { words.append(NSRange(location: start, length: offset - start)) }
        return (words, hasBacktick)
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

/// Compiled rule patterns, shared between calls. A pattern takes about 19 KB, so there is a fixed limit.
final class ReplacementRegexCache: Sendable {
    struct Key: Hashable, Sendable {
        /// Bytes, because `String` calls “é” and “e” + U+0301 equal while their patterns match different text.
        let find: [UInt8]
        let wholeWord: Bool
        let caseSensitive: Bool

        init(_ rule: ReplacementRule) {
            find = Array(rule.find.utf8)
            wholeWord = rule.wholeWord
            caseSensitive = rule.caseSensitive
        }
    }

    private struct State {
        var entries: [Key: (regex: NSRegularExpression, lastCall: Int)] = [:]
        var calls = 0
        var compiled = 0
    }

    private let limit: Int
    private let state = Mutex(State())

    init(limit: Int) {
        self.limit = limit
    }

    var compiledCount: Int { state.withLock { $0.compiled } }
    var count: Int { state.withLock { $0.entries.count } }

    /// Starts a call. Returns its number and the patterns already compiled, in order.
    func begin(_ keys: [Key]) -> (call: Int, cached: [NSRegularExpression?]) {
        state.withLock { state in
            state.calls += 1
            let call = state.calls
            return (call, keys.map { key in
                state.entries[key]?.lastCall = call
                return state.entries[key]?.regex
            })
        }
    }

    /// Compiles outside the lock, so another caller never waits for it. When the cache is full, the new pattern
    /// takes the place of the one unused for longest. If this call uses them all, it is not kept.
    func regex(for key: Key, call: Int) -> NSRegularExpression? {
        if let regex = state.withLock({ $0.entries[key]?.regex }) { return regex }
        guard let regex = Self.compile(key) else { return nil }
        state.withLock { state in
            state.compiled += 1
            if state.entries.count >= limit {
                guard let oldest = state.entries.min(by: { $0.value.lastCall < $1.value.lastCall }),
                      oldest.value.lastCall < call else { return }
                state.entries[oldest.key] = nil
            }
            state.entries[key] = (regex, call)
        }
        return regex
    }

    private static func compile(_ key: Key) -> NSRegularExpression? {
        let escaped = NSRegularExpression.escapedPattern(for: String(decoding: key.find, as: UTF8.self))
        let pattern = key.wholeWord
            ? "(?<![\\p{L}\\p{N}_])\(escaped)(?![\\p{L}\\p{N}_])"
            : escaped
        let options: NSRegularExpression.Options = key.caseSensitive ? [] : [.caseInsensitive]
        return try? NSRegularExpression(pattern: pattern, options: options)
    }
}

public enum ReplacementDictionary {
    /// iOS ends a keyboard that uses about 60 MB, so an extension keeps fewer patterns.
    private static let sharedCache = ReplacementRegexCache(
        limit: Bundle.main.bundleURL.pathExtension == "appex" ? 512 : 2_048
    )

    public static func apply(_ text: String, rules: [ReplacementRule]) -> String {
        apply(text, rules: rules, vocabulary: [])
    }

    public static func apply(_ text: String, rules: [ReplacementRule], vocabulary: [String]) -> String {
        apply(text, rules: rules, vocabulary: vocabulary, cache: sharedCache)
    }

    static func apply(_ text: String, rules: [ReplacementRule], vocabulary: [String], cache: ReplacementRegexCache) -> String {
        guard !text.isEmpty else { return text }
        var output = text
        let active = rules.filter { $0.isEnabled && !$0.find.isEmpty }
        let keys = active.map(ReplacementRegexCache.Key.init)
        let (call, cached) = cache.begin(keys)
        for (index, rule) in active.enumerated() {
            guard let regex = cached[index] ?? cache.regex(for: keys[index], call: call) else { continue }
            output = applySingle(output, rule: rule, regex: regex)
        }
        if !vocabulary.isEmpty {
            output = FuzzyVocabularyMatcher.apply(output, vocabulary: vocabulary)
        }
        return output
    }

    private static func applySingle(_ input: String, rule: ReplacementRule, regex: NSRegularExpression) -> String {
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
    private struct VocabKey {
        let canonical: String
        let bytes: [UInt8]
        let length: Int
        let mask: UInt64
        let bigramMask: UInt64
    }

    private struct Token {
        let range: NSRange
        let leadingPunct: String
        let core: String
        let trailingPunct: String
        let key: String
        let hasNewlineBefore: Bool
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

    /// Myers' bit-vector Levenshtein distance. The candidate has at most 50
    /// ASCII bytes, so one word stores an entire column of the edit matrix.
    private struct ASCIIPattern {
        let length: Int
        let lastBit: UInt64
        let equalityMasks: [UInt64]

        init(_ candidate: [UInt8]) {
            length = candidate.count
            lastBit = 1 << (length - 1)
            var masks = [UInt64](repeating: 0, count: 128)
            for (index, byte) in candidate.enumerated() {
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

    public static func apply(_ text: String, vocabulary: [String], threshold: Double = 0.28) -> String {
        guard !text.isEmpty, !vocabulary.isEmpty, threshold.isFinite, threshold > 0, let regex = nonWhitespaceRegex else { return text }

        let index = VocabularyIndex(vocabulary, threshold: threshold)
        guard !index.keys.isEmpty else { return text }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        let protectedSpans = ProtectedSpanScanner.protectedRanges(in: text)
        var tokenNormCache: [String: (leading: String, core: String, trailing: String, key: String)] = [:]
        tokenNormCache.reserveCapacity(min(matches.count, 512))
        var tokens: [Token] = []
        tokens.reserveCapacity(matches.count)
        var prevEnd = 0
        for match in matches {
            let gapStart = prevEnd
            let gapEnd = match.range.location
            var hasNewlineBefore = false
            if gapEnd > gapStart {
                for p in gapStart..<gapEnd {
                    let cu = nsText.character(at: p)
                    if cu == 10 || cu == 13 || cu == 0x2028 || cu == 0x2029 || cu == 0x0085 {
                        hasNewlineBefore = true
                        break
                    }
                }
            }
            prevEnd = NSMaxRange(match.range)

            let raw = nsText.substring(with: match.range)
            let norm: (leading: String, core: String, trailing: String, key: String)
            if let cached = tokenNormCache[raw] {
                norm = cached
            } else {
                let (leading, core, trailing) = splitOuterPunctuation(raw)
                let key = normalizeASCIIKey(core)
                let computed = (leading, core, trailing, key)
                tokenNormCache[raw] = computed
                norm = computed
            }
            let isProtected = !protectedSpans.isEmpty && ProtectedSpanScanner.intersects(match.range, protectedSpans: protectedSpans)
            tokens.append(Token(
                range: match.range,
                leadingPunct: norm.leading,
                core: norm.core,
                trailingPunct: norm.trailing,
                key: isProtected ? "" : norm.key,
                hasNewlineBefore: hasNewlineBefore
            ))
        }

        struct ReplacementEdit {
            let range: NSRange
            let text: String
        }

        let maxCandidateLen = min(50, Int(ceil(Double(index.maxEntryLen) * 1.4)) + 3)

        var edits: [ReplacementEdit] = []
        var matchCache: [String: (canonical: String, score: Double)?] = [:]
        matchCache.reserveCapacity(min(tokens.count * 2, 1024))
        var visitedStamp = ContiguousArray<Int>(repeating: 0, count: index.keys.count)
        var stampGen = 1

        var i = 0
        while i < tokens.count {
            var best: (n: Int, canonical: String, score: Double)?
            var candidateKey = ""
            for end in i..<min(i + 3, tokens.count) {
                let token = tokens[end]
                guard !token.key.isEmpty else { break }
                if end > i && (token.hasNewlineBefore || !token.leadingPunct.isEmpty || !tokens[end - 1].trailingPunct.isEmpty) {
                    break
                }
                guard candidateKey.utf8.count + token.key.utf8.count <= maxCandidateLen else { break }
                candidateKey += token.key

                let match: (canonical: String, score: Double)?
                if let exact = index.exactByKey[candidateKey] {
                    match = (exact, 0.0)
                } else if let cached = matchCache[candidateKey] {
                    match = cached
                } else {
                    let bytes = Array(candidateKey.utf8)
                    stampGen &+= 1
                    if stampGen == 0 {
                        for z in 0..<visitedStamp.count { visitedStamp[z] = 0 }
                        stampGen = 1
                    }
                    let computed = bestMatchFast(
                        candBytes: bytes,
                        candMask: asciiAlnumBitmask(bytes),
                        candBigramMask: asciiBigramMask(bytes),
                        index: index,
                        visitedStamp: &visitedStamp,
                        stampGen: stampGen,
                        threshold: threshold
                    )
                    matchCache[candidateKey] = computed
                    match = computed
                }
                guard let match else { continue }
                // On equal scores, the longest phrase wins.
                if best == nil || match.score <= best!.score {
                    best = (end - i + 1, match.canonical, match.score)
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

    private struct VocabularyIndex {
        var keys: [VocabKey] = []
        var exactByKey: [String: String] = [:]
        var soundexBuckets: [UInt32: [Int]] = [:]
        var pigeonholeBuckets: [UInt16: [Int]] = [:]
        var fallbackKeys: [Int] = []
        var maxEntryLen = 0

        init(_ vocabulary: [String], threshold: Double) {
            keys.reserveCapacity(vocabulary.count)
            exactByKey.reserveCapacity(vocabulary.count)
            pigeonholeBuckets.reserveCapacity(vocabulary.count * 3)
            for word in vocabulary {
                let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
                insert(trimmed, canonical: trimmed, threshold: threshold)
                if trimmed.contains("&") {
                    insert(trimmed.replacingOccurrences(of: "&", with: " and "), canonical: trimmed, threshold: threshold)
                }
            }
        }

        private mutating func insert(_ spelling: String, canonical: String, threshold: Double) {
            let key = normalizeASCIIKey(spelling)
            // Equal keys have identical scores. Keep the first spelling for ties.
            guard !key.isEmpty, exactByKey[key] == nil else { return }
            exactByKey[key] = canonical
            let bytes = Array(key.utf8)
            let idx = keys.count
            keys.append(VocabKey(
                canonical: canonical, bytes: bytes, length: bytes.count,
                mask: asciiAlnumBitmask(bytes), bigramMask: asciiBigramMask(bytes)
            ))
            maxEntryLen = max(maxEntryLen, bytes.count)
            if let code = soundexCodePacked(bytes) {
                soundexBuckets[code, default: []].append(idx)
            }

            // At most d edits can break d disjoint pairs. One of d + 1 must survive.
            let maxLength = max(bytes.count + 2, Int(ceil(Double(bytes.count) / 0.75)))
            let pieces = maxEditDistance(cutoff: threshold, maxLen: Double(maxLength)) + 1
            guard bytes.count >= 2 * pieces else {
                fallbackKeys.append(idx)
                return
            }
            for pos in stride(from: 0, to: 2 * pieces, by: 2) {
                let pair = (UInt16(bytes[pos]) << 8) | UInt16(bytes[pos + 1])
                pigeonholeBuckets[pair, default: []].append(idx)
            }
        }
    }

    @inline(__always)
    private static func asciiAlnumBitmask(_ bytes: [UInt8]) -> UInt64 {
        var mask: UInt64 = 0
        for b in bytes {
            if b >= 97 && b <= 122 {
                mask |= UInt64(1) << UInt64(b - 97)
            } else if b >= 48 && b <= 57 {
                mask |= UInt64(1) << UInt64(26 + (b - 48))
            }
        }
        return mask
    }

    @inline(__always)
    private static func soundexCodePacked(_ bytes: [UInt8]) -> UInt32? {
        guard bytes.count >= 4 else { return nil }
        for b in bytes where b < 97 || b > 122 { return nil }
        @inline(__always) func code(for b: UInt8) -> UInt32 {
            switch b {
            case 98, 102, 112, 118: return 1 // b, f, p, v
            case 99, 103, 106, 107, 113, 115, 120, 122: return 2 // c, g, j, k, q, s, x, z
            case 100, 116: return 3 // d, t
            case 108: return 4 // l
            case 109, 110: return 5 // m, n
            case 114: return 6 // r
            default: return 0
            }
        }
        let first = bytes[0]
        var packed = UInt32(first) << 12
        var shift = 8
        var last = code(for: first)
        for idx in 1..<bytes.count {
            let b = bytes[idx]
            if b == 104 || b == 119 { continue } // h, w
            let c = code(for: b)
            if c != 0, c != last {
                packed |= (c << shift)
                shift -= 4
                if shift < 0 { break }
            }
            last = c
        }
        return packed
    }

    @inline(__always)
    private static func asciiBigramMask(_ bytes: [UInt8]) -> UInt64 {
        guard bytes.count >= 2 else { return 0 }
        var mask: UInt64 = 0
        for i in 0..<(bytes.count - 1) {
            let h = (UInt64(bytes[i]) &* 131) &+ UInt64(bytes[i + 1])
            mask |= UInt64(1) << (h & 63)
        }
        return mask
    }

    // Round outwards when undoing score normalization. The final score comparison
    // decides strict thresholds and ties, even one ULP apart.
    private static func maxEditDistance(cutoff: Double, maxLen: Double) -> Int {
        Int(min(1, cutoff.nextUp) * maxLen)
    }

    private static func bestMatchFast(
        candBytes: [UInt8],
        candMask: UInt64,
        candBigramMask: UInt64,
        index: VocabularyIndex,
        visitedStamp: inout ContiguousArray<Int>,
        stampGen: Int,
        threshold: Double
    ) -> (canonical: String, score: Double)? {
        let candLen = candBytes.count
        guard candLen > 0, candLen <= 50 else { return nil }
        let candidateSoundex = soundexCodePacked(candBytes)
        let pattern = ASCIIPattern(candBytes)

        var bestCanonical: String?
        var bestScore = Double.greatestFiniteMagnitude
        var bestOrigIdx = Int.max

        @inline(__always) func evaluateEntry(_ idx: Int, phoneticBoost: Bool) {
            let entryLen = index.keys[idx].length
            let maxLenInt = candLen > entryLen ? candLen : entryLen
            let maxLen = Double(maxLenInt)
            let lenDiff = abs(candLen - entryLen)
            guard Double(lenDiff) <= max(2.0, maxLen * 0.25) else { return }

            let rawCutoff = min(threshold, bestScore)
            let cutoff = phoneticBoost ? (rawCutoff.nextUp / 0.3) : rawCutoff
            let maxDist = maxEditDistance(cutoff: cutoff, maxLen: maxLen)
            if lenDiff > maxDist { return }

            let mask = index.keys[idx].mask
            if (candMask & ~mask).nonzeroBitCount > maxDist { return }
            if (mask & ~candMask).nonzeroBitCount > maxDist { return }

            let bMask = index.keys[idx].bigramMask
            let maxBigramDiff = maxDist * 2
            if (candBigramMask & ~bMask).nonzeroBitCount > maxBigramDiff { return }
            if (bMask & ~candBigramMask).nonzeroBitCount > maxBigramDiff { return }

            let dist = pattern.distance(to: index.keys[idx].bytes)
            guard dist <= maxDist else { return }
            let baseScore = maxLen > 0 ? Double(dist) / maxLen : 1.0
            let score = phoneticBoost ? baseScore * 0.3 : baseScore
            if score < threshold && (score < bestScore || (score == bestScore && idx < bestOrigIdx)) {
                bestScore = score
                bestOrigIdx = idx
                bestCanonical = index.keys[idx].canonical
            }
        }

        // Check exact phonetic (Soundex) bucket first.
        if let candidateSoundex, let bucket = index.soundexBuckets[candidateSoundex] {
            for idx in bucket {
                visitedStamp[idx] = stampGen
                evaluateEntry(idx, phoneticBoost: true)
            }
        }

        // Query pigeonhole 2-gram buckets (mathematically guaranteed non-empty overlap for matching keys >= 10 chars).
        if candLen >= 2 {
            for p in 0..<(candLen - 1) {
                let pair = (UInt16(candBytes[p]) << 8) | UInt16(candBytes[p + 1])
                guard let bucket = index.pigeonholeBuckets[pair] else { continue }
                for idx in bucket where visitedStamp[idx] != stampGen {
                    visitedStamp[idx] = stampGen
                    evaluateEntry(idx, phoneticBoost: false)
                }
            }
        }

        // Short keys (not split into disjoint 2-gram chunks).
        for idx in index.fallbackKeys where visitedStamp[idx] != stampGen {
            visitedStamp[idx] = stampGen
            evaluateEntry(idx, phoneticBoost: false)
        }

        guard let bestCanonical else { return nil }
        return (bestCanonical, bestScore)
    }

    private static func normalizeASCIIKey(_ input: String) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(input.utf8.count)
        for b in input.utf8 {
            if b >= 128 { return "" }
            if b >= 65 && b <= 90 {
                bytes.append(b &+ 32)
            } else if (b >= 97 && b <= 122) || (b >= 48 && b <= 57) {
                bytes.append(b)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func splitOuterPunctuation(_ word: String) -> (String, String, String) {
        if word.utf8.allSatisfy({ $0 < 128 }) {
            let bytes = Array(word.utf8)
            @inline(__always) func isAlnum(_ b: UInt8) -> Bool {
                (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57)
            }
            guard let firstIdx = bytes.firstIndex(where: isAlnum),
                  let lastIdx = bytes.lastIndex(where: isAlnum),
                  firstIdx <= lastIdx else {
                return (word, "", "")
            }
            if firstIdx == 0 && lastIdx == bytes.count - 1 {
                return ("", word, "")
            }
            return (
                String(decoding: bytes[..<firstIdx], as: UTF8.self),
                String(decoding: bytes[firstIdx...lastIdx], as: UTF8.self),
                String(decoding: bytes[(lastIdx + 1)...], as: UTF8.self)
            )
        }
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

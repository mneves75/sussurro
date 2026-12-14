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
        guard !text.isEmpty,
              text.utf8.contains(where: {
                  $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: "`") || $0 == UInt8(ascii: "@")
              }) else {
            return []
        }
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
    private struct VocabKey {
        let canonical: String
        let key: String
        let bytes: [UInt8]
        let mask: UInt64
        let bigramMask: UInt64
        let soundexCode: UInt32?
        let origOrder: Int
    }

    private struct Token {
        let raw: String
        let range: NSRange
        let leadingPunct: String
        let core: String
        let trailingPunct: String
        let key: String
        let keyBytes: [UInt8]
        let mask: UInt64
        let bigramMask: UInt64
        let protected: Bool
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
        if a.utf8.allSatisfy({ $0 < 0x80 }) && b.utf8.allSatisfy({ $0 < 0x80 }) {
            return asciiEditDistance(Array(a.utf8), Array(b.utf8))
        }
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

    private static func asciiEditDistance(_ lhs: [UInt8], _ rhs: [UInt8], maxDist: Int? = nil) -> Int {
        let m = lhs.count
        let n = rhs.count
        if m == 0 { return n }
        if n == 0 { return m }
        var prev = ContiguousArray<Int>(0...n)
        var curr = ContiguousArray<Int>(repeating: 0, count: n + 1)
        return asciiEditDistance(lhs, rhs, maxDist: maxDist, prev: &prev, curr: &curr)
    }

    private static func asciiEditDistance(
        _ lhs: [UInt8],
        _ rhs: [UInt8],
        maxDist: Int? = nil,
        prev: inout ContiguousArray<Int>,
        curr: inout ContiguousArray<Int>
    ) -> Int {
        let m = lhs.count
        let n = rhs.count
        if m == 0 { return n }
        if n == 0 { return m }
        if let maxDist, abs(m - n) > maxDist { return maxDist + 1 }

        if prev.count < n + 1 {
            prev = ContiguousArray<Int>(0...n)
            curr = ContiguousArray<Int>(repeating: 0, count: n + 1)
        } else {
            for j in 0...n { prev[j] = j }
        }
        let bound = maxDist ?? Int.max

        for i in 0..<m {
            let lb = lhs[i]
            curr[0] = i + 1
            var rowMin = curr[0]
            for j in 0..<n {
                let cost = lb == rhs[j] ? 0 : 1
                let val = min(prev[j + 1] + 1, curr[j] + 1, prev[j] + cost)
                curr[j + 1] = val
                if val < rowMin { rowMin = val }
            }
            if rowMin > bound {
                return bound + 1
            }
            swap(&prev, &curr)
        }
        return prev[n]
    }

    public static func apply(_ text: String, vocabulary: [String], threshold: Double = 0.28) -> String {
        guard !text.isEmpty, !vocabulary.isEmpty, threshold.isFinite, threshold > 0, let regex = nonWhitespaceRegex else { return text }

        let keys = buildVocabularyKeys(vocabulary)
        guard !keys.isEmpty else { return text }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        let protectedSpans = ProtectedSpanScanner.protectedRanges(in: text)
        var tokenNormCache: [String: (leading: String, core: String, trailing: String, key: String, bytes: [UInt8], mask: UInt64, bigramMask: UInt64)] = [:]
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
            let norm: (leading: String, core: String, trailing: String, key: String, bytes: [UInt8], mask: UInt64, bigramMask: UInt64)
            if let cached = tokenNormCache[raw] {
                norm = cached
            } else {
                let (leading, core, trailing) = splitOuterPunctuation(raw)
                let key = normalizeASCIIKey(core)
                let keyBytes = Array(key.utf8)
                let computed = (leading, core, trailing, key, keyBytes, asciiAlnumBitmask(keyBytes), asciiBigramMask(keyBytes))
                tokenNormCache[raw] = computed
                norm = computed
            }
            let isProtected = !protectedSpans.isEmpty && ProtectedSpanScanner.intersects(match.range, protectedSpans: protectedSpans)
            tokens.append(Token(
                raw: raw,
                range: match.range,
                leadingPunct: norm.leading,
                core: norm.core,
                trailingPunct: norm.trailing,
                key: norm.key,
                keyBytes: norm.bytes,
                mask: norm.mask,
                bigramMask: norm.bigramMask,
                protected: isProtected,
                hasNewlineBefore: hasNewlineBefore
            ))
        }

        struct ReplacementEdit {
            let range: NSRange
            let text: String
        }

        // Unboxed parallel arrays + pigeonhole 2-gram index avoid O(|vocab|) scans on cache misses.
        let keyCount = keys.count
        var flatLens = ContiguousArray<Int>()
        var flatMasks = ContiguousArray<UInt64>()
        var flatBigramMasks = ContiguousArray<UInt64>()
        flatLens.reserveCapacity(keyCount)
        flatMasks.reserveCapacity(keyCount)
        flatBigramMasks.reserveCapacity(keyCount)
        var exactByKey: [String: String] = [:]
        exactByKey.reserveCapacity(keyCount)
        var soundexBuckets: [UInt32: [Int]] = [:]
        var pigeonholeBuckets: [UInt16: [Int]] = [:]
        pigeonholeBuckets.reserveCapacity(keyCount * 3)
        var fallbackKeys: [Int] = []
        var maxEntryLen = 0

        for (idx, entry) in keys.enumerated() {
            let len = entry.bytes.count
            if len > maxEntryLen { maxEntryLen = len }
            flatLens.append(len)
            flatMasks.append(entry.mask)
            flatBigramMasks.append(entry.bigramMask)
            if exactByKey[entry.key] == nil {
                exactByKey[entry.key] = entry.canonical
            }
            if let sx = entry.soundexCode {
                soundexBuckets[sx, default: []].append(idx)
            }
            let maxValidCandLen = max(len + 2, Int(ceil(Double(len) / 0.75)))
            let maxD = maxEditDistance(cutoff: threshold, maxLen: Double(maxValidCandLen), inclusive: false)
            let pieces = maxD + 1
            if threshold <= 0.34 && len >= 2 * pieces && (len - maxD) >= 2 {
                for p in 0..<pieces {
                    let pos = p * 2
                    let pair = (UInt16(entry.bytes[pos]) << 8) | UInt16(entry.bytes[pos + 1])
                    pigeonholeBuckets[pair, default: []].append(idx)
                }
            } else {
                fallbackKeys.append(idx)
            }
        }
        let maxCandidateLen = min(50, Int(ceil(Double(maxEntryLen) * 1.4)) + 3)

        var edits: [ReplacementEdit] = []
        var matchCache: [String: (canonical: String, score: Double)?] = [:]
        matchCache.reserveCapacity(min(tokens.count * 2, 1024))
        var dpPrev = ContiguousArray<Int>(0...64)
        var dpCurr = ContiguousArray<Int>(repeating: 0, count: 65)
        var candBytesBuf: [UInt8] = []
        candBytesBuf.reserveCapacity(64)
        var visitedStamp = ContiguousArray<Int>(repeating: 0, count: keyCount)
        var stampGen = 1

        var i = 0
        while i < tokens.count {
            if tokens[i].protected {
                i += 1
                continue
            }

            var best: (n: Int, canonical: String, score: Double)?
            for n in stride(from: 3, through: 1, by: -1) {
                guard i + n <= tokens.count else { continue }
                var hasProtectedOrEmpty = false
                var combinedLen = 0
                for k in i..<(i + n) {
                    if tokens[k].protected || tokens[k].keyBytes.isEmpty {
                        hasProtectedOrEmpty = true
                        break
                    }
                    combinedLen += tokens[k].keyBytes.count
                }
                if hasProtectedOrEmpty || combinedLen > maxCandidateLen { continue }

                if n > 1 {
                    var crossesBoundary = false
                    for k in i..<(i + n - 1) {
                        if !tokens[k].trailingPunct.isEmpty || !tokens[k + 1].leadingPunct.isEmpty || tokens[k + 1].hasNewlineBefore {
                            crossesBoundary = true
                            break
                        }
                    }
                    if crossesBoundary { continue }
                }

                let candidateKey: String
                if n == 1 {
                    candidateKey = tokens[i].key
                } else {
                    candBytesBuf.removeAll(keepingCapacity: true)
                    for k in i..<(i + n) {
                        candBytesBuf.append(contentsOf: tokens[k].keyBytes)
                    }
                    candidateKey = String(decoding: candBytesBuf, as: UTF8.self)
                }

                let match: (canonical: String, score: Double)?
                if let exact = exactByKey[candidateKey] {
                    match = (exact, 0.0)
                } else if let cached = matchCache[candidateKey] {
                    match = cached
                } else {
                    if n == 1 {
                        candBytesBuf.removeAll(keepingCapacity: true)
                        candBytesBuf.append(contentsOf: tokens[i].keyBytes)
                    }
                    let candMask = n == 1 ? tokens[i].mask : asciiAlnumBitmask(candBytesBuf)
                    let candBigramMask = n == 1 ? tokens[i].bigramMask : asciiBigramMask(candBytesBuf)
                    stampGen &+= 1
                    if stampGen == 0 {
                        for z in 0..<visitedStamp.count { visitedStamp[z] = 0 }
                        stampGen = 1
                    }
                    let computed = bestMatchFast(
                        candBytes: candBytesBuf,
                        candMask: candMask,
                        candBigramMask: candBigramMask,
                        keys: keys,
                        flatLens: flatLens,
                        flatMasks: flatMasks,
                        flatBigramMasks: flatBigramMasks,
                        pigeonholeBuckets: pigeonholeBuckets,
                        fallbackKeys: fallbackKeys,
                        soundexBuckets: soundexBuckets,
                        visitedStamp: &visitedStamp,
                        stampGen: stampGen,
                        threshold: threshold,
                        dpPrev: &dpPrev,
                        dpCurr: &dpCurr
                    )
                    matchCache[candidateKey] = computed
                    match = computed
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
        out.reserveCapacity(vocabulary.count)
        for word in vocabulary {
            let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let primary = normalizeASCIIKey(trimmed)
            if !primary.isEmpty {
                let bytes = Array(primary.utf8)
                out.append(VocabKey(
                    canonical: trimmed,
                    key: primary,
                    bytes: bytes,
                    mask: asciiAlnumBitmask(bytes),
                    bigramMask: asciiBigramMask(bytes),
                    soundexCode: soundexCodePacked(bytes),
                    origOrder: out.count
                ))
            }
            if trimmed.contains("&") {
                let expanded = normalizeASCIIKey(trimmed.replacingOccurrences(of: "&", with: " and "))
                if !expanded.isEmpty, expanded != primary {
                    let bytes = Array(expanded.utf8)
                    out.append(VocabKey(
                        canonical: trimmed,
                        key: expanded,
                        bytes: bytes,
                        mask: asciiAlnumBitmask(bytes),
                        bigramMask: asciiBigramMask(bytes),
                        soundexCode: soundexCodePacked(bytes),
                        origOrder: out.count
                    ))
                }
            }
        }
        return out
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

    @inline(__always)
    private static func maxEditDistance(cutoff: Double, maxLen: Double, inclusive: Bool) -> Int {
        guard cutoff.isFinite, cutoff > 0, maxLen > 0 else { return 0 }
        let maxInt = Int(maxLen)
        if cutoff >= 1.0 { return inclusive ? maxInt : max(0, maxInt - 1) }
        var d = min(maxInt, Int((cutoff + (inclusive ? 1e-12 : 0.0)) * maxLen))
        if inclusive {
            while d > 0 && (Double(d) / maxLen) > cutoff + 1e-12 { d -= 1 }
        } else {
            while d > 0 && (Double(d) / maxLen) >= cutoff { d -= 1 }
        }
        return max(0, d)
    }

    private static func bestMatchFast(
        candBytes: [UInt8],
        candMask: UInt64,
        candBigramMask: UInt64,
        keys: [VocabKey],
        flatLens: ContiguousArray<Int>,
        flatMasks: ContiguousArray<UInt64>,
        flatBigramMasks: ContiguousArray<UInt64>,
        pigeonholeBuckets: [UInt16: [Int]],
        fallbackKeys: [Int],
        soundexBuckets: [UInt32: [Int]],
        visitedStamp: inout ContiguousArray<Int>,
        stampGen: Int,
        threshold: Double,
        dpPrev: inout ContiguousArray<Int>,
        dpCurr: inout ContiguousArray<Int>
    ) -> (canonical: String, score: Double)? {
        let candLen = candBytes.count
        guard candLen > 0, candLen <= 50 else { return nil }
        let candidateSoundex = soundexCodePacked(candBytes)

        var bestCanonical: String?
        var bestScore = Double.greatestFiniteMagnitude
        var bestOrigIdx = Int.max

        @inline(__always) func evaluateEntry(_ idx: Int, phoneticBoost: Bool) {
            let entryLen = flatLens[idx]
            let maxLenInt = candLen > entryLen ? candLen : entryLen
            let maxLen = Double(maxLenInt)
            let lenDiff = abs(candLen - entryLen)
            guard Double(lenDiff) <= max(2.0, maxLen * 0.25) else { return }

            let allowEqual = (bestCanonical != nil) && (idx < bestOrigIdx)
            let rawCutoff = min(threshold, bestScore)
            let cutoff = phoneticBoost ? (rawCutoff / 0.3) : rawCutoff
            let maxDist = maxEditDistance(cutoff: cutoff, maxLen: maxLen, inclusive: allowEqual)
            if lenDiff > maxDist { return }

            let mask = flatMasks[idx]
            if (candMask & ~mask).nonzeroBitCount > maxDist { return }
            if (mask & ~candMask).nonzeroBitCount > maxDist { return }

            let bMask = flatBigramMasks[idx]
            let maxBigramDiff = maxDist * 2
            if (candBigramMask & ~bMask).nonzeroBitCount > maxBigramDiff { return }
            if (bMask & ~candBigramMask).nonzeroBitCount > maxBigramDiff { return }

            let dist = asciiEditDistance(candBytes, keys[idx].bytes, maxDist: maxDist, prev: &dpPrev, curr: &dpCurr)
            guard dist <= maxDist else { return }
            let baseScore = maxLen > 0 ? Double(dist) / maxLen : 1.0
            let score = phoneticBoost ? baseScore * 0.3 : baseScore
            if score < threshold && (score < bestScore || (score == bestScore && idx < bestOrigIdx)) {
                bestScore = score
                bestOrigIdx = idx
                bestCanonical = keys[idx].canonical
            }
        }

        // Check exact phonetic (Soundex) bucket first.
        if let candidateSoundex, let bucket = soundexBuckets[candidateSoundex] {
            for idx in bucket {
                visitedStamp[idx] = stampGen
                evaluateEntry(idx, phoneticBoost: true)
            }
        }

        // Query pigeonhole 2-gram buckets (mathematically guaranteed non-empty overlap for matching keys >= 10 chars).
        if candLen >= 2 {
            for p in 0..<(candLen - 1) {
                let pair = (UInt16(candBytes[p]) << 8) | UInt16(candBytes[p + 1])
                guard let bucket = pigeonholeBuckets[pair] else { continue }
                for idx in bucket where visitedStamp[idx] != stampGen {
                    visitedStamp[idx] = stampGen
                    evaluateEntry(idx, phoneticBoost: false)
                }
            }
        }

        // Short keys (not split into disjoint 2-gram chunks).
        for idx in fallbackKeys where visitedStamp[idx] != stampGen {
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

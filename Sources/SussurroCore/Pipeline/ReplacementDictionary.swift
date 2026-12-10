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
        guard !text.isEmpty, !rules.isEmpty else { return text }
        var output = text
        for rule in rules where rule.isEnabled && !rule.find.isEmpty {
            output = applySingle(output, rule: rule)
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

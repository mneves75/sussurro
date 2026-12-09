import Foundation

public enum ReplacementDictionary {
    public static func apply(_ text: String, rules: [ReplacementRule]) -> String {
        guard !text.isEmpty, !rules.isEmpty else { return text }
        var output = text
        for rule in rules where rule.isEnabled && !rule.find.isEmpty {
            output = applySingle(output, rule: rule)
        }
        return output
    }

    private static func applySingle(_ input: String, rule: ReplacementRule) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: rule.find)
        let pattern = rule.wholeWord
            ? "(?<![\\p{L}\\p{N}_])\(escaped)(?![\\p{L}\\p{N}_])"
            : escaped
        let options: NSRegularExpression.Options = rule.caseSensitive ? [] : [.caseInsensitive]
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return input
        }

        let nsInput = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: nsInput.length))
        guard !matches.isEmpty else { return input }

        let result = NSMutableString(string: input)
        for match in matches.reversed() {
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

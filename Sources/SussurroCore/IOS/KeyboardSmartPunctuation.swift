import Foundation

/// Smart punctuation, smart spacing around mid-sentence edits and suggestions, and dictation
/// boundary spacing (adapted from Hex `SmartPunctuation` & `FullKeyboardEngine+SmartSpace`, MIT).
public enum KeyboardSmartPunctuation: Sendable {
    public static let closingMarks: Set<Character> = [
        ".", ",", "!", "?", ";", ":", ")", "]", "}", "\u{201D}", "\u{2019}",
    ]
    public static let suggestionJoiners: Set<Character> = [",", ".", "!", "?", ";", ":"]
    public static let openingBoundaries: Set<Character> = [
        "(", "[", "{", "\"", "'", "\u{201C}", "\u{2018}", "\u{2014}",
    ]
    public static let dictationLeadingNoSpace: Set<Character> = [
        "(", "[", "{", "\"", "'", "\u{201C}", "\u{2018}", "/", "-", "\u{2014}",
    ]
    public static let emDash = "\u{2014}"

    /// Normalizes curly quotes to plain ASCII so lexicon and autocorrect lookups treat them uniformly.
    public static func plain(_ text: String) -> String {
        guard text.contains(where: { $0 == "\u{2018}" || $0 == "\u{2019}" || $0 == "\u{201C}" || $0 == "\u{201D}" }) else {
            return text
        }
        return String(text.map { char in
            switch char {
            case "\u{2018}", "\u{2019}": "'"
            case "\u{201C}", "\u{201D}": "\""
            default: char
            }
        })
    }

    public static func isSuggestionJoiner(_ text: String) -> Bool {
        text.count == 1 && text.first.map { suggestionJoiners.contains($0) } == true
    }

    /// True when the text immediately after the cursor already separates the current word
    /// (a space — not a newline — or a closing punctuation mark).
    public static func textAfterSeparates(_ afterInput: String?) -> Bool {
        guard let first = afterInput?.first else { return false }
        if first.isWhitespace { return !first.isNewline }
        return closingMarks.contains(first)
    }

    /// Curls `"` and `'` into typographic quotes based on the preceding character.
    public static func curledQuote(_ text: String, after previous: Character?) -> String {
        let opens = previous.map { $0.isWhitespace || openingBoundaries.contains($0) } ?? true
        switch text {
        case "\"": return opens ? "\u{201C}" : "\u{201D}"
        case "'": return opens ? "\u{2018}" : "\u{2019}"
        default: return text
        }
    }

    /// True when typing `-` immediately after `-` should collapse both into an em dash `—`.
    public static func shouldConvertDoubleHyphen(_ text: String, before contextBefore: String?, smartDashes: Bool) -> Bool {
        smartDashes && text == "-" && contextBefore?.last == "-"
    }

    /// Formats a persisted dictation for insertion at the current cursor without glueing onto
    /// a preceding word or doubling an existing trailing space/closing mark.
    public static func dictationInsertionText(_ text: String, before: String?, after: String?) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let needsLeading = before?.last.map { !$0.isWhitespace && !dictationLeadingNoSpace.contains($0) } ?? false
        let needsTrailing = !textAfterSeparates(after)
        return (needsLeading ? " " : "") + trimmed + (needsTrailing ? " " : "")
    }
}

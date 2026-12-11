import Foundation

/// Hex-inspired output style applied cleanly across app, keyboard, warm sessions, and widgets.
public enum DictationStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case polished
    case casual
    case notes
    case verbatim

    public var id: String { rawValue }
}

/// Configurable post-transcription formatting options stored in App Group preferences.
public struct DictationFormattingOptions: Codable, Equatable, Sendable {
    public var style: DictationStyle
    public var lowercase: Bool
    public var formatLists: Bool
    public var spokenPunctuation: Bool
    public var signature: String?

    public init(
        style: DictationStyle = .polished,
        lowercase: Bool = false,
        formatLists: Bool = true,
        spokenPunctuation: Bool = true,
        signature: String? = nil
    ) {
        self.style = style
        self.lowercase = lowercase
        self.formatLists = formatLists
        self.spokenPunctuation = spokenPunctuation
        self.signature = signature
    }
}

/// Deterministic pt-BR and en-US cleanup & style formatter.
public enum DictationStyleFormatter {
    public static func format(
        _ rawText: String,
        options: DictationFormattingOptions,
        language: SupportedLanguage
    ) -> String {
        var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        let sig = options.signature?.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedSig = (sig.map { String($0.prefix(200)) }).flatMap { $0.isEmpty ? nil : $0 }
        if let clampedSig {
            let suffix = "\n" + clampedSig
            if text.hasSuffix(suffix) {
                text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        if options.style != .verbatim {
            if options.spokenPunctuation {
                text = applySpokenPunctuation(text)
            }
            if options.formatLists {
                text = applyListFormatting(text)
            }
            switch options.style {
            case .polished:
                text = applyPolishedStyle(text, language: language)
            case .casual:
                text = applyCasualStyle(text, language: language)
            case .notes:
                text = applyNotesStyle(text)
            case .verbatim:
                break
            }
        }

        if options.lowercase {
            text = text.lowercased()
        }

        if let clampedSig {
            let trimmedEnd = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedEnd.hasSuffix(clampedSig) {
                text = trimmedEnd + "\n" + clampedSig
            }
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Spoken Punctuation (PT-BR & EN-US)

    private static func compileRegex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern)
    }

    private static let spokenPunctuationRules: [(regex: NSRegularExpression, template: String)] = {
        let specs: [(pattern: String, symbol: String)] = [
            (#"(?i)\bnovo parágrafo\b"#, "\n\n"),
            (#"(?i)\bnew paragraph\b"#, "\n\n"),
            (#"(?i)\bnova linha\b"#, "\n"),
            (#"(?i)\bnew line\b"#, "\n"),
            (#"(?i)\bponto de interrogação\b"#, "?"),
            (#"(?i)\bquestion mark\b"#, "?"),
            (#"(?i)\bponto de exclamação\b"#, "!"),
            (#"(?i)\bexclamation mark\b"#, "!"),
            (#"(?i)\bexclamation point\b"#, "!"),
            (#"(?i)\bponto e vírgula\b"#, ";"),
            (#"(?i)\bsemicolon\b"#, ";"),
            (#"(?i)\bdois pontos\b"#, ":"),
            (#"(?i)\bcolon\b"#, ":"),
            (#"(?i)\bponto final\b"#, "."),
            (#"(?i)\bfull stop\b"#, "."),
            (#"(?i)\bperiod\b"#, "."),
            (#"(?i)\binterrogação\b"#, "?"),
            (#"(?i)\bexclamação\b"#, "!"),
            (#"(?i)\bvírgula\b"#, ","),
            (#"(?i)\bcomma\b"#, ","),
        ]
        return specs.compactMap { spec in
            guard let regex = compileRegex(spec.pattern) else { return nil }
            return (regex, NSRegularExpression.escapedTemplate(for: spec.symbol))
        }
    }()

    private static let spacingRules: [(regex: NSRegularExpression, template: String)] = [
        (#"[ \t]+([,.;:!?])"#, "$1"),
        (#"([,.;:!?])([A-Za-zÀ-ÿ0-9])"#, "$1 $2"),
        (#"[ \t]*\n[ \t]*"#, "\n"),
        (#"[ \t]{2,}"#, " "),
    ].compactMap { pattern, template in
        guard let regex = compileRegex(pattern) else { return nil }
        return (regex, template)
    }

    private static let ordinalFirstRegex = compileRegex(#"(?i)(?:^|[.!?]\s+|\s+)(?:first|primeiro|número um|number one)\b[,:\s]+"#)
    private static let ordinalSecondRegex = compileRegex(#"(?i)(?:\s|[.!?]\s+)(?:second|segundo|número dois|number two)\b[,:\s]+"#)
    private static let ordinalThirdRegex = compileRegex(#"(?i)(?:\s|[.!?]\s+)(?:third|terceiro|número três|number three)\b[,:\s]+"#)
    private static let bulletMarkerRegex = compileRegex(#"(?i)(?:^|\s|[.!?]\s+)(?:bullet point|bullet|tópico|marcador)\b[,:\s]+"#)
    private static let hesitationFillerRegex = compileRegex(#"(?i)(?:^|\s)(?:um+|uh+|er+|hmm+|ahn+|tipo assim)(?=[,\s]|$)"#)
    private static let casualOpeningCommaRegex = compileRegex(#"(?i)^(yeah|ok|okay|sim|tá|então),\s+"#)
    private static let englishPronounIRegex = compileRegex(#"(?<=^|\s)i(?=$|['’\s,.!?])"#)

    private static func applySpokenPunctuation(_ input: String) -> String {
        var out = input
        for (regex, template) in spokenPunctuationRules {
            let range = NSRange(out.startIndex..<out.endIndex, in: out)
            out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: template)
        }
        return normalizePunctuationSpacing(out)
    }

    private static func normalizePunctuationSpacing(_ input: String) -> String {
        var out = input
        for (regex, template) in spacingRules {
            let range = NSRange(out.startIndex..<out.endIndex, in: out)
            out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: template)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - List Formatting (with prose guards)

    private static func applyListFormatting(_ input: String) -> String {
        // Guard prose idioms that must remain plain prose.
        let lowered = input.lowercased()
        let proseGuards = ["the first time", "a primeira vez", "second guess", "a new line of", "bullet points"]
        if proseGuards.contains(where: { lowered.contains($0) }) {
            return input
        }

        // Numbered spoken cues ("primeiro ... segundo ..." / "first ... second ...").
        if let numbered = formatOrdinalList(input) {
            return numbered
        }

        // Bulleted spoken cues ("bullet ... bullet ...", "tópico ... tópico ...").
        if let bulleted = formatRepeatedBullets(input) {
            return bulleted
        }

        return input
    }

    private static func formatOrdinalList(_ input: String) -> String? {
        guard let r1 = ordinalFirstRegex,
              let r2 = ordinalSecondRegex else {
            return nil
        }
        let full = NSRange(input.startIndex..<input.endIndex, in: input)
        guard let m1 = r1.firstMatch(in: input, range: full),
              let m1Swift = Range(m1.range, in: input) else {
            return nil
        }
        let afterFirst = NSRange(m1Swift.upperBound..<input.endIndex, in: input)
        guard let m2 = r2.firstMatch(in: input, range: afterFirst),
              let m2Swift = Range(m2.range, in: input) else {
            return nil
        }

        let lead = input[..<m1Swift.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let item1 = cleanListSegment(String(input[m1Swift.upperBound..<m2Swift.lowerBound]))
        var items: [String] = [item1]

        if let r3 = ordinalThirdRegex,
           let m3 = r3.firstMatch(in: input, range: NSRange(m2Swift.upperBound..<input.endIndex, in: input)),
           let m3Swift = Range(m3.range, in: input) {
            items.append(cleanListSegment(String(input[m2Swift.upperBound..<m3Swift.lowerBound])))
            items.append(cleanListSegment(String(input[m3Swift.upperBound...])))
        } else {
            items.append(cleanListSegment(String(input[m2Swift.upperBound...])))
        }

        let valid = items.filter { !$0.isEmpty }
        guard valid.count >= 2 else { return nil }

        let formattedItems = valid.enumerated().map { idx, item in "\(idx + 1). \(capitalizeFirst(item))" }
        if !lead.isEmpty {
            let leadLine = lead.hasSuffix(":") || lead.hasSuffix(".") ? lead : "\(lead):"
            return ([leadLine] + formattedItems).joined(separator: "\n")
        }
        return formattedItems.joined(separator: "\n")
    }

    private static func formatRepeatedBullets(_ input: String) -> String? {
        guard let regex = bulletMarkerRegex else { return nil }
        let full = NSRange(input.startIndex..<input.endIndex, in: input)
        let matches = regex.matches(in: input, range: full)
        guard matches.count >= 2 else { return nil }

        var lines: [String] = []
        if let firstRange = Range(matches[0].range, in: input) {
            let lead = input[..<firstRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !lead.isEmpty {
                lines.append(lead.hasSuffix(":") || lead.hasSuffix(".") ? lead : "\(lead):")
            }
        }

        for i in matches.indices {
            guard let cur = Range(matches[i].range, in: input) else { continue }
            let end = (i + 1 < matches.count)
                ? (Range(matches[i + 1].range, in: input)?.lowerBound ?? input.endIndex)
                : input.endIndex
            let item = cleanListSegment(String(input[cur.upperBound..<end]))
            if !item.isEmpty {
                lines.append("- \(capitalizeFirst(item))")
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static func cleanListSegment(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix(",") || s.hasSuffix(";") {
            s.removeLast()
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    // MARK: - Style Passes

    private static func applyPolishedStyle(_ input: String, language: SupportedLanguage) -> String {
        var text = stripHesitationFillers(input)
        text = normalizeSentenceCasing(text, language: language, capitalizeSentenceStarts: true)
        if !text.isEmpty,
           let last = text.last,
           !".?!:…\n".contains(last),
           !text.contains("\n1.") && !text.contains("\n- ") {
            text.append(".")
        }
        return text
    }

    private static func applyCasualStyle(_ input: String, language: SupportedLanguage) -> String {
        var text = stripHesitationFillers(input)
        text = stripCasualOpeningComma(text)
        text = normalizeSentenceCasing(text, language: language, capitalizeSentenceStarts: false)
        // Drop single-sentence trailing period on casual texting messages; keep ? / !.
        if !text.contains("\n") && text.hasSuffix(".") {
            text.removeLast()
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func applyNotesStyle(_ input: String) -> String {
        let trimmed = stripHesitationFillers(input)
        if trimmed.contains("\n1.") || trimmed.contains("\n- ") || trimmed.hasPrefix("- ") || trimmed.hasPrefix("1. ") {
            return trimmed
        }

        // Convert "Shopping list: eggs, milk and bread" or multi-sentence notes into concise bullets.
        let parts = trimmed
            .components(separatedBy: CharacterSet(charactersIn: "\n;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if parts.count >= 2 {
            return parts.map { part in
                let stripped = part.hasSuffix(".") ? String(part.dropLast()) : part
                return "- \(capitalizeFirst(stripped))"
            }.joined(separator: "\n")
        }

        let single = trimmed.hasSuffix(".") ? String(trimmed.dropLast()) : trimmed
        return "- \(capitalizeFirst(single))"
    }

    private static func stripHesitationFillers(_ input: String) -> String {
        var out = input
        if let regex = hesitationFillerRegex {
            let range = NSRange(out.startIndex..<out.endIndex, in: out)
            out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: "")
        }
        return normalizePunctuationSpacing(out)
    }

    private static func stripCasualOpeningComma(_ input: String) -> String {
        guard let regex = casualOpeningCommaRegex else {
            return input
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: "$1 ")
    }

    private static func normalizeSentenceCasing(
        _ input: String,
        language: SupportedLanguage,
        capitalizeSentenceStarts: Bool
    ) -> String {
        var out = input
        if language == .en, let iRegex = englishPronounIRegex {
            let r = NSRange(out.startIndex..<out.endIndex, in: out)
            out = iRegex.stringByReplacingMatches(in: out, range: r, withTemplate: capitalizeSentenceStarts ? "I" : "i")
        }

        let lines = out.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let s = String(line)
            guard let firstChar = s.first else { return s }
            if capitalizeSentenceStarts {
                return firstChar.uppercased() + s.dropFirst()
            } else {
                // Keep acronyms ("API") or inner-caps ("iPhone") untouched in Casual mode.
                let firstWord = String(s.prefix(while: { !$0.isWhitespace }))
                let hasInnerUpper = firstWord.dropFirst().contains(where: { $0.isUppercase })
                if hasInnerUpper { return s }
                return firstChar.lowercased() + s.dropFirst()
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func capitalizeFirst(_ input: String) -> String {
        guard let first = input.first else { return input }
        return first.uppercased() + input.dropFirst()
    }
}

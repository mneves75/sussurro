import Foundation
import SussurroCore

struct VocabularyReview {
    let replacementTarget: String?
    private(set) var additions = [String]()
    private(set) var conflicts = [String]()
    private(set) var duplicates = 0
    private(set) var skipped = 0

    init(lines: String, existing: [String], rules: [ReplacementRule]) {
        let terms = lines.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let valid = terms.filter(Self.valid)
        skipped = terms.count - valid.count
        let known = Dictionary(grouping: existing, by: Self.key)
        let groups = Dictionary(grouping: valid, by: Self.key)
        let enabled = Dictionary(grouping: rules.filter(\.isEnabled)) { Self.key($0.find) }
        var seen = Set<String>()
        for term in valid {
            let key = Self.key(term)
            guard seen.insert(term).inserted else {
                duplicates += 1
                continue
            }
            if let other = (known[key] ?? groups[key])?.first(where: { $0 != term }) {
                conflicts.append("\(term) ↔ \(other)")
            } else if let rule = enabled[key]?.first(where: { $0.replace != term }) {
                conflicts.append("\(term) → \(rule.replace)")
            } else if known[key]?.contains(term) == true {
                duplicates += 1
            } else {
                additions.append(term)
            }
        }
        // An exact saved spelling can still be the target of a new rule.
        replacementTarget = terms.count == 1 && conflicts.isEmpty ? valid.first : nil
    }

    static func isEligible(_ heard: String, in raw: String, rules: [ReplacementRule]) -> Bool {
        guard !heard.isEmpty, heard.count <= 100,
              !rules.contains(where: { $0.isEnabled && key($0.find) == key(heard) }) else { return false }
        let rule = ReplacementRule(find: heard, replace: "")
        return ReplacementDictionary.apply(raw, rules: [rule]) != raw
    }

    private static func key(_ term: String) -> String {
        term.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func valid(_ term: String) -> Bool {
        !term.isEmpty && term.count <= 100 && term.contains(where: \.isLetter)
            && term.allSatisfy { $0.isLetter || $0.isNumber || "-'’.".contains($0) }
            && ProtectedSpanScanner.protectedRanges(in: term).isEmpty
    }
}

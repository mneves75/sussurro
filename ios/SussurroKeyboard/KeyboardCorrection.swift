import SussurroCore
import UIKit

/// Single lazily-allocated `UITextChecker` reused across keystrokes and evicted on memory warning.
@MainActor
final class SharedUITextCheckerBox {
    static let shared = SharedUITextCheckerBox()
    private static let healthProbeWord = "qzxjvkq"

    private var checker: UITextChecker?
    private var localeHealth: [String: Bool] = [:]
    private(set) var isWarmed = false

    func warmUp() {
        _ = ensureChecker()
    }

    func handleMemoryWarning() {
        checker = nil
        localeHealth.removeAll()
        isWarmed = false
    }

    func isWordValid(_ word: String, language: String) -> Bool {
        if word == Self.healthProbeWord, let cached = localeHealth[language] {
            return cached
        }
        let length = (word as NSString).length
        guard length > 0 else { return false }
        let misspelled = ensureChecker().rangeOfMisspelledWord(
            in: word,
            range: NSRange(location: 0, length: length),
            startingAt: 0,
            wrap: false,
            language: language
        )
        let valid = misspelled.location == NSNotFound
        if word == Self.healthProbeWord {
            localeHealth[language] = valid
        }
        return valid
    }

    func guesses(forWord word: String, language: String) -> [String] {
        let length = (word as NSString).length
        guard length > 0 else { return [] }
        return ensureChecker().guesses(
            forWordRange: NSRange(location: 0, length: length),
            in: word,
            language: language
        ) ?? []
    }

    func completions(forPartialWord partial: String, language: String) -> [String] {
        let length = (partial as NSString).length
        guard length > 0 else { return [] }
        return ensureChecker().completions(
            forPartialWordRange: NSRange(location: 0, length: length),
            in: partial,
            language: language
        ) ?? []
    }

    private func ensureChecker() -> UITextChecker {
        if let checker {
            return checker
        }
        let created = UITextChecker()
        checker = created
        isWarmed = true
        return created
    }
}

/// Value-type `UITextChecker` bridge backed by `SharedUITextCheckerBox` (no unchecked sendability escape hatch).
/// Precondition: only call synchronously from `@MainActor` code.
struct UITextCheckerBridge: KeyboardSpellChecking {
    func isWordValid(_ word: String, language: String) -> Bool {
        MainActor.assumeIsolated {
            SharedUITextCheckerBox.shared.isWordValid(word, language: language)
        }
    }

    func guesses(forWord word: String, language: String) -> [String] {
        MainActor.assumeIsolated {
            SharedUITextCheckerBox.shared.guesses(forWord: word, language: language)
        }
    }

    func completions(forPartialWord partial: String, language: String) -> [String] {
        MainActor.assumeIsolated {
            SharedUITextCheckerBox.shared.completions(forPartialWord: partial, language: language)
        }
    }
}

extension KeyboardDocumentSnapshot {
    var cursorInsideWord: Bool {
        guard let next = afterInputHead.first else { return false }
        return next.isLetter || next.isNumber || next == "_" || next == "-" || next == "'" || next == "’"
    }
}

extension KeyboardSuggestion {
    @MainActor
    func commit(token: String, boundary: String, target: KeyboardDocumentSnapshot,
                current: KeyboardDocumentSnapshot, before: String?, input: any UIKeyInput) -> PendingKeyboardCorrection? {
        guard willAutoReplace, !token.isEmpty, token != replacement,
              target == current, current.selectedText.isEmpty, !current.cursorInsideWord,
              current.beforeInputTail.hasSuffix(token), let before, before.hasSuffix(token) else { return nil }
        for _ in token { input.deleteBackward() }
        input.insertText(replacement + boundary)
        return PendingKeyboardCorrection(
            edit: LastAutocorrection(originalWord: token, correctedWord: replacement, trailingText: boundary),
            original: target,
            expected: KeyboardDocumentSnapshot(documentID: target.documentID,
                beforeInput: String(before.dropLast(token.count)) + replacement + boundary,
                selectedText: nil, afterInput: target.afterInputHead)
        )
    }
}

struct PendingKeyboardCorrection {
    let edit: LastAutocorrection
    let original: KeyboardDocumentSnapshot
    let expected: KeyboardDocumentSnapshot

    func canRevert(at current: KeyboardDocumentSnapshot, before: String?) -> Bool {
        expected.documentID != nil && current == expected && before?.hasSuffix(edit.correctedWord + edit.trailingText) == true
    }

    @MainActor
    func revert(at current: KeyboardDocumentSnapshot, before: String?, keepBoundary: Bool, input: any UIKeyInput) -> Bool {
        guard canRevert(at: current, before: before) else { return false }
        for _ in edit.correctedWord + edit.trailingText { input.deleteBackward() }
        input.insertText(keepBoundary ? edit.originalWord + edit.trailingText : edit.originalWord)
        return true
    }
}

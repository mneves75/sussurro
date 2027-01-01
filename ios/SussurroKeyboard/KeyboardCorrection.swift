import SussurroCore
import Synchronization
import UIKit

/// Single lazily-allocated `UITextChecker` reused across keystrokes and evicted on memory warning.
@MainActor
final class SharedUITextCheckerBox {
    static let shared = SharedUITextCheckerBox()

    private struct CacheKey: Hashable {
        let language: String
        let word: String
    }

    private var checker: UITextChecker?
    /// Bounded memos so repeated context/prefix/pause→boundary queries never re-cross `UITextChecker`.
    private var validityCache: [CacheKey: Bool] = [:]
    private var guessesCache: [CacheKey: [String]] = [:]
    private var completionsCache: [CacheKey: [String]] = [:]
    private static let maxCachedValidities = 4_096
    private static let maxCachedLists = 256
    /// Dictionaries that rejected the probe word. A missing one may still load, so keep asking about it.
    private var loadedLanguages: Set<String> = []
    private(set) var isWarmed = false

    /// iOS loads its current dictionaries shortly after the first question, so ask before the first keystroke.
    func warmUp() {
        for language in [KeyboardAutocorrectEngine.ptBRLocale, KeyboardAutocorrectEngine.enUSLocale] {
            _ = isWordValid(KeyboardAutocorrectEngine.healthProbeWord, language: language)
        }
    }

    func handleMemoryWarning() {
        checker = nil
        validityCache.removeAll()
        guessesCache.removeAll()
        completionsCache.removeAll()
        loadedLanguages.removeAll()
        isWarmed = false
    }

    func isWordValid(_ word: String, language: String) -> Bool {
        let isProbe = word == KeyboardAutocorrectEngine.healthProbeWord
        if isProbe, loadedLanguages.contains(language) { return false }
        let cacheKey = CacheKey(language: language, word: word)
        if !isProbe, let cached = validityCache[cacheKey] { return cached }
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
        if isProbe {
            if !valid { loadedLanguages.insert(language) }
        } else if loadedLanguages.contains(language) {
            if validityCache.count >= Self.maxCachedValidities {
                // Evict half instead of wiping the warm working set.
                for key in validityCache.keys.prefix(Self.maxCachedValidities / 2) {
                    validityCache.removeValue(forKey: key)
                }
            }
            validityCache[cacheKey] = valid
        }
        return valid
    }

    func completions(forPartialWord word: String, language: String) -> [String] {
        let length = (word as NSString).length
        guard length > 0 else { return [] }
        let key = CacheKey(language: language, word: word)
        if let cached = completionsCache[key] { return cached }
        let result = ensureChecker().completions(
            forPartialWordRange: NSRange(location: 0, length: length),
            in: word,
            language: language
        ) ?? []
        guard loadedLanguages.contains(language), !result.isEmpty else { return result }
        if completionsCache.count >= Self.maxCachedLists { completionsCache.removeAll(keepingCapacity: true) }
        completionsCache[key] = result
        return result
    }

    func guesses(forWord word: String, language: String) -> [String] {
        let length = (word as NSString).length
        guard length > 0 else { return [] }
        let key = CacheKey(language: language, word: word)
        if let cached = guessesCache[key] { return cached }
        let result = ensureChecker().guesses(
            forWordRange: NSRange(location: 0, length: length),
            in: word,
            language: language
        ) ?? []
        guard loadedLanguages.contains(language), !result.isEmpty else { return result }
        if guessesCache.count >= Self.maxCachedLists { guessesCache.removeAll(keepingCapacity: true) }
        guessesCache[key] = result
        return result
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

    func completions(forPartialWord word: String, language: String) -> [String] {
        MainActor.assumeIsolated {
            SharedUITextCheckerBox.shared.completions(forPartialWord: word, language: language)
        }
    }
}

/// Defer slow system requests while typing. A boundary needs guesses for an
/// unresolved correction, but never a list of tap-only completions.
final class QuickSpelling: KeyboardSpellChecking {
    private let system: any KeyboardSpellChecking
    private let allowGuesses: Bool
    private let skipped = Mutex((guesses: false, completions: false))
    var skippedGuesses: Bool { skipped.withLock { $0.guesses } }
    var needsFollowUp: Bool { skipped.withLock { $0.guesses || $0.completions } }
    var defersDeepSystemProbes: Bool { !allowGuesses }

    init(_ system: any KeyboardSpellChecking, allowGuesses: Bool) {
        self.system = system
        self.allowGuesses = allowGuesses
    }

    func noteDeferredLookup() {
        skipped.withLock { $0.guesses = true }
    }

    func isWordValid(_ word: String, language: String) -> Bool {
        system.isWordValid(word, language: language)
    }

    func guesses(forWord word: String, language: String) -> [String] {
        if allowGuesses { return system.guesses(forWord: word, language: language) }
        skipped.withLock { $0.guesses = true }
        return []
    }

    func completions(forPartialWord word: String, language: String) -> [String] {
        skipped.withLock { $0.completions = true }
        return []
    }
}

extension KeyboardDocumentSnapshot {
    var cursorInsideWord: Bool {
        guard let next = afterInputHead.first else { return false }
        return next.isLetter || next.isNumber || next == "_" || next == "-" || next == "'" || next == "’"
    }
}

extension UIKeyInput {
    /// Turns `old`, which ends at the cursor, into `new`. Only the letters after their common start are edited: a full web field
    /// may refuse the insertion without telling the keyboard, and a slow one lets the next key overtake a long edit.
    @MainActor func replace(_ old: String, with new: String) {
        let kept = zip(old, new).prefix { $0 == $1 }.count
        for _ in old.dropFirst(kept) { deleteBackward() }
        if new.count > kept { insertText(String(new.dropFirst(kept))) }
    }
}

extension KeyboardSuggestion {
    @MainActor
    func commit(token: String, boundary: String, target: KeyboardDocumentSnapshot,
                current: KeyboardDocumentSnapshot, before: String?, input: any UIKeyInput) -> PendingKeyboardCorrection? {
        guard willAutoReplace, !token.isEmpty, token != replacement,
              target.documentID != nil, target == current, current.selectedText.isEmpty, !current.cursorInsideWord,
              current.beforeInputTail.hasSuffix(token), let before, before.hasSuffix(token) else { return nil }
        input.replace(token, with: replacement)
        // A full field may accept the word but refuse the extra space. Keep both edits in this turn.
        if !boundary.isEmpty { input.insertText(boundary) }
        return PendingKeyboardCorrection(
            edit: LastAutocorrection(originalWord: token, correctedWord: replacement, trailingText: boundary),
            expected: KeyboardDocumentSnapshot(documentID: target.documentID,
                beforeInput: String(before.dropLast(token.count)) + replacement + boundary,
                selectedText: nil, afterInput: target.afterInputHead)
        )
    }
}

/// The word of the last swipe, while the strip offers its other readings.
struct SwipedWord {
    let expected: KeyboardDocumentSnapshot
    let inserted: String
    let choices: [KeyboardSuggestion]
}

struct PendingKeyboardCorrection {
    let edit: LastAutocorrection
    let expected: KeyboardDocumentSnapshot

    func canRevert(at current: KeyboardDocumentSnapshot, before: String?) -> Bool {
        expected.documentID != nil && current == expected && before?.hasSuffix(edit.correctedWord + edit.trailingText) == true
    }

    @MainActor
    func revert(at current: KeyboardDocumentSnapshot, before: String?, keepBoundary: Bool, input: any UIKeyInput) -> Bool {
        guard canRevert(at: current, before: before) else { return false }
        input.replace(edit.correctedWord + edit.trailingText,
                      with: keepBoundary ? edit.originalWord + edit.trailingText : edit.originalWord)
        return true
    }
}

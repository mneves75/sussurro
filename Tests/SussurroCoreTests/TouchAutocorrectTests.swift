import CoreGraphics
import Foundation
@testable import SussurroCore
import Testing

@Suite("Touch autocorrect and negative learning")
struct TouchAutocorrectTests {
    private static let lexicon = KeyboardLexicon(
        portuguese: Data(shipped("Lexicon-pt_br").utf8),
        english: Data(shipped("Lexicon-en").utf8)
    )

    private static func shipped(_ name: String) -> String {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return (try? String(contentsOf: root.appending(path: "ios/SussurroKeyboard/\(name).txt"), encoding: .utf8)) ?? ""
    }

    /// Standard QWERTY centers in key-pitch units (same geometry as `TypingDistance`).
    private static let geometry: TouchGeometry = {
        var centers: [Character: CGPoint] = [:]
        for (y, (row, offset)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.35), ("zxcvbnm", 0.85)].enumerated() {
            for (x, letter) in row.enumerated() {
                centers[letter] = CGPoint(x: Double(x) + offset, y: Double(y))
            }
        }
        return TouchGeometry(centers: centers, origin: .zero, pitch: CGSize(width: 1, height: 1))
    }()

    /// Builds a trace from `(intended, hitKey)` pairs: each tap lands slightly closer to `hitKey` than to
    /// the intended key (0.55 pitch from the intended key's center), so the key plane writes `hitKey`.
    private static func borderTrace(_ steps: [(intended: Character, hit: Character)]) -> TouchTrace {
        var letters: [Character] = []
        var points: [CGPoint] = []
        for step in steps {
            let c = geometry.centers[step.intended]!
            let h = geometry.centers[step.hit]!
            letters.append(step.hit)
            points.append(CGPoint(x: 0.45 * c.x + 0.55 * h.x, y: 0.45 * c.y + 0.55 * h.y))
        }
        return TouchTrace(letters: letters, points: points, centers: geometry.centers)
    }

    private static func centerTrace(_ word: String) -> TouchTrace {
        TouchTrace(letters: Array(word.lowercased()),
                   points: word.lowercased().map { geometry.centers[$0]! },
                   centers: geometry.centers)
    }

    /// Only `valid` count as dictionary words; the engine's health probe is rejected so dictionaries count as loaded.
    private struct NarrowChecker: KeyboardSpellChecking {
        var valid: Set<String> = []
        var guessesByWord: [String: [String]] = [:]
        var completionsByWord: [String: [String]] = [:]

        func isWordValid(_ word: String, language: String) -> Bool {
            let lower = word.lowercased()
            return lower != KeyboardAutocorrectEngine.healthProbeWord && valid.contains(lower)
        }

        func guesses(forWord word: String, language: String) -> [String] {
            guessesByWord[word.lowercased()] ?? []
        }

        func completions(forPartialWord word: String, language: String) -> [String] {
            completionsByWord[word.lowercased()] ?? []
        }
    }

    @Test func touchTraceSelfValidatesAgainstCurrentToken() {
        let trace = Self.borderTrace([("m", "n"), ("u", "i"), ("n", "n"), ("d", "d"), ("o", "o")])
        #expect(trace.points(for: "nindo")?.count == 5)
        #expect(trace.points(for: "NINDO")?.count == 5)
        #expect(trace.points(for: "mundo") == nil, "A pasted or externally changed word must not reuse taps")
        #expect(trace.points(for: "nin") == nil)
        let accented = TouchTrace(letters: ["v", "o", "ç", "e"], points: [.zero, .zero, .zero, .zero], centers: Self.geometry.centers)
        #expect(accented.points(for: "voçe") == nil, "Accented tokens outside ASCII tap letters use the classic path")
    }

    @Test func touchBeamFixesTwoAndThreeSubstitutionSlipsWithoutGuesses() {
        let checker = NarrowChecker()
        var engine = KeyboardAutocorrectEngine()

        // Two substitutions: m->n and u->i (adjacent keys), typed string is "nindo".
        let nindo = Self.borderTrace([("m", "n"), ("u", "i"), ("n", "n"), ("d", "d"), ("o", "o")])
        let legacy = engine.suggestions(contextBefore: "nindo", primaryLanguage: .pt, checker: checker,
                                       learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                       lexicon: Self.lexicon)
        #expect(legacy.first(where: \.willAutoReplace)?.replacement != "mundo",
                "Precondition: 2-substitution slips are outside classic 1-slip neighbors")

        let touch = engine.suggestions(contextBefore: "nindo", primaryLanguage: .pt, checker: checker,
                                      learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                      lexicon: Self.lexicon, touchTrace: nindo)
        #expect(touch.first(where: \.willAutoReplace)?.replacement == "mundo",
                "Touch beam should decode border taps near m and u as mundo")

        // Three substitutions inside "teclado": t->y, e->r, c->x -> typed "yrxlado".
        let yrxlado = Self.borderTrace([("t", "y"), ("e", "r"), ("c", "x"), ("l", "l"), ("a", "a"), ("d", "d"), ("o", "o")])
        let three = engine.suggestions(contextBefore: "yrxlado", primaryLanguage: .pt, checker: checker,
                                      learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                      lexicon: Self.lexicon, touchTrace: yrxlado)
        #expect(three.first(where: \.willAutoReplace)?.replacement == "teclado")
    }

    @Test func touchBeamLeavesDeadCenterNamesAndUnknownWordsStanding() {
        var checker = NarrowChecker(guessesByWord: ["fadil": ["fazer", "facil"], "karima": ["carima", "karim"],
                                                   "jannis": ["jardins", "ganha"]])
        checker.valid = []
        var engine = KeyboardAutocorrectEngine()
        for name in ["fadil", "karima", "jannis"] {
            let trace = Self.centerTrace(name)
            let slots = engine.suggestions(contextBefore: name, primaryLanguage: .pt, checker: checker,
                                          learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                          lexicon: Self.lexicon, touchTrace: trace)
            #expect(slots.allSatisfy { !$0.willAutoReplace },
                    "Dead-center taps on unknown '\(name)' must never auto-rewrite, got \(slots.map(\.replacement))")
        }
    }

    @Test func touchBeamDoesNotUseCoordinatesWhenHostTextDiffersFromTrace() {
        var engine = KeyboardAutocorrectEngine()
        let checker = NarrowChecker()
        let trace = Self.borderTrace([("m", "n"), ("u", "i"), ("n", "n"), ("d", "d"), ("o", "o")])
        // Host text is different from the traced letters (cursor moved / paste happened): trace must be ignored.
        let slots = engine.suggestions(contextBefore: "ola casss", primaryLanguage: .pt, checker: checker,
                                      learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                      lexicon: Self.lexicon, touchTrace: trace)
        #expect(slots.first(where: \.willAutoReplace)?.replacement != "mundo")
    }

    @MainActor @Test func repeatedRejectionsPersistWithAppleStyleDecayAndClearAll() throws {
        let suite = "sussurro-tests.rejections.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let store = LearnedWordsStore(suiteName: suite)
        store.recordCorrectionRejection(typed: "Regio", correction: "Régio", at: t0)
        #expect(store.rejectedPairs(at: t0.addingTimeInterval(3600)).isEmpty,
                "A single revert is a soft rejection and must not hard-block across sessions")

        store.recordCorrectionRejection(typed: "regio", correction: "régio", at: t0.addingTimeInterval(3600))
        let t1 = t0.addingTimeInterval(3600)
        let pair = RejectedCorrectionPair(typed: "regio", correction: "régio")
        #expect(store.rejectedPairs(at: t1).contains(pair))
        #expect(LearnedWordsStore(suiteName: suite).rejectedPairs(at: t1).contains(pair),
                "Rejections must persist to a fresh store instance")

        // Apple's decay for hardCount == 1: days < 4^0 = 1 day. After a third rejection (hardCount == 2): days < 4^1 = 4 days.
        #expect(store.rejectedPairs(at: t1.addingTimeInterval(0.9 * 86_400)).contains(pair))
        #expect(!store.rejectedPairs(at: t1.addingTimeInterval(1.1 * 86_400)).contains(pair),
                "First hard rejection should expire after ~1 day without repeats")

        store.recordCorrectionRejection(typed: "regio", correction: "régio", at: t1.addingTimeInterval(2 * 86_400))
        let t2 = t1.addingTimeInterval(2 * 86_400)
        #expect(store.rejectedPairs(at: t2.addingTimeInterval(3.5 * 86_400)).contains(pair),
                "Second hard rejection should extend decay window to ~4 days")

        store.clearAll()
        #expect(store.rejectedPairs(at: t2).isEmpty)
        #expect(LearnedWordsStore(suiteName: suite).rejectedPairs(at: t2).isEmpty,
                "Clearing learned words in Settings must clear stored rejections too")
    }

    @Test func engineHonorsRejectedPairsByKeepingAutoReplaceOffAndStillOffering() {
        let checker = NarrowChecker(guessesByWord: ["regio": ["régio"]])
        var engine = KeyboardAutocorrectEngine()
        let pair = RejectedCorrectionPair(typed: "regio", correction: "régio")

        let plain = engine.suggestions(contextBefore: "regio", primaryLanguage: .pt, checker: checker,
                                      learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                      lexicon: Self.lexicon)
        #expect(plain.first(where: \.willAutoReplace)?.replacement == "régio", "Sanity: pair auto-replaces before rejection")

        let rejected = engine.suggestions(contextBefore: "regio", primaryLanguage: .pt, checker: checker,
                                         learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                         lexicon: Self.lexicon, rejectedCorrections: [pair])
        #expect(rejected.allSatisfy { !$0.willAutoReplace }, "Rejected pair must not auto-replace on Space")
        #expect(rejected.contains { $0.replacement == "régio" }, "Rejected pair stays available as a tappable suggestion")
    }

    @Test func iosCompletionsFillStripWithoutAutoReplacingAndRespectExclusions() {
        let vulgar = Self.lexiconExcludesFirstVulgarWord()
        let checker = NarrowChecker(completionsByWord: ["zztrans": ["transcrição", "transcrito", vulgar]])
        var engine = KeyboardAutocorrectEngine()
        let slots = engine.suggestions(contextBefore: "zztrans", primaryLanguage: .pt, checker: checker,
                                      learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                      lexicon: Self.lexicon)
        #expect(slots.contains { $0.replacement == "transcrito" && !$0.willAutoReplace },
                "iOS completions should fill a free strip slot without auto-replacing")
        #expect(!slots.map(\.replacement).contains(vulgar), "Never offer hidden/vulgar words even from system completions")
    }

    private static func lexiconExcludesFirstVulgarWord() -> String {
        // Known hidden vulgar form from Lexicon's octave f / exclusion tests.
        "caralho"
    }

    @Test func touchEvidenceKeepsMissingEndingAndAccentCapitalization() {
        let checker = NarrowChecker(valid: ["você", "amanhã"])
        var engine = KeyboardAutocorrectEngine()
        let mensage = engine.suggestions(contextBefore: "mensage", primaryLanguage: .pt, checker: checker,
                                        learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                        lexicon: Self.lexicon, touchTrace: Self.centerTrace("mensage"))
        #expect(mensage.first(where: \.willAutoReplace)?.replacement == "mensagem",
                "Valid touch trace must not block listed single-missing-letter ending: \(mensage.map(\.replacement))")

        let woul = engine.suggestions(contextBefore: "woul", primaryLanguage: .en, checker: checker,
                                     learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                     lexicon: Self.lexicon, touchTrace: Self.centerTrace("woul"))
        #expect(woul.first(where: \.willAutoReplace)?.replacement == "would",
                "Valid touch trace must not block listed missing-ending would: \(woul.map(\.replacement))")

        let voce = engine.suggestions(contextBefore: "Voce", primaryLanguage: .pt, checker: checker,
                                     learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                     lexicon: Self.lexicon)
        #expect(voce.contains { $0.replacement == "Você" }, "Você keeps initial capital: \(voce.map(\.replacement))")
        #expect(!voce.contains { $0.replacement == "você" }, "Lowercase você not offered for capitalized Voce")

        let amanha = engine.suggestions(contextBefore: "Amanha", primaryLanguage: .pt, checker: checker,
                                       learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                       lexicon: Self.lexicon)
        #expect(amanha.contains { $0.replacement == "Amanhã" }, "Amanhã keeps initial capital: \(amanha.map(\.replacement))")
        #expect(!amanha.contains { $0.replacement == "amanhã" }, "Lowercase amanhã not offered for capitalized Amanha")
    }

    @MainActor @Test func rejectionCacheInvalidatesOnReloadAndHasStoredDataTracksBytes() throws {
        let suite = "sussurro.tests.rejections.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = LearnedWordsStore(defaults: defaults)

        store.recordCorrectionRejection(typed: "regio", correction: "régio", at: now)
        #expect(store.rejectedPairs(at: now).isEmpty, "First rejection is soft only")
        store.recordCorrectionRejection(typed: "regio", correction: "régio", at: now)
        #expect(!store.rejectedPairs().isEmpty, "Second rejection promotes hard pair into cache")
        #expect(store.hasStoredData, "Persisted rejection bytes count as stored typing history")

        // Simulate a cross-process removal and reload: cached set must not serve stale entries.
        defaults.removeObject(forKey: LearnedWordsStore.rejectionsKey)
        store.reload()
        #expect(store.rejectedPairs().isEmpty, "reload must invalidate minute cache of rejections")
        #expect(!store.hasStoredData)

        // Undecodable persisted bytes: in-memory set empties, persisted bytes still flag hasStoredData so clearAll can wipe them.
        defaults.set(Data("{not-json".utf8), forKey: LearnedWordsStore.rejectionsKey)
        store.reload()
        #expect(store.rejectedPairs().isEmpty)
        #expect(store.hasStoredData)
        store.clearAll()
        #expect(store.rejectedPairs().isEmpty)
        #expect(!store.hasStoredData)
        #expect(defaults.object(forKey: LearnedWordsStore.rejectionsKey) == nil)
    }

    @MainActor @Test func rejectionByteBudgetErasureAndRestoreExpiryHold() throws {
        let suite = "sussurro.tests.rejections.budget.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let nowDate = Date()
        let now = nowDate.timeIntervalSince1970

        // Synthetic oversized valid dictionary (~>128 KiB serialized) exercises strict multi-step budget loop.
        var big: [String: [String: Any]] = [:]
        for i in 0..<1_500 {
            let t = "p" + String(repeating: "a", count: 50) + "\(i)"
            let c = "c" + String(repeating: "b", count: 50) + "\(i)"
            let key = "\(t.utf8.count):\(t)\(c)"
            big[key] = ["typed": t, "correction": c, "soft": 2, "hard": 1, "lastSoftAt": now, "lastHardAt": now]
        }
        defaults.set(try JSONSerialization.data(withJSONObject: big), forKey: LearnedWordsStore.rejectionsKey)
        let store = LearnedWordsStore(defaults: defaults)
        store.reload(prunePersisted: true)
        let persisted = try #require(defaults.data(forKey: LearnedWordsStore.rejectionsKey))
        #expect(persisted.count <= 128 * 1024, "Serialized rejections exceed 128 KiB budget: \(persisted.count)")

        // Cross-instance visibility and erasure via one shared defaults domain.
        let writer = LearnedWordsStore(defaults: defaults)
        writer.clearAll()
        writer.recordCorrectionRejection(typed: "regio", correction: "régio", at: nowDate)
        writer.recordCorrectionRejection(typed: "regio", correction: "régio", at: nowDate)
        let reader = LearnedWordsStore(defaults: defaults)
        #expect(!reader.rejectedPairs().isEmpty)
        writer.clearAll()
        reader.reload()
        #expect(reader.rejectedPairs().isEmpty, "Second store instance observes erasure after reload")
        #expect(defaults.object(forKey: LearnedWordsStore.rejectionsKey) == nil)

        // Restored device-backup data whose decay window already elapsed stays ignored at read time.
        let t = "regio", c = "régio"
        let staleKey = "\(t.utf8.count):\(t)\(c)"
        let staleObj: [String: Any] = [
            staleKey: ["typed": t, "correction": c, "soft": 2, "hard": 1,
                       "lastSoftAt": now - 5 * 86_400, "lastHardAt": now - 5 * 86_400],
        ]
        defaults.set(try JSONSerialization.data(withJSONObject: staleObj), forKey: LearnedWordsStore.rejectionsKey)
        let restored = LearnedWordsStore(defaults: defaults)
        restored.reload()
        #expect(restored.rejectedPairs(at: Date(timeIntervalSince1970: now)).isEmpty,
                "Restored rejection older than its decay window must never reactivate")
    }

    @Test func nonAsciiUppercaseTokenLowercasesInSuggestions() {
        #expect(KeyboardAutocorrectEngine.fastLower("ÉTÉ") == "été")
        #expect(KeyboardAutocorrectEngine.fastLower("À") == "à")
        #expect(KeyboardAutocorrectEngine.fastLower("CAÇA") == "caça")
        #expect(KeyboardAutocorrectEngine.fastLower("casa") == "casa")
        #expect(KeyboardAutocorrectEngine.fastLower("CASA") == "casa")
    }

    @Test func canonicalEquivalenceHasConsistentSuggestionFilter() {
        #expect(Self.lexicon.allowsSuggestion("cafe\u{301}") == Self.lexicon.allowsSuggestion("caf\u{00E9}"))
        #expect(Self.lexicon.allowsSuggestion("s\u{00E3}o") == Self.lexicon.allowsSuggestion("sa\u{0303}o"))
        #expect(Self.lexicon.allowsSuggestion("nao") == Self.lexicon.allowsSuggestion("nao"))
    }
}

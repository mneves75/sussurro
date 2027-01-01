import CoreGraphics
import Foundation
@testable import SussurroCore
import Synchronization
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

    @Test(arguments: [SupportedLanguage.pt, .en])
    func typedSlipsStillRespectRejectionsAndLongCompletions(_ language: SupportedLanguage) {
        var engine = KeyboardAutocorrectEngine()
        func choices(_ typed: String, rejecting: Set<RejectedCorrectionPair> = []) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: typed, primaryLanguage: language, checker: NarrowChecker(),
                               learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                               lexicon: Self.lexicon, touchTrace: Self.centerTrace(typed), rejectedCorrections: rejecting)
        }
        for (typed, intended) in [("porutgues", "português"), ("tomorow", "tomorrow"),
                                  ("writting", "writing"), ("keyboarf", "keyboard")] {
            #expect(choices(typed).first(where: \.willAutoReplace)?.replacement == intended)
            let rejected = choices(typed, rejecting: [RejectedCorrectionPair(typed: typed, correction: intended)])
            #expect(rejected.contains { $0.replacement == intended })
            #expect(rejected.allSatisfy { !$0.willAutoReplace })
        }
        let partial = choices("transcri")
        #expect(partial.contains { $0.replacement == (language == .pt ? "transcrição" : "transcript") })
        #expect(partial.allSatisfy { !$0.willAutoReplace })
        engine.isAutocorrectEnabled = false
        #expect(choices("tomorow").allSatisfy { !$0.willAutoReplace })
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

    @Test func tracedSystemGuessNeedsDictionaryConfirmation() {
        let lists = KeyboardLexicon(portuguese: Data("m0 mesa\nXf xpto".utf8), english: Data("Xf xyz".utf8))
        var engine = KeyboardAutocorrectEngine()
        func replacement(known: Set<String>) -> String? {
            let checker = NarrowChecker(valid: known, guessesByWord: ["keybaord": ["keyboard"]])
            return engine.suggestions(contextBefore: "keybaord", primaryLanguage: .en, checker: checker,
                                      learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                      lexicon: lists, touchTrace: Self.centerTrace("keybaord"))
                .first(where: \.willAutoReplace)?.replacement
        }
        #expect(replacement(known: ["keyboard"]) == "keyboard")
        #expect(replacement(known: []) == nil)
        #expect(replacement(known: ["keybaord", "keyboard"]) == nil)
    }

    @MainActor @Test func repeatedRejectionsPersistWithAppleStyleDecayAndClearAll() throws {
        let suite = "sussurro-tests.rejections.\(UUID().uuidString)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rej-epoch-" + UUID().uuidString, isDirectory: true)
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        func makeStore() -> LearnedWordsStore {
            LearnedWordsStore(suiteName: suite, namespace: suite, generationDirectory: dir)
        }

        let t0 = Date()
        let store = makeStore()
        store.recordCorrectionRejection(typed: "Regio", correction: "Régio", at: t0)
        #expect(store.rejectedPairs(at: t0.addingTimeInterval(3600)).isEmpty,
                "A single revert is a soft rejection and must not hard-block across sessions")

        store.recordCorrectionRejection(typed: "regio", correction: "régio", at: t0.addingTimeInterval(3600))
        let t1 = t0.addingTimeInterval(3600)
        let pair = RejectedCorrectionPair(typed: "regio", correction: "régio")
        #expect(store.rejectedPairs(at: t1).contains(pair))
        #expect(makeStore().rejectedPairs(at: t1).contains(pair), "Rejections must persist to a fresh store instance")

        #expect(store.rejectedPairs(at: t1.addingTimeInterval(0.9 * 86_400)).contains(pair))
        #expect(!store.rejectedPairs(at: t1.addingTimeInterval(1.1 * 86_400)).contains(pair))

        store.recordCorrectionRejection(typed: "regio", correction: "régio", at: t1.addingTimeInterval(2 * 86_400))
        let t2 = t1.addingTimeInterval(2 * 86_400)
        #expect(store.rejectedPairs(at: t2.addingTimeInterval(3.5 * 86_400)).contains(pair))

        store.clearAll()
        #expect(store.rejectedPairs(at: t2).isEmpty)
        #expect(makeStore().rejectedPairs(at: t2).isEmpty)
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
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rej-epoch-" + UUID().uuidString, isDirectory: true)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let now = Date()
        func makeStore() -> LearnedWordsStore {
            LearnedWordsStore(defaults: defaults, namespace: suite, generationDirectory: dir)
        }
        let store = makeStore()

        store.recordCorrectionRejection(typed: "regio", correction: "régio", at: now)
        #expect(store.rejectedPairs(at: now).isEmpty, "First rejection is soft only")
        store.recordCorrectionRejection(typed: "regio", correction: "régio", at: now)
        #expect(!store.rejectedPairs().isEmpty, "Second rejection promotes hard pair into cache")
        #expect(store.hasStoredData, "Persisted rejection bytes count as stored typing history")

        defaults.removeObject(forKey: LearnedWordsStore.rejectionsKey)
        store.reload()
        #expect(store.rejectedPairs().isEmpty, "reload must invalidate minute cache of rejections")
        #expect(!store.hasStoredData)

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
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rej-epoch-" + UUID().uuidString, isDirectory: true)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let nowDate = Date()
        let now = nowDate.timeIntervalSince1970
        func makeStore() -> LearnedWordsStore {
            LearnedWordsStore(defaults: defaults, namespace: suite, generationDirectory: dir)
        }
        func writeEnvelope(_ entries: [String: [String: Any]]) throws {
            let seed = makeStore()
            seed.recordCorrectionRejection(typed: "sementepalavra", correction: "semente")
            let seedData = try #require(defaults.data(forKey: LearnedWordsStore.rejectionsKey))
            var obj = try #require(try JSONSerialization.jsonObject(with: seedData) as? [String: Any])
            obj["entries"] = entries
            defaults.set(try JSONSerialization.data(withJSONObject: obj), forKey: LearnedWordsStore.rejectionsKey)
        }

        var big: [String: [String: Any]] = [:]
        for i in 0..<1_500 {
            let t = "p" + String(repeating: "a", count: 50) + "\(i)"
            let c = "c" + String(repeating: "b", count: 50) + "\(i)"
            let key = "\(t.utf8.count):\(t)\(c)"
            big[key] = ["typed": t, "correction": c, "soft": 2, "hard": 1, "lastSoftAt": now, "lastHardAt": now]
        }
        try writeEnvelope(big)
        let store = makeStore()
        store.reload(prunePersisted: true)
        let persisted = try #require(defaults.data(forKey: LearnedWordsStore.rejectionsKey))
        #expect(persisted.count <= 128 * 1024, "Serialized rejections exceed 128 KiB budget: \(persisted.count)")

        let writer = makeStore()
        writer.clearAll()
        writer.recordCorrectionRejection(typed: "regio", correction: "régio", at: nowDate)
        writer.recordCorrectionRejection(typed: "regio", correction: "régio", at: nowDate)
        let reader = makeStore()
        #expect(!reader.rejectedPairs().isEmpty)
        writer.clearAll()
        reader.reload()
        #expect(reader.rejectedPairs().isEmpty, "Second store instance observes erasure after reload")
        #expect(defaults.object(forKey: LearnedWordsStore.rejectionsKey) == nil)

        let t = "regio", c = "régio"
        let staleKey = "\(t.utf8.count):\(t)\(c)"
        let staleObj: [String: [String: Any]] = [
            staleKey: ["typed": t, "correction": c, "soft": 2, "hard": 1,
                       "lastSoftAt": now - 5 * 86_400, "lastHardAt": now - 5 * 86_400],
        ]
        try writeEnvelope(staleObj)
        let restored = makeStore()
        restored.reload()
        #expect(restored.rejectedPairs(at: Date(timeIntervalSince1970: now)).isEmpty)
    }

    @Test func nonAsciiUppercaseTokenLowercasesInSuggestions() {
        #expect(KeyboardAutocorrectEngine.fastLower("ÉTÉ") == "été")
        #expect(KeyboardAutocorrectEngine.fastLower("À") == "à")
        #expect(KeyboardAutocorrectEngine.fastLower("CAÇA") == "caça")
        #expect(KeyboardAutocorrectEngine.fastLower("casa") == "casa")
        #expect(KeyboardAutocorrectEngine.fastLower("CASA") == "casa")
    }

    @MainActor @Test func clearInvalidatesLearnedAndPendingWordsAcrossWritersAndRestores() throws {
        let suite = "sussurro.tests.vocabulary.\(UUID().uuidString)"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        func open(_ folder: String = "original") -> LearnedWordsStore {
            LearnedWordsStore(defaults: defaults, namespace: suite, generationDirectory: root.appendingPathComponent(folder))
        }
        let host = open()
        host.learnExplicitly("SyntheticVocabulary")
        host.recordStandingWord("syntheticpending", sessionID: 1)
        let backup = try #require(defaults.persistentDomain(forName: suite))
        let keyboard = open()
        let observer = open()
        #expect(keyboard.contains("SyntheticVocabulary"))
        #expect(keyboard.pendingCount == 1)
        let blocked = root.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        open("blocked").learnExplicitly("CannotSave")
        #expect(open().allWords() == ["SyntheticVocabulary"])
        #expect(open().pendingCount == 1)
        host.clearAll()
        #expect(!observer.contains("SyntheticVocabulary"))
        #expect(observer.count == 0)
        #expect(observer.pendingCount == 0)
        keyboard.learnExplicitly("AfterClear")
        #expect(open().allWords() == ["AfterClear"])
        #expect(open().pendingCount == 0)
        defaults.setPersistentDomain(backup, forName: suite)
        for restored in [open(), open("freshDevice")] {
            #expect(restored.allWords().isEmpty)
            #expect(restored.pendingCount == 0)
            #expect(restored.hasStoredData)
        }
    }

    @MainActor @Test func erasedBackupSnapshotNeverReactivatesAndStaleWriterCannotRevive() throws {
        let suite = "sussurro.tests.rejections.gen.\(UUID().uuidString)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rej-epoch-" + UUID().uuidString, isDirectory: true)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        func makeStore() -> LearnedWordsStore {
            LearnedWordsStore(defaults: defaults, namespace: suite, generationDirectory: dir)
        }
        let storeA = makeStore()
        let now = Date()

        storeA.recordCorrectionRejection(typed: "regio", correction: "régio", at: now)
        storeA.recordCorrectionRejection(typed: "regio", correction: "régio", at: now)
        // Create storeB AFTER storeA persists so its cache genuinely holds the learned pair.
        let storeB = makeStore()
        #expect(!storeB.rejectedPairs().isEmpty)
        let preEraseBackupSnapshot = try #require(defaults.data(forKey: LearnedWordsStore.rejectionsKey))
        let erasedPair = RejectedCorrectionPair(typed: "regio", correction: "régio")

        storeA.clearAll()
        #expect(storeB.rejectedPairs().isEmpty, "Active store instance must not serve erased pairs on next read without reload")

        storeB.recordCorrectionRejection(typed: "novoterm", correction: "novo termo", at: now)
        storeB.recordCorrectionRejection(typed: "novoterm", correction: "novo termo", at: now)
        let cPairs = makeStore().rejectedPairs()
        #expect(!cPairs.contains(erasedPair), "Stale writer must never revive erased rejection pair")
        #expect(cPairs.contains(RejectedCorrectionPair(typed: "novoterm", correction: "novo termo")))

        defaults.set(preEraseBackupSnapshot, forKey: LearnedWordsStore.rejectionsKey)
        let restored = makeStore()
        #expect(restored.rejectedPairs().isEmpty, "Restored pre-erasure backup snapshot must never reactivate rejected pairs")
        #expect(restored.hasStoredData, "Restored bytes still flag hasStoredData so Clear learned can wipe them")
        restored.clearAll()
        #expect(!restored.hasStoredData)

        let keepStore = makeStore()
        keepStore.recordCorrectionRejection(typed: "outro", correction: "outro c", at: now)
        keepStore.recordCorrectionRejection(typed: "outro", correction: "outro c", at: now)
        #expect(makeStore().rejectedPairs().contains(RejectedCorrectionPair(typed: "outro", correction: "outro c")))

        // Storage unavailable (`defaults == nil`) on Clear: epoch rotation still invalidates normal instances sharing the namespace.
        let nilNS = suite
        let normalPeer = LearnedWordsStore(defaults: defaults, namespace: nilNS, generationDirectory: dir)
        normalPeer.recordCorrectionRejection(typed: "persistida", correction: "persistente", at: now)
        normalPeer.recordCorrectionRejection(typed: "persistida", correction: "persistente", at: now)
        let nilPair = RejectedCorrectionPair(typed: "persistida", correction: "persistente")
        #expect(makeStore().rejectedPairs().contains(RejectedCorrectionPair(typed: "outro", correction: "outro c")), "Control: shared defaults intact")
        #expect(normalPeer.rejectedPairs().contains(nilPair), "Control: pair persisted before nil-defaults clear")
        let noDefaults = LearnedWordsStore(defaults: nil, namespace: nilNS, generationDirectory: dir)
        noDefaults.clearAll()
        #expect(noDefaults.rejectedPairs().isEmpty && noDefaults.allWords().isEmpty)
        #expect(normalPeer.rejectedPairs().isEmpty, "nil-defaults clearAll must rotate durable epoch and invalidate normal peers")

        // Fresh-install durability: a token written on first use survives creating a new store instance.
        let first = LearnedWordsStore(defaults: defaults, namespace: "fresh-durability", generationDirectory: dir)
        first.recordCorrectionRejection(typed: "duravel", correction: "durável", at: now)
        first.recordCorrectionRejection(typed: "duravel", correction: "durável", at: now)
        let second = LearnedWordsStore(defaults: defaults, namespace: "fresh-durability", generationDirectory: dir)
        #expect(!second.rejectedPairs().isEmpty, "First-use epoch token must be durable across instances/restarts")
    }

    @MainActor @Test func lockFailureFailsClosedAndFailedEpochRotationStillErases() throws {
        let fm = FileManager.default
        let suite = "sussurro.tests.rejections.failclosed.\(UUID().uuidString)"
        let rootDir = fm.temporaryDirectory.appendingPathComponent("rej-fc-" + UUID().uuidString, isDirectory: true)
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: rootDir)
        }
        try fm.createDirectory(at: rootDir, withIntermediateDirectories: true)
        let defaults = try #require(UserDefaults(suiteName: suite))
        let dirA = rootDir.appendingPathComponent("ok", isDirectory: true)
        func makeA() -> LearnedWordsStore {
            LearnedWordsStore(defaults: defaults, namespace: suite, generationDirectory: dirA)
        }
        let now = Date()
        let storeA = makeA()
        storeA.recordCorrectionRejection(typed: "regio", correction: "régio", at: now)
        storeA.recordCorrectionRejection(typed: "regio", correction: "régio", at: now)
        let oldPair = RejectedCorrectionPair(typed: "regio", correction: "régio")
        #expect(storeA.rejectedPairs().contains(oldPair))
        let snapshot = try #require(defaults.data(forKey: LearnedWordsStore.rejectionsKey))

        // 1) Lock directory path blocked by a regular file: reads fail closed (empty), writes are skipped,
        //    and Clear learned still clears persisted keys and memory.
        let blocker = rootDir.appendingPathComponent("blocked-as-file")
        try Data("file".utf8).write(to: blocker)
        let blockedStore = LearnedWordsStore(defaults: defaults, namespace: "other-ns", generationDirectory: blocker)
        blockedStore.recordCorrectionRejection(typed: "outro", correction: "outro b", at: now)
        #expect(blockedStore.rejectedPairs().isEmpty, "Lock failure must fail closed, never serve stale rejections")
        #expect(defaults.data(forKey: LearnedWordsStore.rejectionsKey) == snapshot, "Lock failure must not write stale data")

        let blockedSameNS = LearnedWordsStore(defaults: defaults, namespace: suite, generationDirectory: blocker)
        #expect(blockedSameNS.rejectedPairs().isEmpty, "Lock failure must not expose unverified persisted rejections")
        #expect(!blockedSameNS.clearAll(), "A failed clear must tell the host to retry")
        #expect(defaults.object(forKey: LearnedWordsStore.rejectionsKey) == nil, "Clear learned removes defaults even when lock fails")
        #expect(blockedSameNS.rejectedPairs().isEmpty)

        // Restore pre-erase envelope, then make epoch file path a non-empty directory so rotation cannot write.
        defaults.set(snapshot, forKey: LearnedWordsStore.rejectionsKey)
        let storeB = makeA()
        #expect(storeB.rejectedPairs().isEmpty, "The next available writer must complete the pending clear")
        storeB.recordCorrectionRejection(typed: "regio", correction: "régio", at: now)
        storeB.recordCorrectionRejection(typed: "regio", correction: "régio", at: now)
        #expect(storeB.rejectedPairs().contains(oldPair))
        let currentSnapshot = try #require(defaults.data(forKey: LearnedWordsStore.rejectionsKey))
        let epochFiles = try fm.contentsOfDirectory(at: dirA, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".json") }
        let epochURL = try #require(epochFiles.first)
        try fm.removeItem(at: epochURL)
        let nested = epochURL.appendingPathComponent("keepdirnonempty")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)

        #expect(!storeB.clearAll())
        #expect(fm.fileExists(atPath: nested.path))
        #expect(storeB.rejectedPairs().isEmpty)
        // Stale writer writes a brand-new pair after failed rotation; erased pair must never revive.
        storeA.recordCorrectionRejection(typed: "novoterm", correction: "novo termo", at: now)
        storeA.recordCorrectionRejection(typed: "novoterm", correction: "novo termo", at: now)
        #expect(!makeA().rejectedPairs().contains(oldPair), "Failed epoch rotation must never reactivate erased pair")
        defaults.set(currentSnapshot, forKey: LearnedWordsStore.rejectionsKey)
        #expect(!makeA().rejectedPairs().contains(oldPair), "Backup restored over failed-rotation state must stay inactive")
    }

    @Test func hostAndKeyboardEntitlementsShareAppGroupContainer() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let group = CohereCoreMLModelStore.appGroupIdentifier
        for rel in ["ios/SussurroIOS/SussurroIOS.entitlements", "ios/SussurroKeyboard/SussurroKeyboard.entitlements"] {
            let url = root.appending(path: rel)
            let data = try Data(contentsOf: url)
            let plist = try #require(try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])
            let groups = try #require(plist["com.apple.security.application-groups"] as? [String])
            #expect(groups.contains(group), "\(rel) must declare shared App Group \(group)")
        }
    }

    @Test func canonicalEquivalenceHasConsistentSuggestionFilter() {
        #expect(Self.lexicon.allowsSuggestion("cafe\u{301}") == Self.lexicon.allowsSuggestion("caf\u{00E9}"))
        #expect(Self.lexicon.allowsSuggestion("s\u{00E3}o") == Self.lexicon.allowsSuggestion("sa\u{0303}o"))
        #expect(Self.lexicon.allowsSuggestion("Bluetooth"))
        for blocked in ["cacetes", "arsed", "pedo", "pedos", "thot", "cuck", "cucks", "hentai", "negroid", "erotica", "kike", "sonofabitch"] {
            #expect(!Self.lexicon.allowsSuggestion(blocked))
        }
    }

    @Test func accentedPortugueseAndShortRealTapSlipsAutoCorrectFluently() {
        let checker = NarrowChecker()
        var engine = KeyboardAutocorrectEngine()
        func auto(_ context: String, primary: SupportedLanguage = .pt, trace: TouchTrace? = nil) -> String? {
            let word = String(context.split(separator: " ").last ?? "")
            let activeTrace = trace ?? Self.centerTrace(word)
            return engine.suggestions(contextBefore: context, primaryLanguage: primary, checker: checker,
                                      learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                      lexicon: Self.lexicon, touchTrace: activeTrace)
                .first(where: \.willAutoReplace)?.replacement
        }
        // Accented 4-7 letter PT-BR neighbor slips must work even with centered real taps.
        for (typed, expected) in [("rapidp", "rápido"), ("tambwm", "também"), ("coracai", "coração"),
                                  ("otimp", "ótimo"), ("vocw", "você"), ("famila", "família"), ("minha famila", "família")] {
            #expect(auto(typed, primary: .pt) == expected, "Typed \(typed)")
        }
        // A later word can make the literal spelling necessary, as in “só esta vez” or “nem da minha”.
        for text in ["só esta", "quase esta", "amanhã esta", "só da", "nem da", "ainda da", "lembro-me da", "stra"] {
            #expect(auto(text) == nil, "Preserve \(text)")
        }
        for text in ["stra", "mes", "apos"] {
            #expect(auto(text, primary: .en) == nil, "Preserve \(text) in English")
        }
        for language in [SupportedLanguage.pt, .en] {
            for phrase in ["tira isso da", "recebi isso da", "tira ela da", "tirou ele da", "tire você da",
                           "saia já da", "nunca da", "e não da"] {
                #expect(auto(phrase, primary: language) == nil, "Keep the preposition in \(phrase)")
            }
            #expect(auto("nao da", primary: language) == "dá")
            #expect(auto("Oi! Não da", primary: language) == "dá")
        }
        // Short English neighbor slip fixes to "and" instead of brand "AMD".
        #expect(auto("you amd", primary: .en) == "and")
        // Unoffered shorthand ("amgs") must never hijack typo "amga".
        let amgaSlots = engine.suggestions(contextBefore: "minha amga", primaryLanguage: .pt, checker: checker,
                                           learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                                           lexicon: Self.lexicon, touchTrace: Self.centerTrace("amga"))
        #expect(!amgaSlots.contains { $0.replacement.lowercased() == "amgs" })
        #expect(amgaSlots.contains { $0.replacement == "amiga" })
        // Centered "fuca" restores rare accent "fuça", while border tap near "i" decodes "fica".
        #expect(auto("fuca", primary: .pt) == "fuça")
        let fucaBorder = Self.borderTrace([("f", "f"), ("i", "u"), ("c", "c"), ("a", "a")])
        #expect(auto("fuca", primary: .pt, trace: fucaBorder) == "fica")

        // Unoffered `?`-marked entries must never leak from learnedWords, contacts (including multi-word), firstAccentedForm or passively collected swipe terms.
        let learnedAmgs = engine.suggestions(contextBefore: "amg", primaryLanguage: .pt, checker: checker,
                                             learnedWords: ["amgs"], personalVocabulary: [], replacementRules: [],
                                             lexiconTerms: ["amgs Silva"], lexicon: Self.lexicon)
        #expect(!learnedAmgs.contains { $0.replacement.lowercased().contains("amgs") })
        let accentedPqe = engine.suggestions(contextBefore: "pqe", primaryLanguage: .pt,
                                             checker: NarrowChecker(valid: ["pqê"]),
                                             learnedWords: [], personalVocabulary: [], replacementRules: [],
                                             lexiconTerms: [], lexicon: Self.lexicon)
        #expect(!accentedPqe.contains { $0.replacement.lowercased() == "pqê" })
        let glide = KeyboardGlideDecoder().words(along: "amgs".compactMap { Self.geometry.centers[$0] },
                                                 centers: Self.geometry.centers, lexicon: Self.lexicon,
                                                 primary: .pt, passive: ["amgs"])
        #expect(!glide.contains { $0.lowercased() == "amgs" })
        let explicit = KeyboardGlideDecoder().words(along: "amgs".compactMap { Self.geometry.centers[$0] },
                                                    centers: Self.geometry.centers, lexicon: Self.lexicon,
                                                    primary: .pt, personal: ["amgs"])
        #expect(explicit.contains { $0.lowercased() == "amgs" })

        // Same-length adjacent transposition ("teh" -> "the") gets transposition spatial cost, not two distant substitutions.
        let tehTaps = "teh".compactMap { Self.geometry.centers[$0] }
        let enRanking = Self.lexicon.ranking(after: ""[...], primary: .en)
        let decoded = Self.lexicon.touchBeamCandidates(taps: tehTaps, token: "teh", ranking: enRanking,
                                                       centers: Self.geometry.centers, parameters: .default)
        let theMatch = decoded.matches.first { $0.word.lowercased() == "the" }
        #expect(theMatch != nil)
        #expect((theMatch?.spatialCost ?? .infinity) < 6.0, "Transposition cost must beat two far substitutions")
    }

    @Test func midWordTypingDefersDeepSystemProbesWhenCheckerRequestsDeferral() {
        final class CountingDeferredChecker: KeyboardSpellChecking {
            private let counts = Mutex((valid: 0, guesses: 0, deferred: 0))
            var guessCalls: Int { counts.withLock { $0.guesses } }
            var deferredNotices: Int { counts.withLock { $0.deferred } }
            var defersDeepSystemProbes: Bool { true }
            func noteDeferredLookup() { counts.withLock { $0.deferred += 1 } }
            func isWordValid(_ word: String, language: String) -> Bool {
                counts.withLock { $0.valid += 1 }
                return false
            }
            func guesses(forWord word: String, language: String) -> [String] {
                counts.withLock { $0.guesses += 1 }
                return ["teclado"]
            }
        }
        var engine = KeyboardAutocorrectEngine()
        let checker = CountingDeferredChecker()
        _ = engine.suggestions(contextBefore: "tecaldo", primaryLanguage: .pt, checker: checker,
                               learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                               lexicon: Self.lexicon)
        #expect(checker.guessCalls == 0, "Mid-word typing must not run synchronous UITextChecker.guesses")
        #expect(checker.deferredNotices > 0, "Deferred probes must notify the controller to schedule idle refresh")
    }

    @MainActor @Test func learnedWordsStoreInvalidatesStatCacheOnExternalXattrAndFileChanges() throws {
        let suite = "sussurro.tests.statcache.\(UUID().uuidString)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let storeA = LearnedWordsStore(defaults: defaults, namespace: suite, generationDirectory: dir)
        let storeB = LearnedWordsStore(defaults: defaults, namespace: suite, generationDirectory: dir)
        storeA.learnExplicitly("CacheCheckWord")
        storeB.reload()
        #expect(storeB.suggestionSnapshot().words == ["CacheCheckWord"])

        // Clearing backup-exclusion xattr in place updates ctime and must be detected by lstat cache.
        let epochFiles = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".json") }
        var epochURL = try #require(epochFiles.first)
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try epochURL.setResourceValues(values)
        #expect(storeB.suggestionSnapshot().words.isEmpty, "Restored backup without exclusion xattr must invalidate lstat cache")

        // Restoring via fresh store rotation must immediately become visible on repeated snapshot calls.
        #expect(storeA.clearAll())
        storeA.learnExplicitly("FreshAfterClear")
        #expect(storeB.suggestionSnapshot().words == ["FreshAfterClear"])
    }

    @Test func accentedPortugueseSubstitutionsWithTouchTraceAndUnknownNamesStayLiteral() {
        let checker = NarrowChecker()
        var engine = KeyboardAutocorrectEngine()
        func slots(_ typed: String, trace: TouchTrace) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: typed, primaryLanguage: .pt, checker: checker,
                               learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                               lexicon: Self.lexicon, touchTrace: trace)
        }
        for (typed, expected) in [
            ("tanbem", "também"), ("alnoco", "almoço"), ("codugo", "código"),
            ("prpximo", "próximo"), ("rapifo", "rápido"), ("coracso", "coração"),
            ("amabha", "amanhã"), ("servuco", "serviço"), ("emtao", "então"),
        ] {
            let centered = slots(typed, trace: Self.centerTrace(typed))
            #expect(centered.first(where: \.willAutoReplace)?.replacement == expected,
                    "Centered tap '\(typed)' expected '\(expected)', got \(centered.map { $0.replacement + ($0.willAutoReplace ? "*" : "") })")
        }
        for (steps, expected) in [
            ([("p", "p"), ("r", "r"), ("e", "e"), ("c", "v"), ("o", "o")] as [(intended: Character, hit: Character)], "preço"),
            ([("o", "o"), ("p", "p"), ("c", "v"), ("a", "a"), ("o", "o")] as [(intended: Character, hit: Character)], "opção"),
        ] {
            let word = String(steps.map(\.hit))
            let offered = slots(word, trace: Self.centerTrace(word))
            #expect(offered.contains { $0.replacement == expected }, "5-letter '\(word)' should still offer '\(expected)'")
            let bordered = slots(word, trace: Self.borderTrace(steps))
            #expect(bordered.first(where: \.willAutoReplace)?.replacement == expected,
                    "Border tap '\(word)' should auto-replace to '\(expected)', got \(bordered.map { $0.replacement + ($0.willAutoReplace ? "*" : "") })")
        }
        for name in ["fadil", "karima", "jannis", "zulmira", "taiane"] {
            let centered = slots(name, trace: Self.centerTrace(name))
            #expect(centered.allSatisfy { !$0.willAutoReplace },
                    "Dead-center unknown name '\(name)' must never auto-rewrite, got \(centered.map(\.replacement))")
        }
    }
}

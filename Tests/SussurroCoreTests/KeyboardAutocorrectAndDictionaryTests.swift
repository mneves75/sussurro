import Foundation
import SussurroCore
import Testing

@MainActor
struct KeyboardAutocorrectAndDictionaryTests {
    private struct BilingualStubSpellChecker: KeyboardSpellChecking {
        let ptWords: Set<String> = ["olá", "casa", "obrigado", "teclado", "computador", "bom", "dia", "não", "você"]
        let enWords: Set<String> = ["hello", "world", "swift", "keyboard", "build", "test", "review", "thanks"]

        func isWordValid(_ word: String, language: String) -> Bool {
            let lower = word.lowercased()
            if language.hasPrefix("pt") { return ptWords.contains(lower) }
            return enWords.contains(lower)
        }

        func guesses(forWord word: String, language: String) -> [String] {
            let lower = word.lowercased()
            if language.hasPrefix("pt") {
                if lower == "tecaldo" { return ["teclado", "retalho"] }
                if lower == "obrigdo" { return ["obrigado", "abrigado"] }
            } else {
                if lower == "keybaord" { return ["keyboard", "keycard"] }
            }
            return []
        }

        func completions(forPartialWord partial: String, language: String) -> [String] {
            let lower = partial.lowercased()
            let pool = language.hasPrefix("pt") ? ptWords : enWords
            return pool.filter { $0.hasPrefix(lower) && $0 != lower }.sorted()
        }
    }

    private struct BrokenSimulatorChecker: KeyboardSpellChecking {
        func isWordValid(_ word: String, language: String) -> Bool { true }
        func guesses(forWord word: String, language: String) -> [String] { ["should-not-use"] }
        func completions(forPartialWord partial: String, language: String) -> [String] { [] }
    }

    @Test func bilingualEngineRestoresPTDiacriticsPreservesEnglishAndRanksTypos() {
        let engine = KeyboardAutocorrectEngine()
        let checker = BilingualStubSpellChecker()

        // 1. PT diacritics restore with matching capitalization
        let ptDia = engine.suggestions(
            contextBefore: "Eu ",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(ptDia.isEmpty || ptDia.count <= 3)

        let naoSlots = engine.suggestions(
            contextBefore: "Isso nao",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(naoSlots[1].replacement == "não")
        #expect(naoSlots[1].willAutoReplace)

        let capNao = engine.suggestions(
            contextBefore: "NAO",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(capNao[1].replacement == "NÃO")

        // 2. Valid English word while keyboard is PT must NEVER auto-replace
        let enInPT = engine.suggestions(
            contextBefore: "O build",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(enInPT.allSatisfy { !$0.willAutoReplace })

        // 3. QWERTY typo ranks close keyboard mistake as auto-replace primary
        let typoSlots = engine.suggestions(
            contextBefore: "Novo tecaldo",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(typoSlots[0].kind == .keepLiteral)
        #expect(typoSlots[1].replacement == "teclado")
        #expect(typoSlots[1].willAutoReplace)
    }

    @Test func customDictionaryExpansionAndLearnedWordsProtectionWork() {
        let suite = "dev.mneves.Sussurro.learned.\(UUID().uuidString)"
        let store = LearnedWordsStore(suiteName: suite)
        defer { store.clearAll() }

        store.learnExplicitly("iMarcus")
        store.recordStandingWord("SussurroCore", sessionID: 1)
        #expect(!store.contains("SussurroCore"))
        store.recordStandingWord("SussurroCore", sessionID: 2)
        store.recordStandingWord("SussurroCore", sessionID: 3)
        #expect(store.contains("SussurroCore"))
        #expect(store.contains("iMarcus"))

        let engine = KeyboardAutocorrectEngine()
        let checker = BilingualStubSpellChecker()

        // ReplacementRule takes highest priority
        let ruleSlots = engine.suggestions(
            contextBefore: "Testando coerimetal",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: store.allWords(),
            personalVocabulary: ["NeuralEngineX"],
            replacementRules: AppSettings.defaultStarterRules,
            lexiconTerms: []
        )
        #expect(ruleSlots[1].replacement == "cohere-metal")
        #expect(ruleSlots[1].willAutoReplace)

        // Personal vocabulary autocomplete prefix
        let prefixSlots = engine.suggestions(
            contextBefore: "Usando Neural",
            primaryLanguage: .pt,
            checker: checker,
            learnedWords: store.allWords(),
            personalVocabulary: ["NeuralEngineX"],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(prefixSlots.contains(where: { $0.replacement == "NeuralEngineX" }))
    }

    @Test func brokenAcceptAllDictionaryDoesNotTriggerSpuriousAutocorrect() {
        let engine = KeyboardAutocorrectEngine()
        let broken = BrokenSimulatorChecker()
        let slots = engine.suggestions(
            contextBefore: "Qualquer",
            primaryLanguage: .pt,
            checker: broken,
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: []
        )
        #expect(slots.allSatisfy { !$0.willAutoReplace })
        #expect(!slots.contains(where: { $0.replacement == "should-not-use" }))
    }

    @Test func cloudSyncMergerUnionsPersonalVocabularyDeduplicatingCaseInsensitively() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let local = SyncSnapshot(personalVocabulary: ["Sussurro", "iMarcus"], updatedAt: t0)
        let remote = SyncSnapshot(personalVocabulary: ["imarcus", "CohereMetal"], updatedAt: t0)
        let merged = CloudSyncMerger.merge(local: local, remote: remote)
        #expect(merged.personalVocabulary == ["Sussurro", "iMarcus", "CohereMetal"])

        let deletingLocal = SyncSnapshot(
            personalVocabulary: ["Sussurro"],
            vocabularyTombstones: ["imarcus": Date(timeIntervalSince1970: 2_000)],
            updatedAt: Date(timeIntervalSince1970: 2_000)
        )
        let afterDelete = CloudSyncMerger.merge(local: deletingLocal, remote: remote)
        #expect(afterDelete.personalVocabulary == ["Sussurro", "CohereMetal"])
    }

    @Test func fuzzyVocabularyMatcherPreservesAdjacentNonASCIIWords() {
        let output = ReplacementDictionary.apply("Cohere não funciona.", rules: [], vocabulary: ["Cohere"])
        #expect(output == "Cohere não funciona.")
    }
}

import Foundation
@testable import SussurroCore
import Testing

struct KeyboardCompletionPairTests {
    private struct NoChecker: KeyboardSpellChecking {
        func isWordValid(_ word: String, language: String) -> Bool { word == KeyboardAutocorrectEngine.healthProbeWord }
        func guesses(forWord word: String, language: String) -> [String] { [] }
    }

    private static let lists = KeyboardLexicon(
        portuguese: Data("""
        b3 boa
        n4 nome noite
        s4 semana
        p5 parte passo paz parar parque papel pai palavra passada
        Xf xpto
        """.utf8),
        english: Data("""
        g3 good
        m5 money morning
        t4 take
        c4 care
        Xf xyz
        """.utf8)
    )

    private func slots(_ text: String, _ mode: KeyboardAutocorrectEngine.CompletionMode,
                       words: [String] = [], rejected: Set<RejectedCorrectionPair> = [],
                       lists: KeyboardLexicon? = Self.lists) -> [KeyboardSuggestion] {
        var engine = KeyboardAutocorrectEngine()
        engine.completionMode = mode
        return engine.suggestions(contextBefore: text, primaryLanguage: .en, checker: NoChecker(),
                                  learnedWords: [], personalVocabulary: words, replacementRules: [],
                                  lexiconTerms: [], lexicon: lists, rejectedCorrections: rejected)
    }

    @Test func swapsOnlyTwoOrdinarySlots() {
        for (text, first, second) in [("Boa no", "nome", "noite"), ("good mo", "money", "morning")] {
            let original = slots(text, .baseline)
            let changed = slots(text, .reorder)
            #expect(original.dropFirst().map(\.replacement) == [first, second])
            #expect(changed.dropFirst().map(\.replacement) == [second, first])
            #expect(changed.first == original.first)
            #expect(!changed.contains { $0.willAutoReplace })
        }
    }

    @Test func retrievesBeyondEightWithoutAddingAnAutomaticEdit() {
        let text = "semana pa"
        let stages = KeyboardAutocorrectEngine().completionStages(contextBefore: text, primaryLanguage: .en,
                                                                  lexicon: Self.lists, target: "passada")
        #expect(!stages.lookup && !stages.shaped && !stages.eligible && stages.expanded)
        #expect(slots(text, .baseline) == slots(text, .reorder))
        let result = slots(text, .retrieve)
        #expect(result.dropFirst().first?.replacement == "passada")
        #expect(!result.contains { $0.willAutoReplace })
    }

    @Test func protectedOrUncertainContextsKeepOriginalOrder() {
        for text in ["no", "boa. no", "boa\nno", "boa NO", "boa /no", "boa @no", "boa #no",
                     "boa name@site.no", "boa no2", "boa `no", "https://example.org/boa no", "boa nao"] {
            #expect(slots(text, .split) == slots(text, .baseline))
        }
        for words in [["boa"], ["norte"], ["noite"]] {
            #expect(slots("boa no", .split, words: words) == slots("boa no", .baseline, words: words))
        }
        let rejected: Set<RejectedCorrectionPair> = [.init(typed: "no", correction: "noite")]
        #expect(slots("boa no", .split, rejected: rejected) == slots("boa no", .baseline, rejected: rejected))
        #expect(slots("boa no", .split, lists: nil) == slots("boa no", .baseline, lists: nil))
        #expect(CompletionPairs("") == nil)
        #expect(CompletionPairs("pt boa noite 3\nen foo bar bogus") == nil)
    }

    @Test func joinedWordsNeedTwoOfferedPartsAndATap() {
        #expect(slots("takecare", .retrieve).count == 1)
        let result = slots("takecare", .split)
        #expect(result.map(\.replacement) == ["takecare", "take care"])
        #expect(!result.contains { $0.willAutoReplace })
        let unoffered = KeyboardLexicon(portuguese: Data("a1 casa".utf8),
                                        english: Data("t4 take\nc4?care".utf8))
        #expect(slots("takecare", .split, lists: unoffered).count == 1)
    }
}

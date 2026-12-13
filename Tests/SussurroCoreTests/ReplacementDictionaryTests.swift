import Foundation
import SussurroCore
import Testing

struct ReplacementDictionaryTests {
    @Test func unicodeWordBoundariesAndPtBRDiacritics() {
        let rules = [
            ReplacementRule(find: "coerimetal", replace: "cohere-metal", wholeWord: true, caseSensitive: false),
            ReplacementRule(find: "ação", replace: "ação!", wholeWord: true, caseSensitive: false),
        ]

        // Must replace standalone "Coerimetal" and "ação", but NOT inside "coração"
        let input = "O Coerimetal faz uma ação no coração do sistema."
        let output = ReplacementDictionary.apply(input, rules: rules)
        #expect(output == "O cohere-metal faz uma ação! no coração do sistema.")
    }

    @Test func repeatedFuzzyKeysPreserveOriginalCasingAndProtectedSpans() {
        let input = "Cohere meddle! COHERE MEDDLE. https://coheremeddle.test `Cohere meddle`\nCohere meddle?"
        let corrected = "CohereMetal! COHEREMETAL. https://coheremeddle.test `Cohere meddle`\nCohereMetal?"
        #expect(FuzzyVocabularyMatcher.apply(input, vocabulary: ["CohereMetal"]) == corrected)
        #expect(FuzzyVocabularyMatcher.apply(input, vocabulary: ["CohereMetal"], threshold: 0) == input)
        #expect(FuzzyVocabularyMatcher.apply(input, vocabulary: ["Cohere-Metal"]) ==
            "Cohere-Metal! COHERE-METAL. https://coheremeddle.test `Cohere meddle`\nCohere-Metal?")
    }

    @Test func preserveCaseAndDollarLiteralSafety() {
        let rules = [
            ReplacementRule(find: "marcos", replace: "Marcus", wholeWord: true, caseSensitive: false, preserveCase: true),
            ReplacementRule(find: "preco", replace: "R$ 100", wholeWord: true, caseSensitive: false, preserveCase: false),
        ]

        let input = "MARCOS e marcos pagaram preco"
        let output = ReplacementDictionary.apply(input, rules: rules)
        #expect(output == "MARCUS e Marcus pagaram R$ 100")
    }
}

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

    @Test func fuzzyMatchAgreesWithScalarDistanceAcrossThresholds() {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz")
        let alphanumeric = alphabet + Array("0123456789")
        var seed: UInt64 = 0x5A55A33
        func randomKey(length: Int, symbols: [Character]) -> String {
            String((0..<length).map { _ in
                seed = seed &* 6_364_136_223_846_793_005 &+ 1
                return symbols[Int((seed >> 32) % UInt64(symbols.count))]
            })
        }

        func soundex(_ key: String) -> String? {
            key.count >= 4 && key.allSatisfy(\.isLetter) ? FuzzyVocabularyMatcher.soundex(key) : nil
        }

        for length in 1...50 {
            for symbols in [alphabet, alphanumeric] {
                let candidate = randomKey(length: length, symbols: symbols)
                let midpoint = candidate.index(candidate.startIndex, offsetBy: length / 2)
                let inserted = candidate[..<midpoint] + "a" + candidate[midpoint...]
                let changed = candidate[..<midpoint] + "z" + candidate[candidate.index(after: midpoint)...]
                let longer = candidate + randomKey(length: length / 3, symbols: symbols)
                let vocabulary = [
                    randomKey(length: length, symbols: symbols),
                    String(inserted), String(changed), longer
                ]
                let candidateSoundex = soundex(candidate)
                let scores: [(key: String, score: Double)] = vocabulary.compactMap { key in
                    let maxLength = Double(max(length, key.count))
                    guard Double(abs(length - key.count)) <= max(2, maxLength * 0.25) else { return nil }
                    let distance = FuzzyVocabularyMatcher.levenshteinDistance(candidate, key)
                    let boost = candidateSoundex != nil && candidateSoundex == soundex(key)
                    let base = Double(distance) / maxLength
                    return (key, boost ? base * 0.3 : base)
                }
                let winner = scores.min(by: { $0.score < $1.score })!
                for threshold in [0, 0.28, winner.score, winner.score.nextUp, 1.01, .nan] {
                    let expected = winner.score < threshold ? winner.key : candidate
                    #expect(FuzzyVocabularyMatcher.apply("  \(candidate)! ", vocabulary: vocabulary, threshold: threshold)
                        == "  \(expected)! ", "Candidate \(candidate) at threshold \(threshold)")
                }
            }
        }

        #expect(FuzzyVocabularyMatcher.apply("a", vocabulary: ["b"], threshold: 1.01) == "b")
        #expect(FuzzyVocabularyMatcher.apply("a", vocabulary: ["b"], threshold: 1) == "a")

        let long = String(repeating: "a", count: 51)
        #expect(FuzzyVocabularyMatcher.apply(long, vocabulary: [long.uppercased()], threshold: 1) == long)
        #expect(FuzzyVocabularyMatcher.apply("testanddeploy", vocabulary: ["Test & Deploy", "test-and-deploy"])
            == "Test & Deploy")
    }

    @Test func vocabularyTrimsUnicodeWhitespaceAndKeepsFirstSpelling() {
        let vocabulary = ["", "  ", "\u{2003}Swift-UI\u{A0}", "SwiftUI", "\tTest & Deploy\r\n"]
        #expect(FuzzyVocabularyMatcher.apply("swift ui, test and deploy.", vocabulary: vocabulary)
            == "Swift-UI, Test & Deploy.")
    }

    @Test func longestEqualScorePhraseRespectsBoundaries() {
        let vocabulary = ["Swift", "SwiftUI", "SwiftUIPro"]
        let input = "swift ui pro, swift ui! swift\r\nui swift\u{2028}ui swift \u{00A0}ui."
        let expected = "SwiftUIPro, SwiftUI! Swift\r\nui Swift\u{2028}ui SwiftUI."
        #expect(FuzzyVocabularyMatcher.apply(input, vocabulary: vocabulary, threshold: 0.01) == expected)
        // With the default tolerance, "ui swift ui" also matches "SwiftUI".
        #expect(FuzzyVocabularyMatcher.apply(input, vocabulary: vocabulary)
            == "SwiftUIPro, SwiftUI! Swift\r\nui Swift\u{2028}SwiftUI.")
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

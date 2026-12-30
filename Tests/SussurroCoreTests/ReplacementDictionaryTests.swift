import Foundation
@testable import SussurroCore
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

    private func numberedRules(_ count: Int, _ tag: String) -> [ReplacementRule] {
        (0..<count).map { ReplacementRule(find: "\(tag)\($0)q", replace: "\(tag)R\($0)") }
    }

    @Test func rulesInUseAreCompiledOnce() {
        let cache = ReplacementRegexCache(limit: 2_048)
        let rules = numberedRules(600, "a")
        for _ in 0..<3 {
            let output = ReplacementDictionary.apply("a0q e a599q", rules: rules, vocabulary: [], cache: cache)
            #expect(output == "aR0 e aR599")
        }
        #expect(cache.compiledCount == 600)
    }

    @Test func alternatingRuleSetsAreCompiledOnceAndStayApart() {
        let cache = ReplacementRegexCache(limit: 700)
        // The second rule of each set reads what the first wrote, so a wrong order shows.
        let first = [ReplacementRule(find: "x", replace: "y"), ReplacementRule(find: "y", replace: "um")] + numberedRules(398, "b")
        let second = [ReplacementRule(find: "y", replace: "x"), ReplacementRule(find: "x", replace: "dois")] + numberedRules(298, "c")
        for _ in 0..<3 {
            #expect(ReplacementDictionary.apply("x y b397q", rules: first, vocabulary: [], cache: cache) == "um um bR397")
            #expect(ReplacementDictionary.apply("x y c297q", rules: second, vocabulary: [], cache: cache) == "dois dois cR297")
        }
        #expect(cache.compiledCount == 698) // both sets use “x” and “y”
    }

    @Test func fullCacheStaysBoundedAndKeepsWhatIsInUse() {
        let cache = ReplacementRegexCache(limit: 8)
        // More rules than fit: every rule still applies, in order, and memory stays bounded.
        let chain = (0..<20).map { ReplacementRule(find: "s\($0)", replace: "s\($0 + 1)") }
        for _ in 0..<3 {
            #expect(ReplacementDictionary.apply("s0", rules: chain, vocabulary: [], cache: cache) == "s20")
            #expect(cache.count == 8)
        }
        #expect(cache.compiledCount == 20 + 12 + 12)

        // Each edit in Settings leaves an old pattern behind. It makes room for the new one.
        var rules = numberedRules(8, "d")
        _ = ReplacementDictionary.apply("x", rules: rules, vocabulary: [], cache: cache)
        let before = cache.compiledCount
        for edit in 0..<100 {
            rules[edit % 8] = ReplacementRule(find: "edit\(edit)", replace: "novo\(edit)")
            let output = ReplacementDictionary.apply("edit\(edit)", rules: rules, vocabulary: [], cache: cache)
            #expect(output == "novo\(edit)")
            #expect(cache.count == 8)
        }
        #expect(cache.compiledCount == before + 100)
    }

    /// Both spellings of “é” are equal as `String`, but each pattern matches only its own.
    @Test func canonicallyEqualRulesKeepTheirOwnPattern() {
        let cache = ReplacementRegexCache(limit: 8)
        let rules = [ReplacementRule(find: "\u{E9}", replace: "A"), ReplacementRule(find: "e\u{301}", replace: "B")]
        #expect(ReplacementDictionary.apply("e\u{301} \u{E9}", rules: rules, vocabulary: [], cache: cache) == "B A")
    }

    @Test func spanSearchReadsOnlyTheWordsThatCanHoldOne() {
        let prose = String(repeating: "Sim. São 9:30, tudo bem. ", count: 2_000)
        let plain = ProtectedSpanScanner.spanCandidates(in: prose)
        #expect(plain.words.isEmpty)
        #expect(!plain.hasBacktick)

        let link = "(WWW.exemplo.com.br),"
        let linked = ProtectedSpanScanner.spanCandidates(in: prose + link + " " + prose)
        #expect(linked.words.map(\.location) == [prose.utf16.count])
        #expect(linked.words.map(\.length) == [link.utf16.count])
    }

    @Test(arguments: [
        ("WWW.\u{301}a", ["WWW.\u{301}a"]), // a mark after the dot hides “www.” from Foundation's string search
        ("wWw.a.co e HTTPſ://b.co/x, fim", ["wWw.a.co", "HTTPſ://b.co/x"]),
        ("👩 𝔸ção me@a.co\tx\r\nhttp://b.co/(c). 👩", ["me@a.co", "http://b.co/(c)"]),
        ("ver\u{A0}www.a.co\u{2028}fim ção,me@b.co;do", ["www.a.co", "me@b.co"]),
        ("rode `a www.b.co c` e me@d.co", ["`a www.b.co c`", "me@d.co"]),
        ("sem link: www . a.co, a @ b.co, http:/ /c", []),
    ])
    func protectedSpansAroundUnusualText(input: String, expected: [String]) {
        let spans = ProtectedSpanScanner.protectedRanges(in: input)
        let units = Array(input.utf16)
        #expect(spans.map { String(decoding: units[$0.location..<NSMaxRange($0)], as: UTF16.self) } == expected)
    }
}

import SussurroCore
import Testing
@testable import SussurroIOS

struct VocabularyReviewTests {
    @Test func explicitImportSkipsConflictsInEitherOrderAndRejectsDuplicates() {
        let rules = [ReplacementRule(find: "Acme", replace: "ACME")]
        for variants in ["Livia\nLívia", "Lívia\nLivia"] {
            let review = VocabularyReview(
                lines: "\(variants)\nAcme\nLuna\nLuna\n@Ana\nBia\nbia\nhttps://example.org",
                existing: ["Bia"], rules: rules
            )
            #expect(review.additions == ["Luna"])
            #expect(review.conflicts.count == 4)
            #expect(review.duplicates == 2)
            #expect(review.skipped == 2)
        }
        #expect(VocabularyReview(lines: "", existing: [], rules: []).additions.isEmpty)
    }

    @Test func onlyAnUnprotectedWholeTermCanBecomeARule() {
        #expect(VocabularyReview.isEligible("Luna", in: "Olá, Luna.", rules: []))
        for text in ["Lunar", "https://example.ai/Luna", "`Luna`", "Luna@example.org"] {
            #expect(!VocabularyReview.isEligible("Luna", in: text, rules: []))
        }
        let rules = [ReplacementRule(find: "luna", replace: "lua")]
        #expect(!VocabularyReview.isEligible("Luna", in: "Luna", rules: rules))
    }
}

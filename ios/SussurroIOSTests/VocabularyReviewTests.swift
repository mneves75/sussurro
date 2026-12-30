import SussurroCore
import Testing
@testable import SussurroIOS

struct VocabularyReviewTests {
    @Test func aSingleReviewedSpellingCanBeReusedWithoutReimportingIt() {
        let fresh = VocabularyReview(lines: "SwiftUI", existing: [], rules: [])
        #expect(fresh.additions == ["SwiftUI"])
        #expect(fresh.replacementTarget == "SwiftUI")
        let saved = VocabularyReview(lines: " SwiftUI ", existing: ["SwiftUI"], rules: [])
        #expect(saved.additions.isEmpty)
        #expect(saved.duplicates == 1)
        #expect(saved.replacementTarget == "SwiftUI")
        let redirect = ReplacementRule(find: "SwiftUI", replace: "outra grafia")
        let conflict = VocabularyReview(lines: "SwiftUI", existing: ["SwiftUI"], rules: [redirect])
        #expect(conflict.replacementTarget == nil)
        #expect(conflict.conflicts.count == 1)
        for proposal in ["swiftui", "SwiftUI\nSwiftUI", "SwiftUI\n@Ana", "@Ana"] {
            #expect(VocabularyReview(lines: proposal, existing: ["SwiftUI"], rules: []).replacementTarget == nil)
        }
    }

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

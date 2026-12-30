import Foundation
import Testing
@testable import SussurroCore

struct PracticeReceiptTests {
    @Test func countOnlyReviewedPracticeDeliveriesOnce() {
        var review = PracticeDictationReview()
        review.confirm(kept: false)
        #expect(review.total == 0)
        review.received()
        review.confirm(kept: true)
        review.confirm(kept: false)
        #expect(review.kept == 1 && review.edited == 0)
        review.received()
        review.received()
        review.confirm(kept: false)
        #expect(review.total == 3 && review.unconfirmed == 1)
        #expect(review.kept == 1 && review.edited == 1)
    }

    @Test func onlyFreshKeyboardDeliveryConfirmsTheCurrentPractice() throws {
        let suite = "practice-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = UUID(), second = UUID()
        let now = Date()
        #expect(!PracticeDictationReceipt.refresh(first, in: defaults, now: now))
        #expect(PracticeDictationReceipt.activeID(in: defaults, now: now) == first)
        PracticeDictationReceipt.markDelivered(in: defaults, now: now.addingTimeInterval(3))
        #expect(!PracticeDictationReceipt.refresh(first, in: defaults, now: now))
        PracticeDictationReceipt.markDelivered(in: defaults, now: now)
        #expect(PracticeDictationReceipt.refresh(first, in: defaults, now: now))
        #expect(!PracticeDictationReceipt.refresh(first, in: defaults, now: now))
        #expect(!PracticeDictationReceipt.refresh(second, in: defaults, now: now))
        PracticeDictationReceipt.end(first, in: defaults)
        #expect(PracticeDictationReceipt.activeID(in: defaults, now: now) == second)
        PracticeDictationReceipt.end(second, in: defaults)
        #expect(PracticeDictationReceipt.activeID(in: defaults, now: now) == nil)
    }
}

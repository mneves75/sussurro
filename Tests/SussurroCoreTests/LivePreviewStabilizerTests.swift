import Foundation
@testable import SussurroCore
import Testing

struct LivePreviewStabilizerTests {

    @Test func confirmedLongTokenRemainsVisible() {
        let preview = LivePreviewTranscript(confirmed: String(repeating: "a", count: 200), volatile: "")
        #expect(preview.windowed(maxCharacters: 40).fullText.hasSuffix("aaaa"))
    }

    @Test func emptyAndWhitespaceHypothesesProduceEmptyTranscript() {
        var stabilizer = LivePreviewStabilizer()
        #expect(stabilizer.update(with: "").isEmpty)
        #expect(stabilizer.update(with: "   \n\t ").isEmpty)
    }

    @Test func localAgreementStabilizesPrefixAndPunctuationAcrossTicks() {
        var stabilizer = LivePreviewStabilizer()

        // Tick 1: everything is volatile until a second tick agrees on a prefix.
        let tick1 = stabilizer.update(with: "This is a test.")
        #expect(tick1 == LivePreviewTranscript(confirmed: "", volatile: "This is a test."))

        // Tick 2: adding words after tentative period must still confirm "This is a test".
        let tick2 = stabilizer.update(with: "This is a test for dictation.")
        #expect(tick2 == LivePreviewTranscript(confirmed: "This is a test", volatile: "for dictation."))

        // Tick 3: identical hypothesis confirms the entire phrase.
        let tick3 = stabilizer.update(with: "This is a test for dictation.")
        #expect(tick3 == LivePreviewTranscript(confirmed: "This is a test for dictation.", volatile: ""))
        #expect(tick3.fullText == "This is a test for dictation.")
    }

    @Test func recoversGracefullyWhenEarlyHypothesisWordChanges() {
        var stabilizer = LivePreviewStabilizer()
        _ = stabilizer.update(with: "Send the report to Alex")
        let agreed = stabilizer.update(with: "Send the report to Alice tomorrow")
        #expect(agreed == LivePreviewTranscript(confirmed: "Send the report to", volatile: "Alice tomorrow"))

        // ASR revises an earlier confirmed word ("report" -> "invoice"): prefix shrinks safely without crashing.
        let revised = stabilizer.update(with: "Send the invoice to Alice tomorrow morning")
        #expect(revised == LivePreviewTranscript(confirmed: "Send the", volatile: "invoice to Alice tomorrow morning"))

        stabilizer.reset()
        let afterReset = stabilizer.update(with: "Fresh session")
        #expect(afterReset == LivePreviewTranscript(confirmed: "", volatile: "Fresh session"))
    }

    @Test func spacelessCJKPrefixStabilizesWithoutInsertingSpaces() {
        var stabilizer = LivePreviewStabilizer()
        let first = stabilizer.update(with: "これはテスト")
        #expect(first == LivePreviewTranscript(confirmed: "", volatile: "これはテスト"))

        let second = stabilizer.update(with: "これはテストです")
        #expect(second == LivePreviewTranscript(confirmed: "これはテスト", volatile: "です"))
        #expect(second.fullText == "これはテストです")
    }

    @Test func windowingPreservesVolatileTailAndEllipsizesConfirmedPrefix() {
        let transcript = LivePreviewTranscript(
            confirmed: "Please remind the whole engineering team tomorrow morning at nine sharp",
            volatile: "about the release checklist"
        )
        let windowed = transcript.windowed(maxCharacters: 64)
        #expect(windowed.volatile == "about the release checklist")
        #expect(windowed.confirmed.hasPrefix("… "))
        #expect(windowed.fullText.count <= 64)

        let short = LivePreviewTranscript(confirmed: "This is a test for", volatile: "dictation.")
        #expect(short.windowed(maxCharacters: 140) == short)
    }
}

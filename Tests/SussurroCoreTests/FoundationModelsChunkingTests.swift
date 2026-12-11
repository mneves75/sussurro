import Foundation
import SussurroCore
import Testing

struct FoundationModelsChunkingTests {
    @Test func splitsLongTextOnWordBoundariesUnderLimit() {
        let words = (0..<120).map { "palavra\($0)" }.joined(separator: " ")
        let chunks = FoundationModelsPolisher.splitIntoSafeChunks(words, maxLength: 100)
        #expect(chunks.count > 5)
        #expect(chunks.allSatisfy { $0.count <= 100 })
        #expect(chunks.joined(separator: " ") == words)

        // Spaceless CJK / continuous strings must still split cleanly under maxLength
        let continuous = String(repeating: "あ", count: 250)
        let cjkChunks = FoundationModelsPolisher.splitIntoSafeChunks(continuous, maxLength: 100)
        #expect(cjkChunks.count == 3)
        #expect(cjkChunks.allSatisfy { $0.count <= 100 })
        #expect(cjkChunks.joined() == continuous)
    }

    @Test func acceptRefinedCandidateGuardsEmptyAndRunawayExpansions() {
        let source = "this is a test for"
        let clean = FoundationModelsPolisher.acceptRefinedCandidate("  This is a test for  ", original: source)
        #expect(clean == "This is a test for")

        let emptyRejected = FoundationModelsPolisher.acceptRefinedCandidate("   \n ", original: source)
        #expect(emptyRejected == source)

        let hallucinated = String(repeating: "extra words ", count: 20)
        let runawayRejected = FoundationModelsPolisher.acceptRefinedCandidate(hallucinated, original: source)
        #expect(runawayRejected == source)
    }

    @Test func appSettingsBackwardCompatibleLiveAFMPreviewDefault() throws {
        let legacyJSON = Data(#"{"settingsVersion":2,"livePreviewEnabled":true}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        #expect(decoded.livePreviewEnabled == true)
        #expect(decoded.liveAFMPreviewEnabled == true)
    }
}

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
}

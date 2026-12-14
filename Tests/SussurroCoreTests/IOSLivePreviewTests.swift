import Testing
@testable import SussurroCore

@MainActor
struct IOSLivePreviewTests {
    @Test func localCohereTakesOverOnlyAfterUsefulCompanionText() {
        let preview = IOSLivePreview()
        #expect(!preview.prefersLocalCohere(preference: .auto, paired: true))
        preview.receivedCompanionText("  \n")
        #expect(!preview.prefersLocalCohere(preference: .auto, paired: true))

        preview.receivedCompanionText("Olá")
        #expect(preview.prefersLocalCohere(preference: .auto, paired: true))
        #expect(!preview.prefersLocalCohere(preference: .auto, paired: false))
        #expect(!preview.prefersLocalCohere(preference: .localOnly, paired: true))
        #expect(!preview.prefersLocalCohere(preference: .companionOnly, paired: true))
        #expect(!IOSLivePreview().prefersLocalCohere(preference: .auto, paired: true))
    }

    @Test func sendsEachNewWindowOnceAndPreservesTheWholeRecording() throws {
        let engine = AudioCaptureEngine()
        let preview = IOSLivePreview()
        let audio = (0..<248_000).map { Float($0) / 248_000 }
        engine.ingestConvertedSamplesForTesting(Array(audio.prefix(7_999)))
        #expect(preview.nextSamples(from: engine) == nil)
        engine.ingestConvertedSamplesForTesting([audio[7_999]])
        let first = try #require(preview.nextSamples(from: engine))
        #expect(first == Array(audio.prefix(8_000)))
        #expect(preview.nextSamples(from: engine) == nil)

        engine.ingestConvertedSamplesForTesting(Array(audio.dropFirst(8_000)))
        let last = try #require(preview.nextSamples(from: engine))
        #expect(last == Array(audio.suffix(240_000)))
        #expect(preview.nextSamples(from: engine) == nil)
        #expect(engine.snapshotSamples() == audio)
    }
}

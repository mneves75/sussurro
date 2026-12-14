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
}

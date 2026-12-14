import Foundation

/// One instance per recording. A final transcription never shares preview state.
@MainActor
public final class IOSLivePreview {
    private var hasCompanionText = false

    public init() {}

    public func receivedCompanionText(_ text: String) {
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            hasCompanionText = true
        }
    }

    public func prefersLocalCohere(preference: CompanionEnginePreference, paired: Bool) -> Bool {
        preference == .auto && paired && hasCompanionText
    }
}

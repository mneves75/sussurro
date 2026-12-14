import Foundation

/// One instance per recording. A final transcription never shares preview state.
@MainActor
public final class IOSLivePreview {
    private var hasCompanionText = false
    private var lastSampleCount = 0

    public init() {}

    public func nextSamples(from engine: AudioCaptureEngine) -> [Float]? {
        guard let window = engine.previewSamples(after: lastSampleCount) else { return nil }
        lastSampleCount = window.count
        return window.samples
    }

    public func receivedCompanionText(_ text: String) {
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            hasCompanionText = true
        }
    }

    public func prefersLocalCohere(preference: CompanionEnginePreference, paired: Bool) -> Bool {
        preference == .auto && paired && hasCompanionText
    }
}

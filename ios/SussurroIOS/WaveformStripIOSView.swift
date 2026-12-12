import SwiftUI

struct WaveformStripIOSView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    let levels: [Float]?
    let uiLanguage: AppUILanguage

    var body: some View {
        VoiceSignal(levels: levels)
            .frame(height: sizeClass == .regular ? 180 : 98)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(uiLanguage.resolvedIsPortuguese ? "Forma de onda do microfone" : "Microphone waveform")
            .accessibilityHidden(levels == nil)
    }
}

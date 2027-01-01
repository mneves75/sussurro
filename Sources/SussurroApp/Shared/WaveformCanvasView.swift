import SussurroCore
import SwiftUI

struct LiveWaveformStrip: View {
    let coordinator: DictationCoordinator

    var body: some View {
        WaveformStripView(levels: coordinator.audioLevels)
    }
}

/// The only part of a window that reads the microphone levels, so a level change redraws the signal and not the window.
struct LiveVoiceSignal: View {
    let coordinator: DictationCoordinator

    var body: some View {
        VoiceSignal(levels: coordinator.phase.isRecording ? coordinator.audioLevels : nil, compact: true)
    }
}

struct WaveformStripView: View {
    let levels: [Float]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            guard !levels.isEmpty, size.width > 0, size.height > 0 else { return }
            let count = levels.count
            let spacing = min(3, size.width / CGFloat(count * 2))
            let totalSpacing = spacing * CGFloat(count - 1)
            let barWidth = (size.width - totalSpacing) / CGFloat(count)
            let midY = size.height / 2.0

            for index in 0..<count {
                let raw = CGFloat(min(1.0, max(0.04, levels[index])))
                let amplitude = reduceMotion ? min(0.75, 0.18 + raw * 0.45) : raw
                let barHeight = max(4.0, amplitude * size.height)
                let x = CGFloat(index) * (barWidth + spacing)
                let rect = CGRect(x: x, y: midY - barHeight / 2.0, width: barWidth, height: barHeight)
                let path = Path(roundedRect: rect, cornerRadius: barWidth / 2.0)
                context.fill(path, with: .color(.accentColor))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Nível do microfone")
    }
}

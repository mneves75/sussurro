import SussurroCore
import SwiftUI

struct LiveWaveformStrip: View {
    let coordinator: DictationCoordinator

    var body: some View {
        WaveformStripView(levels: coordinator.audioLevels)
    }
}

struct WaveformStripView: View {
    let levels: [Float]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            guard !levels.isEmpty else { return }
            let count = levels.count
            let spacing = min(3, size.width / CGFloat(count) * 0.4)
            let totalSpacing = spacing * CGFloat(count - 1)
            let barWidth = (size.width - totalSpacing) / CGFloat(count)
            let midY = size.height / 2.0

            for index in 0..<count {
                let raw = CGFloat(min(1.0, max(0.04, levels[index])))
                let amplitude = reduceMotion ? 0.4 : raw
                let barHeight = max(4.0, amplitude * size.height)
                let x = CGFloat(index) * (barWidth + spacing)
                let rect = CGRect(x: x, y: midY - barHeight / 2.0, width: barWidth, height: barHeight)
                let path = Path(roundedRect: rect, cornerRadius: barWidth / 2.0)
                context.fill(path, with: .color(.primary.opacity(0.88)))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Forma de onda do microfone")
    }
}

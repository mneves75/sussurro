import SwiftUI

struct WaveformStripIOSView: View {
    let levels: [Float]
    var uiLanguage: AppUILanguage = .system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            let count = max(1, levels.count)
            let spacing: CGFloat = 4
            let totalSpacing = spacing * CGFloat(count - 1)
            let barWidth = max(3.0, (size.width - totalSpacing) / CGFloat(count))
            let midY = size.height / 2.0

            for index in 0..<count {
                let raw = CGFloat(min(1.0, max(0.05, levels[index])))
                let amplitude = reduceMotion ? min(0.75, 0.2 + raw * 0.45) : raw
                let barHeight = max(4.0, amplitude * size.height)
                let x = CGFloat(index) * (barWidth + spacing)
                let rect = CGRect(x: x, y: midY - barHeight / 2.0, width: barWidth, height: barHeight)
                let path = Path(roundedRect: rect, cornerRadius: barWidth / 2.0)
                context.fill(path, with: .color(.accentColor.opacity(0.85)))
            }
        }
        .frame(height: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(uiLanguage.resolvedIsPortuguese ? "Forma de onda do microfone" : "Live microphone waveform")
    }
}

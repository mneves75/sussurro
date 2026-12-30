import SwiftUI

/// A still signature in the idle state. While recording, each bar samples a real microphone band.
struct VoiceSignal: View {
    var levels: [Float]?
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private static let heights: [CGFloat] = [0.28, 0.54, 0.82, 1, 0.75, 0.46, 0.25]

    var body: some View {
        Canvas { context, size in
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            let length = min(size.width * 0.74, size.height * (compact ? 1 : 0.78))
            let step = length * 0.19
            let ink = scheme == .dark ? Color(red: 0.75, green: 0.85, blue: 1)
                : Color(red: 0.13, green: 0.25, blue: 0.43)
            let coral = scheme == .dark ? Color(red: 1, green: 0.45, blue: 0.42)
                : Color(red: 0.89, green: 0.24, blue: 0.24)

            if !compact {
                for direction: CGFloat in [-1, 1] {
                    let edge = mid.x + direction * step * 4.2
                    let span = (mid.x - step * 4.2) * direction
                    for layer in 0..<12 {
                        let t = CGFloat(layer) / 11
                        let a = length * (0.11 + 0.25 * t) * direction
                        var path = Path()
                        path.move(to: CGPoint(x: edge, y: mid.y))
                        path.addCurve(
                            to: CGPoint(x: edge + span, y: mid.y + a * 0.1),
                            control1: CGPoint(x: edge + span * (0.19 + 0.32 * t), y: mid.y - a * 1.6),
                            control2: CGPoint(x: edge + span * (0.62 + 0.3 * t), y: mid.y + a * 1.4)
                        )
                        context.stroke(path, with: .color((layer == 3 ? coral : Color.blue)
                            .opacity(layer == 3 ? 0.65 : 0.23)), lineWidth: 0.8)
                    }
                }
            }

            for (index, idle) in Self.heights.enumerated() {
                var amplitude = idle
                var intensity = 1.0
                if let levels, !levels.isEmpty {
                    let band = levels[index * (levels.count - 1) / (Self.heights.count - 1)]
                    let level = band.isFinite ? min(1, max(0, Double(band) * 1.3)) : 0
                    if reduceMotion {
                        let floor = contrast == .increased ? 0.65 : 0.45
                        intensity = floor + level * (1 - floor)
                    } else {
                        amplitude = max(0.14, CGFloat(level))
                    }
                }
                let w = step * 0.58
                let h = length * amplitude
                let x = mid.x + CGFloat(index - 3) * step
                let rect = CGRect(x: x - w / 2, y: mid.y - h / 2, width: w, height: h)
                let color = index == 3 ? coral : ink
                let opacity = contrast == .increased ? 1.0 : 0.76
                context.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: .linearGradient(
                    Gradient(colors: [color.opacity(opacity * intensity), color.opacity(intensity)]),
                    startPoint: CGPoint(x: x, y: rect.minY), endPoint: CGPoint(x: x, y: rect.maxY)
                ))
            }
        }
        .accessibilityHidden(true)
    }
}

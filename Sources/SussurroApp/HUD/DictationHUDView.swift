import SussurroCore
import SwiftUI

struct DictationHUDView: View {
    let coordinator: DictationCoordinator
    var onContentSizeChange: (CGSize) -> Void = { _ in }

    @Namespace private var glassNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let alignment: Alignment = coordinator.settings.hudPosition == .topCenter ? .top : .bottom
        ZStack(alignment: alignment) {
            if coordinator.phase.isHUDVisible {
                GlassEffectContainer(spacing: 12) {
                    VStack(spacing: 8) {
                        if case let .recording(_, _, preview) = coordinator.phase,
                           let preview, !preview.isEmpty,
                           coordinator.settings.hudPosition == .bottomCenter {
                            previewBubble(text: preview)
                        }

                        mainPill

                        if case let .recording(_, _, preview) = coordinator.phase,
                           let preview, !preview.isEmpty,
                           coordinator.settings.hudPosition == .topCenter {
                            previewBubble(text: preview)
                        }
                    }
                    .padding(10)
                    .onGeometryChange(for: CGSize.self) { proxy in
                        proxy.size
                    } action: { newSize in
                        onContentSizeChange(newSize)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: coordinator.phase)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .background(.clear)
    }

    @ViewBuilder
    private var mainPill: some View {
        switch coordinator.phase {
        case .idle:
            EmptyView()

        case .loadingModel:
            statusCapsule(
                icon: "cpu",
                tint: .blue,
                title: "Warming Metal Engine…",
                subtitle: nil,
                showSpinner: true
            )
            .glassEffectID("hud-main", in: glassNamespace)

        case let .recording(handsFree, startedAt, _):
            recordingCapsule(handsFree: handsFree, startedAt: startedAt)
                .glassEffectID("hud-main", in: glassNamespace)

        case let .transcribing(sourceName):
            statusCapsule(
                icon: "waveform.badge.magnifyingglass",
                tint: .indigo,
                title: sourceName == "Microphone" ? "Transcribing…" : "Transcribing \(sourceName)…",
                subtitle: nil,
                showSpinner: true
            )
            .glassEffectID("hud-main", in: glassNamespace)

        case .polishing:
            statusCapsule(
                icon: "sparkles",
                tint: .teal,
                title: "Polishing with Apple Intelligence…",
                subtitle: nil,
                showSpinner: true
            )
            .glassEffectID("hud-main", in: glassNamespace)

        case let .result(entry, outcome):
            resultCapsule(entry: entry, outcome: outcome)
                .glassEffectID("hud-main", in: glassNamespace)

        case let .error(message):
            errorCapsule(message: message)
                .glassEffectID("hud-main", in: glassNamespace)
        }
    }

    private func recordingCapsule(handsFree: Bool, startedAt: Date) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(.red)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            LiveWaveformStrip(coordinator: coordinator)
                .frame(width: 82, height: 22)

            TimelineView(.periodic(from: startedAt, by: 0.5)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                Text(String(format: "%d:%02d", elapsed / 60, elapsed % 60))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Text(coordinator.settings.language.shortBadge)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.primary.opacity(0.08), in: .capsule)

            if handsFree {
                Button("Stop Recording", systemImage: "stop.fill") {
                    coordinator.stopRecording()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)

                Button("Cancel Recording", systemImage: "xmark") {
                    coordinator.cancelRecording()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: nil, in: .capsule)
    }

    private func previewBubble(text: String) -> some View {
        Text(text)
            .font(.callout)
            .lineLimit(3)
            .multilineTextAlignment(.leading)
            .foregroundStyle(.primary)
            .frame(maxWidth: 460, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: nil, in: .rect(cornerRadius: 16))
            .glassEffectID("hud-preview", in: glassNamespace)
    }

    private func statusCapsule(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String?,
        showSpinner: Bool
    ) -> some View {
        HStack(spacing: 10) {
            if showSpinner {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: icon)
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout.weight(.medium))
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: tint.opacity(0.14), in: .capsule)
    }

    private func resultCapsule(entry: HistoryEntry, outcome: PasteOutcome) -> some View {
        let icon: String = switch outcome {
        case .pasted: "checkmark.circle.fill"
        case .copiedSecureInput: "lock.shield.fill"
        case .copiedNoAccessibility, .copiedOnly: "doc.on.clipboard.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
        let tint: Color = switch outcome {
        case .pasted: .green
        case .copiedSecureInput: .orange
        case .copiedNoAccessibility, .copiedOnly: .blue
        case .failed: .red
        }
        let latencyText = String(format: "%.0f ms", entry.timing.totalMs)

        return HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(outcome.badgeText)
                .font(.callout.weight(.medium))
            Text("· \(latencyText)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: tint.opacity(0.12), in: .capsule)
    }

    private func errorCapsule(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.callout)
                .lineLimit(2)
            Button("Dismiss", systemImage: "xmark") {
                coordinator.dismissHUD()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: Color.red.opacity(0.14), in: .capsule)
    }
}

struct LiveWaveformStrip: View {
    let coordinator: DictationCoordinator

    var body: some View {
        WaveformStripView(levels: coordinator.audioLevels)
    }
}

struct WaveformStripView: View {
    let levels: [Float]

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(.primary.opacity(0.86))
                    .frame(width: 3.5, height: max(4, CGFloat(level) * 20))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live microphone waveform")
    }
}

private extension View {
    @ViewBuilder
    func applySurfaceGlass<S: Shape>(reduceTransparency: Bool, tint: Color?, in shape: S) -> some View {
        if reduceTransparency {
            self
                .background(.regularMaterial, in: shape)
                .overlay(shape.stroke(.primary.opacity(0.14), lineWidth: 1))
        } else if let tint {
            self.glassEffect(.regular.tint(tint), in: shape)
        } else {
            self.glassEffect(.regular, in: shape)
        }
    }
}

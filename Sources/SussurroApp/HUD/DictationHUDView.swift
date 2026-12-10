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
            if coordinator.phase.isHUDVisible || coordinator.pendingDictionarySuggestion != nil {
                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 8) {
                        if case let .recording(_, _, preview) = coordinator.phase,
                           let preview, !preview.isEmpty,
                           coordinator.settings.hudPosition == .bottomCenter {
                            previewBubble(text: preview)
                        }

                        if coordinator.phase.isHUDVisible {
                            mainRow
                        }

                        if let suggestion = coordinator.pendingDictionarySuggestion {
                            dictionarySuggestionCapsule(suggestion)
                                .glassEffectID("hud-dict-suggestion", in: glassNamespace)
                        }

                        if case let .recording(_, _, preview) = coordinator.phase,
                           let preview, !preview.isEmpty,
                           coordinator.settings.hudPosition == .topCenter {
                            previewBubble(text: preview)
                        }
                    }
                    .padding(8)
                    .onGeometryChange(for: CGSize.self) { proxy in
                        proxy.size
                    } action: { newSize in
                        onContentSizeChange(newSize)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: coordinator.phase)
                .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88), value: coordinator.pendingDictionarySuggestion)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .background(.clear)
    }

    @ViewBuilder
    private var mainRow: some View {
        switch coordinator.phase {
        case .idle:
            EmptyView()

        case .loadingModel:
            statusCapsule(
                icon: "cpu",
                tint: .blue,
                title: "Warming Metal Engine…",
                showSpinner: true
            )
            .glassEffectID("hud-main", in: glassNamespace)

        case let .recording(handsFree, startedAt, _):
            HStack(spacing: 10) {
                recordingCapsule(startedAt: startedAt)
                    .glassEffectID("hud-main", in: glassNamespace)

                if handsFree {
                    handsFreeActionsCapsule
                        .glassEffectID("hud-actions", in: glassNamespace)
                }
            }

        case let .transcribing(progress):
            HStack(spacing: 10) {
                transcribingProgressCapsule(progress: progress)
                    .glassEffectID("hud-main", in: glassNamespace)

                transcribingActionsCapsule
                    .glassEffectID("hud-actions", in: glassNamespace)
            }

        case .polishing:
            statusCapsule(
                icon: "sparkles",
                tint: .teal,
                title: "Polishing with Apple Intelligence…",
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

    private func recordingCapsule(startedAt: Date) -> some View {
        HStack(spacing: 10) {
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
                    .frame(minWidth: 34, alignment: .trailing)
            }

            Text(coordinator.settings.language.shortBadge)
                .font(.caption2.monospaced().weight(.semibold))
                .frame(minWidth: 28)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.primary.opacity(0.08), in: .capsule)
        }
        .frame(minHeight: 40)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: nil, interactive: false, in: .capsule)
    }

    private var handsFreeActionsCapsule: some View {
        HStack(spacing: 6) {
            Button("Stop Recording", systemImage: "stop.fill") {
                coordinator.stopRecording()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.red)
            .frame(width: 26, height: 26)
            .help("Stop and transcribe")

            Divider()
                .frame(height: 16)

            Button("Cancel Recording", systemImage: "xmark") {
                coordinator.cancelRecording()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .frame(width: 26, height: 26)
            .help("Cancel dictation")
        }
        .frame(minHeight: 40)
        .padding(.horizontal, 10)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: nil, interactive: true, in: .capsule)
    }

    private func transcribingProgressCapsule(progress: TranscriptionProgress) -> some View {
        let pct = Int((progress.fractionCompleted * 100.0).rounded())
        let etaText = progress.estimatedRemainingSeconds.map { sec -> String in
            let s = max(1, Int(sec.rounded()))
            return s >= 60 ? String(format: "%dm%02ds", s / 60, s % 60) : "\(s)s"
        }

        return HStack(spacing: 10) {
            ProgressView(value: progress.fractionCompleted, total: 1.0)
                .progressViewStyle(.linear)
                .frame(width: 72)

            Text(progress.sourceName == "Microphone" ? "Transcrevendo…" : "\(pct)%")
                .font(.callout.monospacedDigit().weight(.medium))
                .frame(minWidth: progress.sourceName == "Microphone" ? nil : 38, alignment: .trailing)

            // Fixed minimum widths keep the capsule from jittering as digits change.
            if progress.speedRTFX > 0 {
                Text(String(format: "%.0fx", progress.speedRTFX))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 30, alignment: .trailing)
            }

            if let etaText {
                Text("~\(etaText)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 46, alignment: .trailing)
            }
        }
        .frame(minHeight: 40)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: Color.indigo.opacity(0.14), interactive: false, in: .capsule)
    }

    private var transcribingActionsCapsule: some View {
        HStack(spacing: 6) {
            Button("Abrir Estúdio", systemImage: "macwindow") {
                coordinator.showLiveStudio()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.primary)
            .frame(width: 26, height: 26)
            .help("Abrir janela de acompanhamento ao vivo")

            Divider()
                .frame(height: 16)

            Button("Cancelar Transcrição", systemImage: "xmark") {
                coordinator.cancelTranscription()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.red)
            .frame(width: 26, height: 26)
            .help("Cancelar transcrição")
        }
        .frame(minHeight: 40)
        .padding(.horizontal, 10)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: nil, interactive: true, in: .capsule)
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
            // 20pt matches the 40pt-tall capsules so morphs keep a consistent corner radius.
            .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: nil, interactive: false, in: .rect(cornerRadius: 20))
            .glassEffectID("hud-preview", in: glassNamespace)
    }

    private func statusCapsule(
        icon: String,
        tint: Color,
        title: String,
        showSpinner: Bool
    ) -> some View {
        HStack(spacing: 10) {
            if showSpinner {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
            } else {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .frame(width: 16, height: 16)
            }
            Text(title)
                .font(.callout.weight(.medium))
                .lineLimit(1)
        }
        .frame(minHeight: 40)
        .padding(.horizontal, 14)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: tint.opacity(0.14), interactive: false, in: .capsule)
    }

    private func resultCapsule(entry: HistoryEntry, outcome: PasteOutcome) -> some View {
        let icon: String = switch outcome {
        case .pasted: "checkmark.circle.fill"
        case .copiedSecureInput: "lock.shield.fill"
        case .copiedFocusChanged: "macwindow.badge.plus"
        case .copiedNotEditableTarget: "cursorarrow.click.badge.clock"
        case .copiedNoAccessibility, .copiedOnly: "doc.on.clipboard.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
        let tint: Color = switch outcome {
        case .pasted: .green
        case .copiedSecureInput, .copiedFocusChanged, .copiedNotEditableTarget: .orange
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
        .frame(minHeight: 40)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: tint.opacity(0.12), interactive: false, in: .capsule)
    }

    private func dictionarySuggestionCapsule(_ suggestion: DictionaryCorrectionSuggestion) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "text.book.closed.fill")
                .foregroundStyle(.teal)
            Text("Aprender \"\(suggestion.heard)\" → \"\(suggestion.corrected)\"?")
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Button("Save Dictionary Rule", systemImage: "checkmark") {
                coordinator.acceptPendingDictionarySuggestion()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.green)
            .help("Adicionar ao dicionário")
            Button("Dismiss Suggestion", systemImage: "xmark") {
                coordinator.dismissPendingDictionarySuggestion()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Dispensar")
        }
        .frame(minHeight: 34)
        .padding(.horizontal, 12)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: Color.teal.opacity(0.12), interactive: true, in: .capsule)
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
        .frame(minHeight: 40)
        .padding(.horizontal, 14)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: Color.red.opacity(0.14), interactive: true, in: .capsule)
    }
}

private extension View {
    @ViewBuilder
    func applySurfaceGlass<S: Shape>(
        reduceTransparency: Bool,
        tint: Color?,
        interactive: Bool,
        in shape: S
    ) -> some View {
        if reduceTransparency {
            self
                .background(.regularMaterial, in: shape)
                .overlay(shape.stroke(.primary.opacity(0.14), lineWidth: 1))
        } else {
            let tinted: Glass = tint.map { .regular.tint($0) } ?? .regular
            self.glassEffect(interactive ? tinted.interactive() : tinted, in: shape)
        }
    }
}

import SussurroCore
import SwiftUI

struct DictationHUDView: View {
    /// Transparent margin around the HUD stack so the caret pill's blurred ambient glow never clips at the
    /// borderless panel edge. HUDPanelController offsets placement by this value to keep the visible pill fixed.
    static let glowSafePadding: CGFloat = 22

    let coordinator: DictationCoordinator
    var onContentSizeChange: (CGSize) -> Void = { _ in }

    @Namespace private var glassNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let position = coordinator.settings.hudPosition
        let isNearCursorWithAnchor = position == .nearCursor && coordinator.activeCaretAnchor != nil
        let alignment: Alignment = if isNearCursorWithAnchor {
            .bottomLeading
        } else if position == .topCenter {
            .top
        } else {
            .bottom
        }
        let liveTranscript = resolvedLiveTranscript

        ZStack(alignment: alignment) {
            if coordinator.phase.isHUDVisible || coordinator.pendingDictionarySuggestion != nil {
                GlassEffectContainer(spacing: 10) {
                    VStack(alignment: isNearCursorWithAnchor ? .leading : .center, spacing: 8) {
                        if !isNearCursorWithAnchor,
                           let liveTranscript, !liveTranscript.isEmpty,
                           position == .bottomCenter || position == .nearCursor {
                            previewBubble(transcript: liveTranscript)
                        }

                        if coordinator.phase.isHUDVisible {
                            mainRow(isNearCursor: position == .nearCursor, liveTranscript: liveTranscript)
                        }

                        if let suggestion = coordinator.pendingDictionarySuggestion {
                            dictionarySuggestionCapsule(suggestion)
                                .glassEffectID("hud-dict-suggestion", in: glassNamespace)
                        }

                        if !isNearCursorWithAnchor,
                           let liveTranscript, !liveTranscript.isEmpty,
                           position == .topCenter {
                            previewBubble(transcript: liveTranscript)
                        }
                    }
                    .padding(Self.glowSafePadding)
                    .onGeometryChange(for: CGSize.self) { proxy in
                        proxy.size
                    } action: { newSize in
                        onContentSizeChange(newSize)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86), value: coordinator.phase.hudAnimationKey)
                .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88), value: liveTranscript == nil)
                .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88), value: coordinator.pendingDictionarySuggestion)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .background(.clear)
    }

    private var resolvedLiveTranscript: LivePreviewTranscript? {
        guard case let .recording(_, _, preview) = coordinator.phase else { return nil }
        if let stabilized = coordinator.livePreviewTranscript, !stabilized.isEmpty {
            return stabilized.windowed(maxCharacters: 140)
        }
        if let preview, !preview.isEmpty {
            return LivePreviewTranscript(confirmed: "", volatile: preview).windowed(maxCharacters: 140)
        }
        return nil
    }

    @ViewBuilder
    private func mainRow(isNearCursor: Bool, liveTranscript: LivePreviewTranscript?) -> some View {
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
                if isNearCursor, let liveTranscript, !liveTranscript.isEmpty {
                    liveDictationCapsule(transcript: liveTranscript)
                        .glassEffectID("hud-main", in: glassNamespace)
                } else {
                    recordingCapsule(startedAt: startedAt)
                        .glassEffectID("hud-main", in: glassNamespace)
                }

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
            Image(systemName: "mic.fill")
                .font(.headline)
                .foregroundStyle(.red)
                .accessibilityLabel("Gravando")

            LiveWaveformStrip(coordinator: coordinator)
                .frame(width: 82, height: 22)

            TimelineView(.periodic(from: startedAt, by: 0.5)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                Text(String(format: "%d:%02d", elapsed / 60, elapsed % 60))
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(minWidth: 34, alignment: .trailing)
            }

            Divider().frame(height: 16)
            Text(coordinator.settings.language.shortBadge)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 28)
        }
        .frame(minHeight: 40)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: nil, interactive: false, in: .capsule)
    }

    private var handsFreeActionsCapsule: some View {
        HStack(spacing: 6) {
            Button("Parar gravação", systemImage: "stop.fill") {
                coordinator.stopRecording()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.red)
            .frame(width: 30, height: 30)
            .help("Parar e transcrever")

            Divider()
                .frame(height: 16)

            Button("Cancelar gravação", systemImage: "xmark") {
                coordinator.cancelRecording()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .frame(width: 30, height: 30)
            .help("Cancelar ditado")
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
                .accessibilityLabel(progress.stage.displayLabel)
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
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: Color.accentColor.opacity(0.12), interactive: false, in: .capsule)
    }

    private var transcribingActionsCapsule: some View {
        HStack(spacing: 6) {
            Button("Abrir Estúdio", systemImage: "macwindow") {
                coordinator.showLiveStudio()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.primary)
            .frame(width: 30, height: 30)
            .help("Abrir janela de acompanhamento ao vivo")

            Divider()
                .frame(height: 16)

            Button("Cancelar Transcrição", systemImage: "xmark") {
                coordinator.cancelTranscription()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.red)
            .frame(width: 30, height: 30)
            .help("Cancelar transcrição")
        }
        .frame(minHeight: 40)
        .padding(.horizontal, 10)
        .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: nil, interactive: true, in: .capsule)
    }

    /// Apple Intelligence caret pill. A single 22pt continuous rounded rect with `minHeight: 44` renders as a true
    /// capsule on one line and as a smooth 22pt-radius card on two lines, so the 1→2 line growth never swaps shapes.
    /// Rim, specular highlight, AFM sheen and ambient glow are overlay/background only: they never change layout.
    private func liveDictationCapsule(transcript: LivePreviewTranscript) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let isRefining = coordinator.isLiveAFMRefining
        let refiningValue: String = isRefining ? "Revisando com Apple Intelligence" : ""
        return Text(twoToneAttributedString(for: transcript))
            .font(.title3.weight(.medium))
            .lineLimit(2)
            .truncationMode(.head)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(minHeight: 44, alignment: .leading)
            .frame(maxWidth: 460, alignment: .leading)
            .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: nil, interactive: false, in: shape)
            .overlay { liveCapsuleRim(in: shape, isRefining: isRefining) }
            .background {
                if isRefining { liveCapsuleAmbientGlow(in: shape).transition(.opacity.animation(refinementSpring)) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(transcript.fullText)
            .accessibilityValue(refiningValue)
    }

    /// Fades the refinement rim, sheen and glow on their own, because refinement can start and end
    /// with nothing else on the HUD animating. The capsule's size does not follow this.
    private var refinementSpring: Animation? {
        reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86)
    }

    @ViewBuilder
    private func liveCapsuleRim(in shape: RoundedRectangle, isRefining: Bool) -> some View {
        if reduceTransparency {
            // applySurfaceGlass already draws a crisp 1pt border on solid material; only accent it while AFM refines.
            if isRefining {
                shape.strokeBorder(HUDIntelligencePalette.periwinkle, lineWidth: 1.5)
                    .allowsHitTesting(false)
                    .transition(.opacity.animation(refinementSpring))
            }
        } else {
            ZStack {
                // Soft specular inner highlight: bright top edge fading out by mid-height.
                shape.inset(by: 1)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.55), Color.white.opacity(0)],
                            startPoint: .top,
                            endPoint: .center
                        ),
                        lineWidth: 1
                    )

                // Iridescent Apple Intelligence rim (ice-cyan → periwinkle → lavender).
                shape.strokeBorder(HUDIntelligencePalette.rim, lineWidth: 1)
                    .animation(refinementSpring) { $0.opacity(isRefining ? 0.95 : 0) }

                // AFM refinement sheen: mounted only while refining, never under Reduce Motion.
                if isRefining, !reduceMotion {
                    TimelineView(.animation) { context in
                        let period = 2.2
                        let phase = context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: period) / period
                        shape.strokeBorder(
                            AngularGradient(
                                gradient: HUDIntelligencePalette.sheen,
                                center: .center,
                                angle: .degrees(phase * 360)
                            ),
                            lineWidth: 1.5
                        )
                    }
                    .transition(.opacity.animation(refinementSpring))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Diffused cyan→lavender glow beneath the pill. Blur spill (~2× radius) plus offset stays inside
    /// `glowSafePadding`, so the borderless panel never clips it.
    @ViewBuilder
    private func liveCapsuleAmbientGlow(in shape: RoundedRectangle) -> some View {
        if !reduceTransparency {
            shape.fill(HUDIntelligencePalette.rim)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .offset(y: 3)
                .blur(radius: 9)
                .opacity(0.4)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func previewBubble(transcript: LivePreviewTranscript) -> some View {
        Text(twoToneAttributedString(for: transcript))
            .font(.callout.weight(.medium))
            .lineLimit(3)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 460, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .accessibilityLabel(transcript.fullText)
            // 20pt matches the 40pt-tall capsules so morphs keep a consistent corner radius.
            .applySurfaceGlass(reduceTransparency: reduceTransparency, tint: nil, interactive: false, in: .rect(cornerRadius: 20))
            .glassEffectID("hud-preview", in: glassNamespace)
    }

    private func twoToneAttributedString(for transcript: LivePreviewTranscript) -> AttributedString {
        var result = AttributedString()
        if !transcript.confirmed.isEmpty {
            var confirmedAttr = AttributedString(transcript.confirmed)
            confirmedAttr.foregroundColor = .primary
            result.append(confirmedAttr)
        }
        let sep = transcript.separatorBetweenParts
        if !sep.isEmpty {
            var sepAttr = AttributedString(sep)
            sepAttr.foregroundColor = .primary.opacity(0.45)
            result.append(sepAttr)
        }
        if !transcript.volatile.isEmpty {
            var volatileAttr = AttributedString(transcript.volatile)
            volatileAttr.foregroundColor = .primary.opacity(0.45)
            result.append(volatileAttr)
        }
        return result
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
        case .insertedDirectly, .pasted: "checkmark.circle.fill"
        case .savedToHistory: "clock.arrow.circlepath"
        case .copiedSecureInput: "lock.shield.fill"
        case .copiedFocusChanged: "macwindow.badge.plus"
        case .copiedNotEditableTarget: "cursorarrow.click.badge.clock"
        case .copiedNoAccessibility, .copiedOnly: "doc.on.clipboard.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
        let tint: Color = switch outcome {
        case .insertedDirectly, .pasted: .green
        case .copiedSecureInput, .copiedFocusChanged, .copiedNotEditableTarget: .orange
        case .copiedNoAccessibility, .copiedOnly, .savedToHistory: .blue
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
            Button("Salvar no dicionário", systemImage: "checkmark") {
                coordinator.acceptPendingDictionarySuggestion()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.green)
            .help("Adicionar ao dicionário")
            Button("Dispensar sugestão", systemImage: "xmark") {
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
            Button("Dispensar", systemImage: "xmark") {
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

/// Apple Intelligence rim palette from the reference: #64D2FF → #8FA8FF → #C4A5FF.
private enum HUDIntelligencePalette {
    static var iceCyan: Color { Color(red: 100 / 255, green: 210 / 255, blue: 255 / 255) }
    static var periwinkle: Color { Color(red: 143 / 255, green: 168 / 255, blue: 255 / 255) }
    static var lavender: Color { Color(red: 196 / 255, green: 165 / 255, blue: 255 / 255) }

    static var rim: LinearGradient {
        LinearGradient(colors: [iceCyan, periwinkle, lavender], startPoint: .leading, endPoint: .trailing)
    }

    /// Narrow travelling highlight for the rotating AFM sheen; transparent for most of the sweep.
    static var sheen: Gradient {
        Gradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: iceCyan.opacity(0.95), location: 0.1),
            .init(color: lavender.opacity(0.95), location: 0.22),
            .init(color: .clear, location: 0.34),
            .init(color: .clear, location: 1),
        ])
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

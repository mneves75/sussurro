import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

/// Hex-inspired calm single-screen Home supporting compact (iPhone) and two-column regular (iPad) layouts.
struct HexHomeIOSView: View {
    @Bindable var model: AppModel
    @State private var showFileImporter = false
    @State private var showCopiedToast = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        NavigationStack {
            ScrollView {
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 24) {
                        leftColumn.frame(maxWidth: 460)
                        rightColumn.frame(maxWidth: 460)
                    }
                    .frame(maxWidth: 960)
                    .padding(24)
                    .frame(maxWidth: .infinity)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: showsLivePill)
                } else {
                    VStack(spacing: 18) {
                        leftColumn
                        rightColumn
                    }
                    // Scoped here (not on the hero card) so siblings below the card reflow smoothly with the pill.
                    .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: showsLivePill)
                    .frame(maxWidth: 500)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: AppModel.Destination.self) { dest in
                switch dest {
                case .history:
                    HistoryIOSView(model: model)
                case .dictation:
                    DictationSettingsIOSView(model: model)
                case .keyboard:
                    KeyboardSettingsIOSView(model: model)
                case .privacySync:
                    CompanionSettingsIOSView(model: model)
                case .labsDiagnostics:
                    Phase0DiagnosticsView(model: model)
                case .modelManager:
                    ModelManagerIOSView(model: model)
                }
            }
            .sheet(isPresented: $model.showSetupSheet) {
                SetupSheetIOSView(model: model)
            }
            .sheet(isPresented: $model.showAcknowledgementsSheet) {
                AcknowledgementsIOSView(uiLanguage: model.uiLanguage)
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.audio, .movie]) { result in
                if case let .success(url) = result {
                    Task { await model.importAndTranscribeFile(url: url) }
                }
            }
            .onAppear { model.startSetupMonitoring() }
            .onDisappear { model.stopSetupMonitoring() }
        }
    }

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            homeHeader

            if let banner = model.handoffBanner {
                HStack {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                    Text(banner)
                        .font(.footnote)
                    Spacer()
                    Button {
                        model.handoffBanner = nil
                    } label: {
                        Label(L10n.close(l), systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .font(.caption)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }

            heroDictateCard

            if model.showSwipeBackCue {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text(L10n.swipeBackCue(l))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }

            if !model.lastTranscript.isEmpty {
                latestTranscriptCard
            }

            modelStatusCard
        }
    }

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                navRow(
                    dest: .history,
                    icon: "clock.arrow.trianglehead.counterclockwise.rotate.90",
                    color: .blue,
                    title: L10n.historyTitle(l),
                    subtitle: L10n.historySubtitle(l, count: model.history.count)
                )
                Divider().padding(.leading, 48)
                navRow(
                    dest: .dictation,
                    icon: "waveform",
                    color: .indigo,
                    title: L10n.dictationTitle(l),
                    subtitle: L10n.dictationSubtitle(l, style: model.formatting.style, lang: model.selectedLanguage)
                )
                Divider().padding(.leading, 48)
                navRow(
                    dest: .keyboard,
                    icon: "keyboard",
                    color: .teal,
                    title: L10n.keyboardTitle(l),
                    subtitle: L10n.keyboardSubtitle(l, mode: model.keyboardPrefs.presentationMode, theme: model.keyboardPrefs.theme)
                )
                Divider().padding(.leading, 48)
                navRow(
                    dest: .privacySync,
                    icon: "lock.shield",
                    color: .green,
                    title: L10n.privacySyncTitle(l),
                    subtitle: L10n.privacySyncSubtitle(l)
                )
                Divider().padding(.leading, 48)
                navRow(
                    dest: .labsDiagnostics,
                    icon: "flask",
                    color: .orange,
                    title: L10n.labsDiagnosticsTitle(l),
                    subtitle: L10n.labsDiagnosticsSubtitle(l)
                )
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))

            // App Interface Language + Utilities
            VStack(spacing: 0) {
                HStack {
                    Label(L10n.interfaceLanguageLabel(l), systemImage: "globe")
                        .font(.subheadline)
                    Spacer()
                    Picker(L10n.interfaceLanguageLabel(l), selection: Binding(
                        get: { model.uiLanguage },
                        set: { model.setUILanguage($0) }
                    )) {
                        ForEach(AppUILanguage.allCases) { option in
                            Text(option.displayName(in: l)).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider().padding(.leading, 14)

                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    utilityRowLabel(title: L10n.iosSettings(l), icon: "arrow.up.forward.app")
                }
                .buttonStyle(.plain)

                Divider().padding(.leading, 14)

                Button {
                    model.resetOnboarding()
                } label: {
                    utilityRowLabel(title: L10n.runSetupAgain(l), icon: "arrow.counterclockwise")
                }
                .buttonStyle(.plain)

                Divider().padding(.leading, 14)

                Button {
                    model.showAcknowledgementsSheet = true
                } label: {
                    utilityRowLabel(title: L10n.acknowledgements(l), icon: "doc.text")
                }
                .buttonStyle(.plain)
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var homeHeader: some View {
        HStack(alignment: .center) {
            Text(L10n.appName())
                .font(.largeTitle.bold())

            Spacer()

            headerStatusPill
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var headerStatusPill: some View {
        if model.isRecording {
            pillButton(
                label: L10n.recordingPill(l),
                systemImage: "record.circle.fill",
                tint: .red
            ) {
                Task { await model.toggleRecording() }
            }
        } else if model.warmRemainingSeconds > 0 {
            pillButton(
                label: L10n.warmPill(l, remainingSeconds: model.warmRemainingSeconds),
                systemImage: "mic.fill",
                tint: .orange
            ) {
                model.setWarmDuration(.off)
            }
        } else if model.missingSetupCount > 0 {
            pillButton(
                label: L10n.finishSetupPill(l, remaining: model.missingSetupCount),
                systemImage: "exclamationmark.circle.fill",
                tint: .amberBadge
            ) {
                model.showSetupSheet = true
            }
        } else {
            pillButton(
                label: L10n.readyPill(l),
                systemImage: "checkmark.circle.fill",
                tint: .green
            ) {
                model.showSetupSheet = true
            }
        }
    }

    @ViewBuilder
    private func pillButton(label: String, systemImage: String, tint: Color, action: @escaping () -> Void) -> some View {
        let content = HStack(spacing: 6) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(label)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(minWidth: 44, minHeight: 36)

        Button(action: action) {
            if #available(iOS 26.0, *), !reduceTransparency {
                content.glassEffect(.regular.interactive(), in: Capsule())
            } else {
                content.background(.regularMaterial, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var heroDictateCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Picker("", selection: Binding(
                    get: { model.formatting.style },
                    set: {
                        model.formatting.style = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(DictationStyle.allCases) { s in
                        Text(L10n.styleName(s, l)).tag(s)
                    }
                }
                .pickerStyle(.menu)

                Picker("", selection: Binding(
                    get: { model.selectedLanguage },
                    set: {
                        model.selectedLanguage = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(SupportedLanguage.allCases) { lang in
                        Text(lang.shortBadge).tag(lang)
                    }
                }
                .pickerStyle(.menu)

                Spacer()

                Button {
                    showFileImporter = true
                } label: {
                    Label(L10n.importAudio(l), systemImage: "waveform.badge.plus")
                        .font(.caption.weight(.medium))
                }
                .disabled(model.isRecording || model.isTranscribing)
            }

            // Reserve fixed 28pt waveform height at all times so Dictate/Stop causes zero vertical shift.
            WaveformStripIOSView(levels: model.audioLevels, uiLanguage: l)
                .opacity(model.isRecording ? 1.0 : 0.25)

            let effectiveStatus = model.statusText.isEmpty
                ? (model.bundledModelReady
                    ? L10n.readyPill(l)
                    : L10n.appleSpeechFallbackSubtitle(l))
                : model.statusText

            let dictateChrome = HStack(spacing: 12) {
                Image(systemName: model.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                    .font(.title2)
                    .foregroundStyle(model.isRecording ? .red : .accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        model.isRecording
                            ? L10n.stopCTA(l)
                            : (model.isTranscribing ? L10n.transcribingPill(l) : L10n.dictateCTA(l))
                    )
                    .font(.headline)
                    Text(effectiveStatus)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                ProgressView()
                    .opacity(model.isTranscribing ? 1.0 : 0.0)
                    .accessibilityHidden(!model.isTranscribing)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)

            Button {
                Task { await model.toggleRecording() }
            } label: {
                if #available(iOS 26.0, *), !reduceTransparency {
                    dictateChrome.glassEffect(.regular.interactive(), in: Capsule())
                } else {
                    dictateChrome.background(.regularMaterial, in: Capsule())
                }
            }
            .buttonStyle(.plain)
            .disabled(model.isTranscribing)
            .animation(reduceMotion ? nil : .snappy, value: model.isRecording)

            // Below the Dictate/Stop button so its appearance never moves the button under the finger.
            if showsLivePill {
                livePreviewPill
                    .transition(.opacity)
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private var showsLivePill: Bool {
        model.isRecording || model.livePreviewTranscript != nil
    }

    /// Apple Intelligence live dictation pill. It sits in scrolling card content, so it uses material plus an
    /// iridescent rim and glow rather than `.glassEffect()` (Liquid Glass stays on floating controls only).
    private var livePreviewPill: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let transcript: LivePreviewTranscript? = model.livePreviewTranscript.flatMap {
            $0.isEmpty ? nil : $0.windowed(maxCharacters: 140)
        }
        let isRefining = model.isLiveAFMRefining
        let spokenValue = transcript?.fullText ?? L10n.listeningStatus(l)
        let a11yValue = isRefining ? "\(spokenValue), \(L10n.liveRefiningA11yValue(l))" : spokenValue

        return ZStack(alignment: .topLeading) {
            // Hidden two-line sizer: reserves full height from the first frame (scales with Dynamic Type),
            // so words arriving or wrapping never shift the layout.
            Text(verbatim: "A\nA")
                .hidden()
                .accessibilityHidden(true)

            if let transcript {
                Text(livePillAttributedString(for: transcript))
                    .lineLimit(2)
                    .truncationMode(.head)
            } else {
                Text(L10n.listeningStatus(l))
                    .foregroundStyle(Color.primary.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .font(.body.weight(.medium))
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background { livePillSurface(in: shape) }
        .background { livePillAmbientGlow(in: shape) }
        .overlay { livePillRim(in: shape, isRefining: isRefining) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.liveDictationA11yLabel(l))
        .accessibilityValue(a11yValue)
        .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder
    private func livePillSurface(in shape: RoundedRectangle) -> some View {
        if reduceTransparency {
            shape.fill(Color(uiColor: .tertiarySystemGroupedBackground))
        } else {
            shape.fill(.thinMaterial)
        }
    }

    @ViewBuilder
    private func livePillRim(in shape: RoundedRectangle, isRefining: Bool) -> some View {
        if reduceTransparency {
            // Solid surface + crisp border; accent the border only while Apple Intelligence refines.
            shape.strokeBorder(
                isRefining ? LiveDictationPalette.periwinkle : Color.primary.opacity(0.14),
                lineWidth: isRefining ? 1.5 : 1
            )
            .allowsHitTesting(false)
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

                shape.strokeBorder(LiveDictationPalette.rim, lineWidth: 1)
                    .opacity(isRefining ? 0.95 : 0.6)

                // AFM refinement sheen: mounted only while refining, never under Reduce Motion.
                if isRefining, !reduceMotion {
                    TimelineView(.animation) { context in
                        let period = 2.2
                        let phase = context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: period) / period
                        shape.strokeBorder(
                            AngularGradient(
                                gradient: LiveDictationPalette.sheen,
                                center: .center,
                                angle: .degrees(phase * 360)
                            ),
                            lineWidth: 1.5
                        )
                    }
                    .transition(.opacity)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func livePillAmbientGlow(in shape: RoundedRectangle) -> some View {
        if !reduceTransparency {
            shape.fill(LiveDictationPalette.rim)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                // Tighter than macOS: spill must stay within the hero card's 14pt padding.
                .offset(y: 2)
                .blur(radius: 6)
                .opacity(0.35)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Two-tone live text: stabilized (AFM-refined) prefix at full contrast, volatile tail muted.
    private func livePillAttributedString(for transcript: LivePreviewTranscript) -> AttributedString {
        var result = AttributedString()
        if !transcript.confirmed.isEmpty {
            var confirmed = AttributedString(transcript.confirmed)
            confirmed.foregroundColor = Color.primary
            result.append(confirmed)
        }
        let tail = transcript.separatorBetweenParts + transcript.volatile
        if !tail.isEmpty {
            var volatile = AttributedString(tail)
            volatile.foregroundColor = Color.primary.opacity(0.45)
            result.append(volatile)
        }
        return result
    }

    private var latestTranscriptCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.latestTranscript(l))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    ClipboardManager.writeText(model.lastTranscript)
                    showCopiedToast = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        showCopiedToast = false
                    }
                } label: {
                    Label(showCopiedToast ? L10n.copied(l) : L10n.copy(l), systemImage: showCopiedToast ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                ShareLink(item: model.lastTranscript) {
                    Label(L10n.share(l), systemImage: "square.and.arrow.up")
                        .font(.caption)
                }
            }

            Text(model.lastTranscript)
                .font(.body)
                .textSelection(.enabled)
                .lineLimit(6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var modelStatusCard: some View {
        NavigationLink(value: AppModel.Destination.modelManager) {
            HStack(spacing: 12) {
                Image(systemName: "cpu")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.speechModelTitle(l))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(modelSummarySubtitle)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(minHeight: 44)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var modelSummarySubtitle: String {
        if let companion = model.pairedCompanion, model.companionPreference != .localOnly {
            return L10n.companionSubtitle(l, macName: companion.serverName)
        }
        if model.bundledModelReady {
            return L10n.bundledModelSubtitle(l, sizeMB: model.bundledModelSizeMB)
        }
        if CohereCoreMLModelStore.installed() != nil {
            return L10n.coreMLSubtitle(l)
        }
        return L10n.appleSpeechFallbackSubtitle(l)
    }

    private func navRow(
        dest: AppModel.Destination,
        icon: String,
        color: Color,
        title: String,
        subtitle: String
    ) -> some View {
        NavigationLink(value: dest) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(color, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    private func utilityRowLabel(title: String, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .foregroundStyle(.primary)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

private extension Color {
    static let amberBadge = Color.orange
}

/// Apple Intelligence rim palette (matches the macOS caret pill): #64D2FF → #8FA8FF → #C4A5FF.
private enum LiveDictationPalette {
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

struct AcknowledgementsIOSView: View {
    let uiLanguage: AppUILanguage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("cohere-metal", value: "MIT License")
                    LabeledContent("Cohere Transcribe 2.0 Nano", value: "Apache 2.0")
                    LabeledContent("anomalyco/hex", value: "MIT License")
                } footer: {
                    Text(
                        uiLanguage.resolvedIsPortuguese
                            ? "Processamento 100% local com Apple Metal 4, Core ML / Neural Engine e SpeechAnalyzer."
                            : "100% local processing built with Apple Metal 4, Core ML / Neural Engine, and SpeechAnalyzer."
                    )
                }
            }
            .navigationTitle(L10n.acknowledgements(uiLanguage))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.done(uiLanguage)) { dismiss() }
                }
            }
        }
    }
}

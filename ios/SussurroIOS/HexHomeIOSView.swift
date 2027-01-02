import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

/// Keep the capture control within reach while the transcript and settings scroll.
struct HexHomeIOSView: View {
    @Bindable var model: AppModel
    @State private var showFileImporter = false
    @State private var share: TranscriptShare?
    @State private var capturePending = false
    @State private var captureCompleted = false
    @State private var showProgress = false
    @Namespace private var aboutTransition
    private let cardRadius: CGFloat = 24
    private let cardInset: CGFloat = 18
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    if sizeClass == .regular && !textSize.isAccessibilitySize {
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
                .onChange(of: model.statusText) {
                    if model.isRecording || model.isTranscribing || model.lastTranscript.isEmpty {
                        proxy.scrollTo(HomeAnchor.capture, anchor: .top)
                    }
                }
                .onChange(of: model.lastTranscript) {
                    if !model.lastTranscript.isEmpty {
                        proxy.scrollTo(HomeAnchor.transcript, anchor: .center)
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(L10n.appName())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(aboutTitle, systemImage: "info.circle") { model.showAcknowledgementsSheet = true }
                        .matchedTransitionSource(id: "about", in: aboutTransition)
                        .accessibilityIdentifier("home.about")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.importAudio(l), systemImage: "waveform.badge.plus") { showFileImporter = true }
                        .disabled(model.isRecording || model.isTranscribing)
                }
            }
            .safeAreaBar(edge: .bottom) {
                recordButton
                    .frame(maxWidth: 460)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(Color(uiColor: .systemGroupedBackground))
            }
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
            .sheet(item: $share) { $0 }
            .sheet(isPresented: $model.showSetupSheet) {
                SetupSheetIOSView(model: model)
            }
            .sheet(isPresented: $model.showAcknowledgementsSheet) {
                if reduceMotion {
                    AboutIOSView(uiLanguage: l)
                } else {
                    AboutIOSView(uiLanguage: l)
                        .navigationTransition(.zoom(sourceID: "about", in: aboutTransition))
                }
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.audio, .movie]) { result in
                if case let .success(url) = result {
                    Task { await model.importAndTranscribeFile(url: url) }
                }
            }
        }
    }

    private enum HomeAnchor { case capture, transcript }

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let banner = model.handoffBanner {
                HStack {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                    Text(banner)
                        .font(.footnote)
                    Spacer()
                    Button {
                        model.dismissHandoffBanner()
                    } label: {
                        Label(L10n.close(l), systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .font(.caption)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(QuietPressStyle())
                }
                .padding(12)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            }

            heroDictateCard.id(HomeAnchor.capture)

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
                latestTranscriptCard.id(HomeAnchor.transcript)
            }

            modelStatusCard
        }
    }

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(l.resolvedIsPortuguese ? "Biblioteca e ajustes" : "Library and settings")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                navRow(
                    dest: .history,
                    icon: "clock.arrow.circlepath",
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
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Label(L10n.interfaceLanguageLabel(l), systemImage: "globe")
                            .font(.subheadline)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        interfaceLanguagePicker
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Label(L10n.interfaceLanguageLabel(l), systemImage: "globe")
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        interfaceLanguagePicker
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 44)

                Divider().padding(.leading, 14)

                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    utilityRowLabel(title: L10n.iosSettings(l), icon: "arrow.up.forward.app")
                }
                .buttonStyle(QuietPressStyle())

                Divider().padding(.leading, 14)

                Button {
                    model.resetOnboarding()
                } label: {
                    utilityRowLabel(title: L10n.runSetupAgain(l), icon: "arrow.counterclockwise")
                }
                .buttonStyle(QuietPressStyle())

            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var aboutTitle: String {
        l.resolvedIsPortuguese ? "Sobre o Sussurro" : "About Sussurro"
    }

    private var interfaceLanguagePicker: some View {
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

    @ViewBuilder
    private var headerStatusPill: some View {
        if model.isRecording {
            pillButton(
                label: L10n.recordingPill(l),
                systemImage: "record.circle.fill",
                tint: .red
            ) {
                toggleCapture()
            }
            .accessibilityHint(l.resolvedIsPortuguese ? "Para a gravação." : "Stops recording.")
        } else if model.warmRemainingSeconds > 0 {
            pillButton(
                label: L10n.warmPill(l, remainingSeconds: model.warmRemainingSeconds),
                systemImage: "mic.fill",
                tint: .orange
            ) {
                model.setWarmDuration(.off)
            }
            .accessibilityHint(l.resolvedIsPortuguese ? "Encerra a sessão de microfone." : "Ends the microphone session.")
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
        Button(action: action) {
            Label(label, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.primary, tint)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietPressStyle())
    }

    private func toggleCapture() {
        guard !capturePending else { return }
        let phase = model.work.phase
        guard phase == .idle || model.isRecording else { return }
        capturePending = true
        Task {
            defer { capturePending = false }
            guard model.work.phase == phase else { return }
            if await model.toggleRecording() { captureCompleted.toggle() }
            if !model.statusText.isEmpty { AccessibilityNotification.Announcement(model.statusText).post() }
        }
    }

    private var recordButton: some View {
        let busy = model.isTranscribing || model.work.phase == .preparing
        let loading = busy && showProgress
        let title = model.isRecording ? L10n.stopCTA(l) : L10n.dictateCTA(l)
        return Button(action: toggleCapture) {
            ZStack {
                Label(L10n.dictateCTA(l), systemImage: "mic.fill").hidden()
                Label(L10n.stopCTA(l), systemImage: "stop.fill").hidden()
                HStack {
                    ProgressView()
                    Text(L10n.transcribingPill(l))
                }
                .hidden()
                if loading {
                    HStack {
                        ProgressView()
                        Text(model.isTranscribing ? L10n.transcribingPill(l) : L10n.dictateCTA(l))
                    }
                } else {
                    Label(title, systemImage: model.isRecording ? "stop.fill" : "mic.fill")
                }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .delayedProgress(while: busy, visible: $showProgress)
        .sensoryFeedback(.impact(weight: .light), trigger: captureCompleted)
        .buttonStyle(.glassProminent)
        .tint(model.isRecording ? Color.red : Color.accentColor)
        .disabled(capturePending || busy || model.work.phase == .removing)
        .accessibilityIdentifier("capture.toggle")
    }

    private var heroDictateCard: some View {
        VStack(spacing: 10) {
            headerStatusPill
            if model.isRecording || !textSize.isAccessibilitySize {
                LiveWaveformStripIOSView(model: model, uiLanguage: l)
            }
            Text(model.statusText.isEmpty
                 ? (l.resolvedIsPortuguese ? "Toque em Ditar para começar." : "Tap Dictate to start.")
                 : model.statusText)
                .font(.subheadline)
                .monospacedDigit()
                .lineLimit(2...)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if showsLivePill {
                livePreviewPill
                    .transition(.opacity)
            }

            Divider().padding(.top, 6)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 22) { dictationPickers }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 4) { dictationPickers }
            }
        }
        .padding(.horizontal, cardInset)
        .padding(.vertical, 10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: cardRadius))
    }

    @ViewBuilder
    private var dictationPickers: some View {
        choiceMenu(l.resolvedIsPortuguese ? "Estilo" : "Style", selection: Binding(
            get: { model.formatting.style },
            set: {
                model.formatting.style = $0
                model.persistSettings()
            }
        ), choices: DictationStyle.allCases) { L10n.styleName($0, l) }

        choiceMenu(l.resolvedIsPortuguese ? "Idioma" : "Language", selection: Binding(
            get: { model.selectedLanguage },
            set: {
                model.selectedLanguage = $0
                model.persistSettings()
            }
        ), choices: SupportedLanguage.allCases) { L10n.languageName($0, l) }
    }

    // The default menu picker clips the second line of a language name at large text sizes.
    private func choiceMenu<Choice: Hashable>(
        _ title: String, selection: Binding<Choice>, choices: [Choice],
        name: @escaping (Choice) -> String
    ) -> some View {
        let value = name(selection.wrappedValue)
        return Menu {
            Picker(title, selection: selection) {
                ForEach(choices, id: \.self) { choice in
                    Text(name(choice)).tag(choice)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Text(value)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
            }
            .frame(minHeight: 44)
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private var showsLivePill: Bool {
        model.isRecording || model.livePreviewTranscript != nil
    }

    private var tentativeInk: Color {
        Color.primary.opacity(contrast == .increased ? 0.86 : 0.68)
    }

    /// Apple Intelligence live dictation pill. It sits in scrolling card content, so it uses material plus an
    /// iridescent rim and glow rather than `.glassEffect()` (Liquid Glass stays on floating controls only).
    private var livePreviewPill: some View {
        let shape = RoundedRectangle(cornerRadius: max(0, cardRadius - cardInset), style: .continuous)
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
                    .foregroundStyle(tentativeInk)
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
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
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
            volatile.foregroundColor = tentativeInk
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
                TranscriptCopyButton(text: model.lastTranscript, language: l, iconOnly: true)
                Button { share = .home(model.lastTranscript) } label: {
                    Label(L10n.share(l), systemImage: "square.and.arrow.up")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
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
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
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
            .contentShape(Rectangle())
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(QuietPressStyle())
    }

    private var modelSummarySubtitle: String {
        if model.canUsePairedCompanion, let companion = model.pairedCompanion {
            return L10n.companionSubtitle(l, macName: companion.serverName)
        }
        if model.selectedLanguage == .en, model.kirinkiInstalled {
            return l.resolvedIsPortuguese
                ? "Kirinki-110M · Inglês no aparelho"
                : "Kirinki-110M · On-device English"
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
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(color)
                    .frame(width: 30, height: 30)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietPressStyle())
    }

    private func utilityRowLabel(title: String, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .foregroundStyle(.primary)
            Spacer()
            Image(systemName: "chevron.forward")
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
/// Isolates 30 Hz `model.audioLevels` updates so live mic metering redraws only the waveform strip,
/// not the entire 700-line Home view tree.
private struct LiveWaveformStripIOSView: View {
    let model: AppModel
    let uiLanguage: AppUILanguage

    var body: some View {
        WaveformStripIOSView(levels: model.isRecording ? model.audioLevels : nil, uiLanguage: uiLanguage)
    }
}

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

private struct QuietPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.68 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

extension View {
    func delayedProgress(while busy: Bool, visible: Binding<Bool>) -> some View {
        task(id: busy) {
            visible.wrappedValue = false
            guard busy else { return }
            try? await Task.sleep(for: .milliseconds(180))
            if !Task.isCancelled { visible.wrappedValue = true }
        }
    }
}

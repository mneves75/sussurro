import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

struct HexHomeIOSView: View {
    @Bindable var model: AppModel
    @State private var showFileImporter = false
    @State private var showCopiedToast = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.dynamicTypeSize) private var typeSize

    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        NavigationStack {
            ScrollView {
                if sizeClass == .regular && !typeSize.isAccessibilitySize {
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
            .background(Color(uiColor: .systemGroupedBackground))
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
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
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
        VStack(alignment: .leading, spacing: 16) {
            Text(l.resolvedIsPortuguese ? "Biblioteca e ajustes" : "Library and settings")
                .font(.headline)
                .padding(.leading, 8)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                navRow(
                    dest: .history,
                    icon: "clock.arrow.circlepath",
                    color: .blue,
                    title: L10n.historyTitle(l),
                    subtitle: L10n.historySubtitle(l, count: model.history.count)
                )
                Divider().padding(.leading, 56)
                navRow(
                    dest: .dictation,
                    icon: "waveform",
                    color: .blue,
                    title: L10n.dictationTitle(l),
                    subtitle: L10n.dictationSubtitle(l, style: model.formatting.style, lang: model.selectedLanguage)
                )
                Divider().padding(.leading, 56)
                navRow(
                    dest: .keyboard,
                    icon: "keyboard",
                    color: .teal,
                    title: L10n.keyboardTitle(l),
                    subtitle: L10n.keyboardSubtitle(l, mode: model.keyboardPrefs.presentationMode, theme: model.keyboardPrefs.theme)
                )
                Divider().padding(.leading, 56)
                navRow(
                    dest: .privacySync,
                    icon: "lock.shield",
                    color: .green,
                    title: L10n.privacySyncTitle(l),
                    subtitle: L10n.privacySyncSubtitle(l)
                )
                Divider().padding(.leading, 56)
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
        ViewThatFits(in: .horizontal) {
            HStack {
                homeTitle.fixedSize()
                Spacer()
                headerStatusPill.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                homeTitle
                headerStatusPill
            }
        }
        .padding(.horizontal, 6)
    }

    private var homeTitle: some View {
        Text(L10n.appName())
            .font(.largeTitle.bold())
            .accessibilityAddTraits(.isHeader)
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

    private func pillButton(label: String, systemImage: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label {
                Text(label)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(stateActionHint)
    }

    private var stateActionHint: String {
        if model.isRecording { return L10n.stopCTA(l) }
        if model.warmRemainingSeconds > 0 {
            return l.resolvedIsPortuguese ? "Encerrar sessão" : "End session"
        }
        return l.resolvedIsPortuguese ? "Ver configuração" : "Review setup"
    }

    private var heroDictateCard: some View {
        VStack(spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    languagePicker.fixedSize()
                    Spacer()
                    stylePicker.fixedSize()
                }
                VStack(alignment: .leading) {
                    languagePicker
                    stylePicker
                }
            }

            WaveformStripIOSView(levels: model.isRecording ? model.audioLevels : nil, uiLanguage: l)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    recordButton
                    importButton.fixedSize()
                }
                VStack(spacing: 12) {
                    recordButton
                    importButton
                }
            }
            .controlSize(.large)

            if showsLivePill {
                livePreviewPill.transition(.opacity)
            }
            if !model.statusText.isEmpty {
                Text(model.statusText)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 20)
        .padding(.top, 8)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 26))
        .sensoryFeedback(.selection, trigger: model.isRecording)
    }

    private var recordButton: some View {
        Button {
            Task { await model.toggleRecording() }
        } label: {
            HStack(spacing: 8) {
                if model.isTranscribing {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: model.isRecording ? "stop.fill" : "mic.fill")
                        .accessibilityHidden(true)
                }
                Text(model.isTranscribing ? L10n.transcribingPill(l) : model.isRecording ? L10n.stopCTA(l) : L10n.dictateCTA(l))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 26)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 16))
        .tint(model.isRecording ? .red : .accentColor)
        .disabled(model.isTranscribing)
    }

    private var importButton: some View {
        Button {
            showFileImporter = true
        } label: {
            Label(L10n.importAudio(l), systemImage: "waveform.badge.plus")
                .labelStyle(.iconOnly)
                .frame(minWidth: 26, minHeight: 26)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 16))
        .disabled(model.isRecording || model.isTranscribing)
    }

    private var languagePicker: some View {
        Menu {
            Picker(l.resolvedIsPortuguese ? "Idioma do ditado" : "Dictation language", selection: Binding(
                get: { model.selectedLanguage },
                set: { language in
                    model.selectedLanguage = language
                    model.persistSettings()
                }
            )) {
                ForEach(SupportedLanguage.allCases) { lang in
                    Text(languageName(lang)).tag(lang)
                }
            }
        } label: {
            Label(languageName(model.selectedLanguage), systemImage: "globe")
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
        }
        .disabled(model.isRecording || model.isTranscribing)
    }

    private func languageName(_ lang: SupportedLanguage) -> String {
        if lang == .auto { return l.resolvedIsPortuguese ? "Automático" : "Automatic" }
        if lang == .pt { return "PT-BR" }
        return l.effectiveLocale.localizedString(forLanguageCode: lang.rawValue)?.localizedCapitalized ?? lang.shortBadge
    }

    private var stylePicker: some View {
        Menu {
            Picker(l.resolvedIsPortuguese ? "Estilo" : "Style", selection: Binding(
                get: { model.formatting.style },
                set: { style in
                    model.formatting.style = style
                    model.persistSettings()
                }
            )) {
                ForEach(DictationStyle.allCases) { style in
                    Text(L10n.styleName(style, l)).tag(style)
                }
            }
        } label: {
            Label(L10n.styleName(model.formatting.style, l), systemImage: "textformat")
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
        }
        .disabled(model.isRecording || model.isTranscribing)
    }

    private var showsLivePill: Bool {
        model.isRecording || model.livePreviewTranscript != nil
    }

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
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
        }
        .font(.body.weight(.medium))
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: shape)
        .overlay {
            if isRefining {
                shape.strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.liveDictationA11yLabel(l))
        .accessibilityValue(a11yValue)
        .accessibilityAddTraits(.updatesFrequently)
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
            volatile.foregroundColor = Color.secondary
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
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
                ShareLink(item: model.lastTranscript) {
                    Label(L10n.share(l), systemImage: "square.and.arrow.up")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }

            Text(model.lastTranscript)
                .font(.title3)
                .lineSpacing(4)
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

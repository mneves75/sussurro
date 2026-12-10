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
                } else {
                    VStack(spacing: 18) {
                        leftColumn
                        rightColumn
                    }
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
                    Text(banner)
                        .font(.footnote)
                    Spacer()
                    Button {
                        model.handoffBanner = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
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
            Text(label)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)

        Button(action: action) {
            if #available(iOS 26.0, *), !reduceTransparency {
                content.glassEffect(.regular.interactive(), in: Capsule())
            } else {
                content.background(.regularMaterial, in: Capsule())
            }
        }
        .buttonStyle(.plain)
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

            if model.isRecording {
                WaveformStripIOSView(levels: model.audioLevels, uiLanguage: l)
                    .transition(.opacity)
            }

            let dictateChrome = HStack(spacing: 12) {
                Image(systemName: model.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                    .font(.title2)
                    .foregroundStyle(model.isRecording ? .red : .accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        model.isRecording
                            ? L10n.stopCTA(l)
                            : (model.isTranscribing ? L10n.transcribingPill(l) : L10n.dictateCTA(l))
                    )
                    .font(.headline)
                    if !model.statusText.isEmpty {
                        Text(model.statusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if model.isTranscribing {
                    ProgressView()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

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
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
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

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.speechModelTitle(l))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(modelSummarySubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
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

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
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
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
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

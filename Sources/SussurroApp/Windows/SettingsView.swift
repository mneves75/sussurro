import AVFoundation
import ServiceManagement
import SussurroCore
import SwiftUI

struct SettingsView: View {
    let coordinator: DictationCoordinator

    @State private var selection: Pane? = .general
    @Environment(\.openWindow) private var openWindow

    private enum Pane: CaseIterable {
        case general, hotkeys, audio, engine, dictionary, companion, permissions

        var title: LocalizedStringKey {
            switch self {
            case .general: "General"
            case .hotkeys: "Keyboard Shortcuts"
            case .audio: "Audio"
            case .engine: "Models & AI"
            case .dictionary: "Dictionary"
            case .companion: "Devices & Sync"
            case .permissions: "Permissions"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .hotkeys: "command"
            case .audio: "mic"
            case .engine: "cpu"
            case .dictionary: "text.book.closed"
            case .companion: "iphone.and.arrow.forward"
            case .permissions: "lock.shield"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, id: \.self, selection: $selection) { pane in
                Label(pane.title, systemImage: pane.symbol)
                    .padding(.vertical, 3)
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                Button("About Sussurro", systemImage: "info.circle") {
                    openWindow(id: "about")
                }
                .buttonStyle(.borderless)
                .padding()
            }
            .navigationSplitViewColumnWidth(min: 194, ideal: 218, max: 260)
        } detail: {
            let pane = selection ?? .general
            Group {
                switch pane {
                case .general: GeneralSettingsTab(coordinator: coordinator)
                case .hotkeys: HotkeysSettingsTab(coordinator: coordinator)
                case .audio: AudioSettingsTab(coordinator: coordinator)
                case .engine: EngineSettingsTab(coordinator: coordinator)
                case .dictionary: DictionarySettingsTab(coordinator: coordinator)
                case .companion: CompanionSyncSettingsTab(coordinator: coordinator)
                case .permissions: PermissionsSettingsTab(coordinator: coordinator)
                }
            }
            .navigationTitle(pane.title)
            .frame(minWidth: 564)
        }
        .frame(minWidth: 770, idealWidth: 868, minHeight: 510, idealHeight: 620)
        .onAppear {
            if !coordinator.modelFolderStatus.hasRequiredWeights { selection = .engine }
        }
        .onDisappear {
            coordinator.flushPendingSettingsSave()
        }
    }
}

private struct GeneralSettingsTab: View {
    @Bindable var coordinator: DictationCoordinator
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    @State private var loginSettingFailed = false

    private var formattedClipsSize: String {
        ByteCountFormatter.string(fromByteCount: coordinator.totalClipsBytes, countStyle: .file)
    }

    var body: some View {
        Form {
            Section("Startup and recording") {
                Toggle("Open Sussurro at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                            loginSettingFailed = false
                        } catch {
                            loginSettingFailed = true
                        }
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                ))
                if loginSettingFailed {
                    Text("Couldn’t change the login setting. Check Login Items in System Settings.")
                        .foregroundStyle(.secondary)
                }

                Picker("Recording indicator", selection: $coordinator.settings.hudPosition) {
                    ForEach(HUDPosition.allCases) { pos in
                        Text(pos.studioLabel).tag(pos)
                    }
                }

                Toggle("Show a live preview as I speak", isOn: $coordinator.settings.livePreviewEnabled)

                Toggle("Play a sound when recording starts or stops", isOn: $coordinator.settings.audioCuesEnabled)
            }

            Section("Pasting and history") {
                Toggle("Paste automatically into the active app", isOn: $coordinator.settings.autoPasteEnabled)

                Toggle("Use Accessibility to insert text directly when possible", isOn: $coordinator.settings.directAXInsertionEnabled)
                    .disabled(!coordinator.settings.autoPasteEnabled)

                Stepper(
                    "Restore clipboard after \(coordinator.settings.restoreClipboardDelayMs) ms",
                    value: $coordinator.settings.restoreClipboardDelayMs,
                    in: 100...1000,
                    step: 50
                )
                .disabled(!coordinator.settings.autoPasteEnabled)

                Toggle("Save recordings in history for playback", isOn: $coordinator.settings.saveAudioInHistory)

                Toggle("Paste as a single line in terminals", isOn: $coordinator.settings.terminalSingleLinePaste)

                Picker("Send after verified insertion", selection: $coordinator.settings.autoSubmitKey) {
                    ForEach(AutoSubmitKey.allCases) { key in
                        Text(key.studioLabel).tag(key)
                    }
                }
                .disabled(!coordinator.settings.autoPasteEnabled)

                Toggle("Run a script after transcription", isOn: $coordinator.settings.transcriptionHookEnabled)
                if coordinator.settings.transcriptionHookEnabled {
                    Text(TranscriptionHookRunner.defaultHookURL.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                LabeledContent("Saved transcripts", value: coordinator.history.count, format: .number)
                LabeledContent("Saved audio", value: formattedClipsSize)
            }

            Section("Local model") {
                LabeledContent("Model", value: coordinator.modelFolderStatus.bundleKind.studioLabel)
                LabeledContent("Location") {
                    Text(verbatim: coordinator.modelFolderStatus.folderURL.path)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LabeledContent(
                    "Model files",
                    value: coordinator.modelFolderStatus.hasRequiredWeights
                        ? String(localized: "Installed")
                        : String(localized: "Missing files · \(coordinator.modelFolderStatus.missingFiles.joined(separator: ", "))")
                )
            }
        }
        .formStyle(.grouped)
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

private struct HotkeysSettingsTab: View {
    @Bindable var coordinator: DictationCoordinator

    private var shortcutStatus: String {
        if coordinator.settings.modifierPTTKey == .disabled { return String(localized: "Shortcut disabled") }
        if coordinator.pttMonitorActive { return String(localized: "Active") }
        if !coordinator.accessibilityTrusted { return String(localized: "Allow Accessibility in System Settings") }
        return String(localized: "Shortcut unavailable. Check for a conflict with another app.")
    }

    var body: some View {
        Form {
            Section("Hold to dictate") {
                Picker("Dictation key", selection: $coordinator.settings.modifierPTTKey) {
                    ForEach(ModifierPTTKey.allCases) { key in
                        Text(key.studioLabel).tag(key)
                    }
                }

                Toggle("Press twice to record hands-free", isOn: $coordinator.settings.doubleTapHandsFree)
                    .disabled(coordinator.settings.modifierPTTKey == .disabled)

                Toggle("Press Esc to cancel recording", isOn: $coordinator.settings.escapeCancelsRecording)

                LabeledContent(
                    "Shortcut status",
                    value: shortcutStatus
                )
            }

            Section("System-wide shortcuts") {
                Toggle("Paste last transcript (⌃⌘V)", isOn: $coordinator.settings.pasteLastShortcutEnabled)
                if coordinator.settings.pasteLastShortcutEnabled && !coordinator.pasteShortcutActive {
                    Text("Shortcut unavailable. Check for a conflict with another app.").foregroundStyle(.secondary)
                }
                Toggle("Start or stop dictation (⌥Space)", isOn: $coordinator.settings.carbonHotKeyEnabled)
            }

            Section("Automation") {
                Toggle("Enable URL commands", isOn: $coordinator.settings.urlAutomationEnabled)
                Toggle("Allow sussurro://paste-last to paste text", isOn: $coordinator.settings.allowURLPasteLast)
                    .disabled(!coordinator.settings.urlAutomationEnabled)

                if coordinator.settings.urlAutomationEnabled {
                    Text(verbatim: "open -g sussurro://toggle\nopen -g sussurro://toggle-polish\nopen -g sussurro://start\nopen -g sussurro://stop\nopen -g sussurro://history")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AudioSettingsTab: View {
    @Bindable var coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("Audio input") {
                inputDevicePicker(
                    "Microphone",
                    defaultLabel: "System default",
                    selection: $coordinator.settings.pinnedInputDeviceUID
                )

                if let uid = coordinator.settings.pinnedInputDeviceUID,
                   let selected = coordinator.inputDevices.first(where: { $0.uid == uid }),
                   selected.isBluetooth {
                    Text("Choose the built-in microphone to keep stereo playback on your AirPods.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                inputDevicePicker(
                    "When the lid is closed",
                    defaultLabel: "Same microphone",
                    selection: $coordinator.settings.clamshellInputDeviceUID
                )

                Toggle("Mute the Mac while recording", isOn: $coordinator.settings.muteOutputWhileRecording)

                Stepper(
                    "Keep recording for \(coordinator.settings.pttTailDrainMs) ms after key release",
                    value: $coordinator.settings.pttTailDrainMs,
                    in: 0...240,
                    step: 30
                )

                Text("A short delay helps capture the end of the last word.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Refresh Devices") {
                        coordinator.refreshDevices()
                    }
                    Spacer()
                    Button(coordinator.isTestingMic ? String(localized: "Stop Test") : String(localized: "Test Microphone")) {
                        if coordinator.isTestingMic {
                            coordinator.stopMicTest()
                        } else {
                            coordinator.startMicTest()
                        }
                    }
                    .disabled((coordinator.phase.isBusy || !coordinator.micAuthorized) && !coordinator.isTestingMic)
                    LiveWaveformStrip(coordinator: coordinator)
                        .frame(width: 82, height: 22)
                }
                if !coordinator.micAuthorized {
                    Text("Allow microphone access in Permissions before testing.")
                        .foregroundStyle(.secondary)
                } else if let error = coordinator.micTestError {
                    Text(error).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            coordinator.refreshDevices()
            coordinator.refreshPermissions()
        }
        .onDisappear { coordinator.stopMicTest() }
    }

    private func inputDevicePicker(_ title: LocalizedStringKey, defaultLabel: LocalizedStringKey, selection: Binding<String?>) -> some View {
        Picker(title, selection: Binding(
            get: { selection.wrappedValue ?? "" },
            set: { selection.wrappedValue = $0.isEmpty ? nil : $0 }
        )) {
            Text(defaultLabel).tag("")
            if let uid = selection.wrappedValue, !coordinator.inputDevices.contains(where: { $0.uid == uid }) {
                Text("Disconnected microphone").tag(uid)
            }
            ForEach(coordinator.inputDevices) { dev in
                Text(dev.isBluetooth ? "\(dev.name) (Bluetooth HFP)" : dev.name)
                    .tag(dev.uid)
            }
        }
    }
}

private struct EngineSettingsTab: View {
    @Bindable var coordinator: DictationCoordinator
    @State private var modelToRemove: ModelVariant?

    var body: some View {
        Form {
            Section("Speech recognition") {
                Picker("Model", selection: $coordinator.settings.modelVariant) {
                    ForEach(ModelVariant.allCases) { variant in
                        let installed = SussurroEngineRouter.inspectModelFolder(for: variant).hasRequiredWeights
                        let missingLabel = (variant == .nanoCoreML || variant == .kirinki110M) ? String(localized: "Not installed") : String(localized: "Not exported")
                        Text(installed ? variant.studioLabel : "\(variant.studioLabel) · \(missingLabel)")
                            .tag(variant)
                    }
                }

                if coordinator.settings.modelVariant == .nanoCoreML {
                    let coreMLInstalled = SussurroEngineRouter.inspectModelFolder(for: .nanoCoreML).hasRequiredWeights
                    let usingOverride = CohereCoreMLModelStore.isUsingOverrideDirectory
                    if coordinator.isInstallingCoreML {
                        ProgressView(coordinator.coreMLInstallStatus)
                    } else if !coreMLInstalled {
                        Button("Download and Prepare Core ML (519 MB)") {
                            Task { await coordinator.downloadCoreMLModel() }
                        }
                        .disabled(usingOverride)
                        if CohereCoreMLInstaller.hasKeptDownload() {
                            Button("Discard Partial Download", role: .destructive) {
                                Task { await coordinator.discardPartialCoreMLDownload() }
                            }
                            .disabled(usingOverride)
                        }
                    } else {
                        Button("Remove Core ML Model…", role: .destructive) {
                            modelToRemove = .nanoCoreML
                        }
                        .disabled(usingOverride || coordinator.isDictationActive || coordinator.isRemovingCoreML)
                    }
                    if usingOverride {
                        Text("The custom folder set by SUSSURRO_COHERE_COREML_DIR is read-only.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !coordinator.isInstallingCoreML && !coordinator.coreMLInstallStatus.isEmpty {
                        Text(coordinator.coreMLInstallStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Uses the Neural Engine and supports word timing in 10 ms steps. Converted by Whisper Notes under Apache 2.0.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                let kirinkiInstalled = SussurroEngineRouter.inspectModelFolder(for: .kirinki110M).hasRequiredWeights
                if coordinator.settings.modelVariant == .kirinki110M || kirinkiInstalled {
                    let usingKirinkiOverride = KirinkiCoreMLModelStore.isUsingOverrideDirectory
                    if coordinator.isInstallingKirinki {
                        ProgressView(coordinator.kirinkiInstallStatus)
                    } else if !kirinkiInstalled {
                        Button("Download Kirinki-110M (74 MB)") {
                            Task { await coordinator.downloadKirinkiModel() }
                        }
                        .disabled(usingKirinkiOverride)
                        if KirinkiCoreMLInstaller.hasKeptDownload() {
                            Button("Discard Partial Download", role: .destructive) {
                                Task { await coordinator.discardPartialKirinkiDownload() }
                            }
                            .disabled(usingKirinkiOverride)
                        }
                    } else {
                        Toggle("Prefer Kirinki-110M for English", isOn: $coordinator.settings.preferKirinkiForEnglish)
                        Button("Remove Kirinki-110M…", role: .destructive) {
                            modelToRemove = .kirinki110M
                        }
                        .disabled(usingKirinkiOverride || coordinator.isDictationActive || coordinator.isRemovingKirinki)
                    }
                    if usingKirinkiOverride {
                        Text("The custom folder set by SUSSURRO_KIRINKI_COREML_DIR is read-only.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !coordinator.isInstallingKirinki && !coordinator.kirinkiInstallStatus.isEmpty {
                        Text(coordinator.kirinkiInstallStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Kirinki transcribes English and formats spoken numbers. Other languages use Cohere. Feanor Labs, CC BY 4.0 / Apache 2.0.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("Dictation language", selection: $coordinator.settings.language) {
                    ForEach(SupportedLanguage.allCases) { lang in
                        Text(lang.studioLabel).tag(lang)
                    }
                }

                Picker("Transcript style", selection: $coordinator.settings.transcriptMode) {
                    ForEach(TranscriptMode.allCases) { mode in
                        Text(mode.studioLabel).tag(mode)
                    }
                }

                Picker("Decoder precision", selection: $coordinator.settings.quantization) {
                    ForEach(QuantizationMode.allCases) { q in
                        Text(q.studioLabel).tag(q)
                    }
                }
                .disabled(!coordinator.modelFolderStatus.supportsDecoderPrecisionSelection)

                if !coordinator.modelFolderStatus.supportsDecoderPrecisionSelection {
                    Text("This model uses a fixed decoder precision.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Word timing", isOn: coordinator.supportsWordTiming ? $coordinator.settings.wordTimestampsEnabled : .constant(false))
                    .disabled(!coordinator.supportsWordTiming)

                if !coordinator.settings.language.supportsWordTimestamps {
                    Text("Word timing is unavailable for this language.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !coordinator.modelFolderStatus.hasWordTimestamps {
                    Text("Choose a model with word timing to synchronize playback and subtitles.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                let beamSearchBinding = coordinator.modelFolderStatus.supportsBeamSearch
                    ? $coordinator.settings.beamSearchEnabled
                    : .constant(false)

                Toggle("Use beam search for higher accuracy (about twice as slow)", isOn: beamSearchBinding)
                    .disabled(
                        !coordinator.modelFolderStatus.supportsBeamSearch
                            || (coordinator.settings.wordTimestampsEnabled && coordinator.supportsWordTiming)
                            || (coordinator.settings.quantization != .int4 && coordinator.modelFolderStatus.supportsDecoderPrecisionSelection)
                    )

                if !coordinator.modelFolderStatus.supportsBeamSearch && coordinator.modelFolderStatus.bundleKind == .compact3Bit {
                    Text("Beam search requires a Q4 or trellis-coded decoder.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !coordinator.modelFolderStatus.supportsBeamSearch {
                    Text("Beam search is unavailable with Core ML.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if coordinator.settings.wordTimestampsEnabled && coordinator.supportsWordTiming {
                    Text("Turn off word timing to use beam search.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if coordinator.settings.quantization != .int4 && coordinator.modelFolderStatus.supportsDecoderPrecisionSelection {
                    Text("Select 4-bit precision to use beam search.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if coordinator.modelFolderStatus.bundleKind == .coreMLNano || coordinator.modelFolderStatus.bundleKind == .kirinki110M {
                    let backendLabel = coordinator.modelFolderStatus.bundleKind == .kirinki110M
                        ? String(localized: "Neural Engine · English")
                        : String(localized: "Neural Engine · 10 ms word timing")
                    LabeledContent("Audio encoder", value: backendLabel)
                } else {
                    Picker("Audio encoder", selection: $coordinator.settings.encoderPreference) {
                        Text("Metal GPU · Word timing").tag(EncoderPreference.gpu)
                        Text(
                            coordinator.modelFolderStatus.supportsNeuralEngine
                            ? String(localized: "Neural Engine · No word timing")
                            : String(localized: "Neural Engine · Requires encoder.mlmodelc")
                        )
                        .tag(EncoderPreference.neuralEngine)
                    }
                    .disabled(!coordinator.modelFolderStatus.supportsNeuralEngine)
                }

                Picker("When idle", selection: $coordinator.settings.idleUnloadMinutes) {
                    Text("Keep model loaded").tag(0)
                    Text("Unload after 5 minutes").tag(5)
                    Text("Unload after 15 minutes").tag(15)
                }

                LabeledContent("Status", value: coordinator.engineStatus.studioLabel)

                if let info = coordinator.loadedEngineInfo {
                    LabeledContent(
                        "Active configuration",
                        value: "\(info.gpuProfile) · \(info.encoderWeights) · \(info.decoderPrecisionLabel)"
                    )
                }
            }

            Section("Apple Intelligence") {
                Picker("Editing", selection: $coordinator.settings.polishMode) {
                    ForEach(PolishMode.allCases) { mode in
                        Text(mode.studioLabel).tag(mode)
                    }
                }

                Picker("On-demand editing", selection: $coordinator.settings.onDemandPolishMode) {
                    ForEach(PolishMode.allCases) { mode in
                        Text(mode.studioLabel).tag(mode)
                    }
                }

                LabeledContent("Availability", value: coordinator.foundationModelsAvailability.studioLabel)
            }

            Section("App-specific settings") {
                if coordinator.settings.appOverrides.isEmpty {
                    Text("All apps use the default editing settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach($coordinator.settings.appOverrides) { $override in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(override.appName).fontWeight(.medium)
                                Text(override.bundleIdentifier)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    coordinator.settings.appOverrides.removeAll { $0.id == override.id }
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove settings for \(override.appName)")
                            }
                            Picker("Editing", selection: $override.polishMode) {
                                ForEach(PolishMode.allCases) { mode in
                                    Text(mode.studioLabel).tag(mode)
                                }
                            }
                            Picker("Send after verified insertion", selection: $override.autoSubmitKey) {
                                ForEach(AutoSubmitKey.allCases) { key in
                                    Text(key.studioLabel).tag(key)
                                }
                            }
                            Toggle("Single line", isOn: $override.terminalSingleLinePaste)
                                .toggleStyle(.checkbox)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Menu("Add App Settings") {
                        Button("Ghostty (Technical, single line)") {
                            upsertOverride(bundleID: "com.mitchellh.ghostty", name: "Ghostty", mode: .codeComment, singleLine: true)
                        }
                        Button("VS Code (Technical)") {
                            upsertOverride(bundleID: "com.microsoft.VSCode", name: "VS Code", mode: .codeComment, singleLine: false)
                        }
                        Button("Xcode (Technical)") {
                            upsertOverride(bundleID: "com.apple.dt.Xcode", name: "Xcode", mode: .codeComment, singleLine: false)
                        }
                        Button("Mail (Email or message)") {
                            upsertOverride(bundleID: "com.apple.mail", name: "Mail", mode: .email, singleLine: false)
                        }
                        Button("Slack (Concise)") {
                            upsertOverride(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", mode: .concise, singleLine: false)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .alert("Remove \(modelToRemove?.studioLabel ?? "") from this Mac?", isPresented: Binding(
            get: { modelToRemove != nil },
            set: { if !$0 { modelToRemove = nil } }
        ), presenting: modelToRemove) { model in
            Button("Remove", role: .destructive) {
                Task {
                    if model == .nanoCoreML {
                        await coordinator.removeCoreMLModel()
                    } else if model == .kirinki110M {
                        await coordinator.removeKirinkiModel()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You can download the model again. Saved transcripts and recordings will stay in history.")
        }
    }

    private func upsertOverride(bundleID: String, name: String, mode: PolishMode, singleLine: Bool) {
        if let idx = coordinator.settings.appOverrides.firstIndex(where: { $0.bundleIdentifier == bundleID }) {
            coordinator.settings.appOverrides[idx].polishMode = mode
            coordinator.settings.appOverrides[idx].terminalSingleLinePaste = singleLine
        } else {
            coordinator.settings.appOverrides.append(
                AppPolishOverride(bundleIdentifier: bundleID, appName: name, polishMode: mode, terminalSingleLinePaste: singleLine)
            )
        }
    }
}

private struct DictionarySettingsTab: View {
    @Bindable var coordinator: DictationCoordinator
    @State private var newFind = ""
    @State private var newReplace = ""
    @State private var newVocabWord = ""
    @State private var sampleInput = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("Spoken phrase", text: $newFind)
                    .onSubmit(addRule)
                TextField("Replacement", text: $newReplace)
                    .onSubmit(addRule)
                Button("Add Rule", action: addRule)
                    .buttonStyle(.borderedProminent)
                    .disabled(newFind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            List {
                ForEach($coordinator.settings.replacementRules) { $rule in
                    HStack(spacing: 10) {
                        Toggle("Enable rule for \(rule.find)", isOn: $rule.isEnabled)
                            .labelsHidden()
                        TextField("Find", text: $rule.find)
                        Image(systemName: "arrow.right")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        TextField("Replace", text: $rule.replace)
                        Toggle("Whole word", isOn: $rule.wholeWord)
                            .toggleStyle(.checkbox)
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            coordinator.settings.replacementRules.removeAll { $0.id == rule.id }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete rule for \(rule.find)")
                    }
                }
            }
            .overlay {
                if coordinator.settings.replacementRules.isEmpty {
                    ContentUnavailableView("No replacement rules", systemImage: "text.badge.plus",
                                           description: Text("Add a phrase and its preferred spelling above."))
                }
            }
            .frame(minHeight: 150)

            VStack(alignment: .leading, spacing: 6) {
                Label("Personal vocabulary", systemImage: "text.book.closed")
                    .font(.headline)
                Text("Add names and technical terms to improve spelling.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("Name or term", text: $newVocabWord)
                        .onSubmit(addVocabularyWord)
                    Button("Add Term", action: addVocabularyWord)
                        .disabled(newVocabWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !coordinator.settings.personalVocabulary.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(coordinator.settings.personalVocabulary, id: \.self) { term in
                                HStack(spacing: 4) {
                                    Text(term)
                                        .font(.caption)
                                    Button("Remove \(term)", systemImage: "xmark.circle.fill") {
                                        coordinator.settings.personalVocabulary.removeAll { $0 == term }
                                    }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.secondary.opacity(0.14), in: .capsule)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Learn corrections made within 15 seconds of pasting", isOn: $coordinator.settings.autoLearnDictionaryEnabled)
                Text("Links, email addresses and code between backticks are preserved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Try a phrase", text: $sampleInput)
                    .textFieldStyle(.roundedBorder)
                if !sampleInput.isEmpty {
                    let result = ReplacementDictionary.apply(sampleInput, rules: coordinator.settings.replacementRules, vocabulary: coordinator.settings.personalVocabulary)
                    Text("Result · \(result)")
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(16)
    }

    private func addRule() {
        let findTrimmed = newFind.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !findTrimmed.isEmpty else { return }
        coordinator.settings.replacementRules.append(
            ReplacementRule(find: findTrimmed, replace: newReplace)
        )
        newFind = ""
        newReplace = ""
    }

    private func addVocabularyWord() {
        let trimmed = newVocabWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !coordinator.settings.personalVocabulary.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            coordinator.settings.personalVocabulary.append(trimmed)
        }
        newVocabWord = ""
    }
}

private struct PermissionsSettingsTab: View {
    let coordinator: DictationCoordinator
    @Environment(\.scenePhase) private var scenePhase

    private func openPrivacySettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    var body: some View {
        Form {
            Section("Privacy & Security") {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Microphone")
                            .font(.headline)
                        Text("Allows Sussurro to record when you dictate or test the microphone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Label(
                        coordinator.micAuthorized ? String(localized: "Allowed") : String(localized: "Not allowed"),
                        systemImage: coordinator.micAuthorized ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(coordinator.micAuthorized ? .green : .orange)
                    if !coordinator.micAuthorized {
                        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                            Button("Allow") {
                                Task { _ = await coordinator.requestMicrophoneAccess() }
                            }
                        } else {
                            Button("Open System Settings") { openPrivacySettings("Microphone") }
                        }
                    }
                }

                HStack {
                    VStack(alignment: .leading) {
                        Text("Accessibility")
                            .font(.headline)
                        Text("Allows automatic pasting and dictation while holding a key.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Label(
                        coordinator.accessibilityTrusted ? String(localized: "Allowed") : String(localized: "Not allowed"),
                        systemImage: coordinator.accessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(coordinator.accessibilityTrusted ? .green : .orange)
                    if !coordinator.accessibilityTrusted {
                        Button("Open System Settings") {
                            coordinator.requestAccessibilityAccess()
                            openPrivacySettings("Accessibility")
                        }
                    }
                }

                Button("Check Again") {
                    coordinator.refreshPermissions(forceTriggerRefresh: true)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { coordinator.refreshPermissions() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { coordinator.refreshPermissions() }
        }
    }
}

private struct CompanionSyncSettingsTab: View {
    @Bindable var coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("iPhone and iPad") {
                Toggle("Transcribe audio from paired devices on this Mac", isOn: $coordinator.settings.companionServerEnabled)
                Text("Use the same local network or Tailscale. Only share the pairing code with your own device.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField(
                    "Tailscale host or IP (optional)",
                    text: Binding(
                        get: { coordinator.settings.companionTailscaleHost ?? "" },
                        set: { coordinator.settings.companionTailscaleHost = $0.isEmpty ? nil : $0 }
                    )
                )
                LabeledContent(
                    "Server",
                    value: coordinator.companionServerRunning
                        ? String(localized: "Listening on port \(String(coordinator.companionListeningPort))")
                        : String(localized: "Stopped")
                )
                if coordinator.companionServerRunning {
                    Button("Generate New Pairing Code") {
                        Task { await coordinator.regenerateCompanionPairingPayload() }
                    }
                    if !coordinator.companionPairingJSON.isEmpty {
                        Button("Copy Pairing Code") {
                            ClipboardManager.writeText(coordinator.companionPairingJSON, transient: false)
                        }
                        DisclosureGroup("Show pairing code") {
                            Text(verbatim: coordinator.companionPairingJSON)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            Section("Local API · 127.0.0.1") {
                Toggle("Enable the OpenAI-compatible transcription API on this Mac", isOn: $coordinator.settings.localOpenAIAPIEnabled)
                LabeledContent(
                    "Address",
                    value: coordinator.localOpenAIAPIRunning
                        ? "http://127.0.0.1:\(coordinator.localOpenAIAPIListeningPort)/v1/audio/transcriptions"
                        : String(localized: "Stopped")
                )
                if coordinator.localOpenAIAPIRunning {
                    let curlSample = "curl -F file=@clip.m4a -F response_format=verbose_json http://127.0.0.1:\(coordinator.localOpenAIAPIListeningPort)/v1/audio/transcriptions"
                    HStack {
                        Text(verbatim: curlSample)
                            .font(.system(.caption, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Copy Command") {
                            ClipboardManager.writeText(curlSample, transient: false)
                        }
                    }
                }
            }

            Section("iCloud") {
                Toggle("Sync transcripts and dictionary with iCloud", isOn: $coordinator.settings.iCloudSyncEnabled)
                LabeledContent("Status", value: coordinator.cloudSyncStatus.studioLabel)
                Button("Sync Now") {
                    Task { await coordinator.syncWithICloudNow() }
                }
                .disabled(!coordinator.settings.iCloudSyncEnabled)
            }
        }
        .formStyle(.grouped)
    }
}

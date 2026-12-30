import Carbon
import ServiceManagement
import SussurroCore
import SwiftUI

struct SettingsView: View {
    let coordinator: DictationCoordinator

    @State private var selection: Pane? = .general
    @Environment(\.openWindow) private var openWindow

    private enum Pane: String, CaseIterable {
        case general = "General"
        case hotkeys = "Hotkeys"
        case audio = "Audio"
        case engine = "Engine & AI"
        case dictionary = "Dictionary"
        case companion = "Companion & Sync"
        case permissions = "Permissions"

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
                Label(pane.rawValue, systemImage: pane.symbol)
                    .padding(.vertical, 3)
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                Button("Sobre o Sussurro", systemImage: "info.circle") {
                    openWindow(id: "about")
                }
                .buttonStyle(.borderless)
                .padding()
            }
            .navigationSplitViewColumnWidth(min: 186, ideal: 202, max: 260)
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
            .navigationTitle(pane.rawValue)
            .frame(minWidth: 564)
        }
        .frame(minWidth: 770, idealWidth: 868, minHeight: 510, idealHeight: 620)
        .onDisappear {
            coordinator.flushPendingSettingsSave()
        }
    }
}

private struct GeneralSettingsTab: View {
    @Bindable var coordinator: DictationCoordinator
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var formattedClipsSize: String {
        ByteCountFormatter.string(fromByteCount: coordinator.totalClipsBytes, countStyle: .file)
    }

    var body: some View {
        Form {
            Section("Startup & HUD") {
                Toggle("Launch Sussurro at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }

                Picker("Floating HUD Position", selection: $coordinator.settings.hudPosition) {
                    ForEach(HUDPosition.allCases) { pos in
                        Text(pos.displayName).tag(pos)
                    }
                }

                Toggle("Show Live Streaming Preview While Speaking (~0.45s)", isOn: $coordinator.settings.livePreviewEnabled)

                Toggle("Play Subtle Audio Cues on Start/Stop", isOn: $coordinator.settings.audioCuesEnabled)
            }

            Section("Insertion & History") {
                Toggle("Auto-Paste into Active App (Safe Clipboard Restore)", isOn: $coordinator.settings.autoPasteEnabled)

                Toggle("Zero-Clipboard Direct Insertion (Native Apps via Accessibility)", isOn: $coordinator.settings.directAXInsertionEnabled)
                    .disabled(!coordinator.settings.autoPasteEnabled)

                Stepper(
                    "Clipboard Restore Delay: \(coordinator.settings.restoreClipboardDelayMs) ms",
                    value: $coordinator.settings.restoreClipboardDelayMs,
                    in: 100...1000,
                    step: 50
                )

                Toggle("Save Audio Clips in History (Enables Word-Synced Replay)", isOn: $coordinator.settings.saveAudioInHistory)

                Toggle("Terminal Single-Line Paste (Ghostty / cmux / TUI safety)", isOn: $coordinator.settings.terminalSingleLinePaste)

                Picker("Auto-Submit After Verified Insert", selection: $coordinator.settings.autoSubmitKey) {
                    ForEach(AutoSubmitKey.allCases) { key in
                        Text(key.displayName).tag(key)
                    }
                }
                .disabled(!coordinator.settings.autoPasteEnabled)

                Toggle("Run Post-Transcription Hook Script (Opt-In)", isOn: $coordinator.settings.transcriptionHookEnabled)
                if coordinator.settings.transcriptionHookEnabled {
                    Text(TranscriptionHookRunner.defaultHookURL.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                LabeledContent("Saved Transcripts", value: "\(coordinator.history.count) (\(formattedClipsSize) audio)")
            }

            Section("Model Cache") {
                LabeledContent("Variant", value: coordinator.modelFolderStatus.bundleKind.displayLabel)
                LabeledContent("Location", value: coordinator.modelFolderStatus.folderURL.path)
                LabeledContent(
                    "Weights",
                    value: coordinator.modelFolderStatus.hasRequiredWeights
                        ? "Installed"
                        : "Missing (\(coordinator.modelFolderStatus.missingFiles.joined(separator: ", ")))"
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

    var body: some View {
        Form {
            Section("Modifier Push-to-Talk (Requires Accessibility)") {
                Picker("Trigger Key", selection: $coordinator.settings.modifierPTTKey) {
                    ForEach(ModifierPTTKey.allCases) { key in
                        Text(key.displayName).tag(key)
                    }
                }

                Toggle("Double-Tap Same Key for Hands-Free Recording", isOn: $coordinator.settings.doubleTapHandsFree)

                Toggle("Escape Key Cancels Active Recording", isOn: $coordinator.settings.escapeCancelsRecording)

                LabeledContent(
                    "Event Tap Status",
                    value: coordinator.pttMonitorActive ? "Active" : "Inactive (Grant Accessibility or enable key)"
                )
            }

            Section("Global Shortcuts") {
                Toggle("Paste Last Transcript (⌃⌘V)", isOn: $coordinator.settings.pasteLastShortcutEnabled)
                if coordinator.settings.pasteLastShortcutEnabled && !coordinator.pasteShortcutActive {
                    Text("Shortcut unavailable. Check for a conflict with another app.").foregroundStyle(.secondary)
                }
                Toggle("Enable Global Toggle Shortcut (⌥ Space)", isOn: $coordinator.settings.carbonHotKeyEnabled)
            }

            Section("URL Scheme Automation (AeroSpace / Raycast / Scripts)") {
                Toggle("Enable URL Commands (sussurro://toggle|toggle-polish|start|stop)", isOn: $coordinator.settings.urlAutomationEnabled)
                Toggle("Allow sussurro://paste-last (Opt-In)", isOn: $coordinator.settings.allowURLPasteLast)
                    .disabled(!coordinator.settings.urlAutomationEnabled)

                Text("open -g sussurro://toggle   |   open -g sussurro://toggle-polish")
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Text("open -g sussurro://start   |   sussurro://stop   |   sussurro://history")
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AudioSettingsTab: View {
    @Bindable var coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("Microphone Input") {
                inputDevicePicker(
                    "Input Device",
                    defaultLabel: "System Default Microphone",
                    selection: $coordinator.settings.pinnedInputDeviceUID
                )

                if let uid = coordinator.settings.pinnedInputDeviceUID,
                   let selected = coordinator.inputDevices.first(where: { $0.uid == uid }),
                   selected.isBluetooth {
                    Text("Tip: Pinning your MacBook Pro Microphone keeps AirPods in high-quality A2DP stereo playback.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                inputDevicePicker(
                    "Clamshell Microphone (Lid Closed)",
                    defaultLabel: "Same as Input Device",
                    selection: $coordinator.settings.clamshellInputDeviceUID
                )

                Toggle("Mute System Output Audio While Recording", isOn: $coordinator.settings.muteOutputWhileRecording)

                Stepper(
                    "PTT Release Tail Drain: \(coordinator.settings.pttTailDrainMs) ms",
                    value: $coordinator.settings.pttTailDrainMs,
                    in: 0...240,
                    step: 30
                )

                Text("Captures trailing syllables after releasing Push-to-Talk without clipping.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Refresh Devices") {
                        coordinator.refreshDevices()
                    }
                    Spacer()
                    Button(coordinator.isTestingMic ? "Stop Mic Test" : "Test Microphone") {
                        if coordinator.isTestingMic {
                            coordinator.stopMicTest()
                        } else {
                            coordinator.startMicTest()
                        }
                    }
                    LiveWaveformStrip(coordinator: coordinator)
                        .frame(width: 82, height: 22)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { coordinator.refreshDevices() }
        .onDisappear { coordinator.stopMicTest() }
    }

    private func inputDevicePicker(_ title: String, defaultLabel: String, selection: Binding<String?>) -> some View {
        Picker(title, selection: Binding(
            get: { selection.wrappedValue ?? "" },
            set: { selection.wrappedValue = $0.isEmpty ? nil : $0 }
        )) {
            Text(defaultLabel).tag("")
            ForEach(coordinator.inputDevices) { dev in
                Text(dev.isBluetooth ? "\(dev.name) (Bluetooth HFP)" : dev.name)
                    .tag(dev.uid)
            }
        }
    }
}

private struct EngineSettingsTab: View {
    @Bindable var coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("Cohere Transcribe 2.0") {
                Picker("Model Variant", selection: $coordinator.settings.modelVariant) {
                    ForEach(ModelVariant.allCases) { variant in
                        let installed = SussurroEngineRouter.inspectModelFolder(for: variant).hasRequiredWeights
                        let missingLabel = (variant == .nanoCoreML || variant == .kirinki110M) ? "Not Installed" : "Not Exported"
                        Text(installed ? variant.displayName : "\(variant.displayName) · \(missingLabel)")
                            .tag(variant)
                    }
                }

                if coordinator.settings.modelVariant == .nanoCoreML {
                    let coreMLInstalled = SussurroEngineRouter.inspectModelFolder(for: .nanoCoreML).hasRequiredWeights
                    let usingOverride = CohereCoreMLModelStore.isUsingOverrideDirectory
                    if coordinator.isInstallingCoreML {
                        ProgressView(coordinator.coreMLInstallStatus)
                    } else if !coreMLInstalled {
                        Button("Download & Compile Core ML (~519 MB)") {
                            Task { await coordinator.downloadCoreMLModel() }
                        }
                        .disabled(usingOverride)
                        if CohereCoreMLInstaller.hasKeptDownload() {
                            Button("Discard Partial Download", role: .destructive) {
                                Task { await coordinator.removeCoreMLModel() }
                            }
                            .disabled(usingOverride || coordinator.isDictationActive)
                        }
                    } else {
                        Button("Remove Core ML Bundle", role: .destructive) {
                            Task { await coordinator.removeCoreMLModel() }
                        }
                        .disabled(usingOverride || coordinator.isDictationActive)
                    }
                    if usingOverride {
                        Text("Custom directory override (SUSSURRO_COHERE_COREML_DIR) is managed externally and read-only.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !coordinator.isInstallingCoreML && !coordinator.coreMLInstallStatus.isEmpty {
                        Text(coordinator.coreMLInstallStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Apple Neural Engine INT8 encoder (5/15/35 s) & decoder with 10 ms word timestamps (Whisper Notes Apache 2.0 conversion).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                let kirinkiInstalled = SussurroEngineRouter.inspectModelFolder(for: .kirinki110M).hasRequiredWeights
                if coordinator.settings.modelVariant == .kirinki110M || kirinkiInstalled {
                    let usingKirinkiOverride = KirinkiCoreMLModelStore.isUsingOverrideDirectory
                    if coordinator.isInstallingKirinki {
                        ProgressView(coordinator.kirinkiInstallStatus)
                    } else if !kirinkiInstalled {
                        Button("Download Kirinki-110M (EN · ~74 MB)") {
                            Task { await coordinator.downloadKirinkiModel() }
                        }
                        .disabled(usingKirinkiOverride)
                        if KirinkiCoreMLInstaller.hasKeptDownload() {
                            Button("Discard Partial Download", role: .destructive) {
                                Task { await coordinator.removeKirinkiModel() }
                            }
                            .disabled(usingKirinkiOverride || coordinator.isDictationActive)
                        }
                    } else {
                        Toggle("Use Kirinki-110M for English (Edit-14M + ITN)", isOn: $coordinator.settings.preferKirinkiForEnglish)
                        Button("Remove Kirinki-110M Bundle", role: .destructive) {
                            Task { await coordinator.removeKirinkiModel() }
                        }
                        .disabled(usingKirinkiOverride || coordinator.isDictationActive)
                    }
                    if usingKirinkiOverride {
                        Text("Custom directory override (SUSSURRO_KIRINKI_COREML_DIR) is managed externally and read-only.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !coordinator.isInstallingKirinki && !coordinator.kirinkiInstallStatus.isEmpty {
                        Text(coordinator.kirinkiInstallStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("English-only 74 MB Core ML bundle with 1.1 ms Kirinki-Edit-14M cleanup and deterministic ITN (Feanor Labs, CC BY 4.0 / Apache 2.0). Other languages always route to Cohere.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("Default Language", selection: $coordinator.settings.language) {
                    ForEach(SupportedLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }

                Picker("Transcript Mode", selection: $coordinator.settings.transcriptMode) {
                    ForEach(TranscriptMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Picker("Decoder Precision", selection: $coordinator.settings.quantization) {
                    ForEach(QuantizationMode.allCases) { q in
                        Text(q.displayName).tag(q)
                    }
                }
                .disabled(!coordinator.modelFolderStatus.supportsDecoderPrecisionSelection)

                if !coordinator.modelFolderStatus.supportsDecoderPrecisionSelection {
                    Text("Pre-quantized and 3-bit compact bundles use their stored decoder weights.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Word-Level Timestamps (Karaoke & Subtitles)", isOn: $coordinator.settings.wordTimestampsEnabled)
                    .disabled(!coordinator.modelFolderStatus.hasWordTimestamps)

                if !coordinator.modelFolderStatus.hasWordTimestamps {
                    Text("Word timestamps require Nano weights exported with alignment heads.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                let beamSearchBinding = coordinator.modelFolderStatus.supportsBeamSearch
                    ? $coordinator.settings.beamSearchEnabled
                    : .constant(false)

                Toggle("Micro-Beam Search (Higher Accuracy, ~2x Slower)", isOn: beamSearchBinding)
                    .disabled(
                        !coordinator.modelFolderStatus.supportsBeamSearch
                            || (coordinator.settings.wordTimestampsEnabled && coordinator.modelFolderStatus.hasWordTimestamps)
                            || (coordinator.settings.quantization != .int4 && coordinator.modelFolderStatus.supportsDecoderPrecisionSelection)
                    )

                if !coordinator.modelFolderStatus.supportsBeamSearch && coordinator.modelFolderStatus.bundleKind == .compact3Bit {
                    Text("Micro-beam search needs a compact model with a Q4 or trellis-coded decoder.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !coordinator.modelFolderStatus.supportsBeamSearch {
                    Text("Micro-beam search is not available with the Core ML runtime.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if coordinator.settings.wordTimestampsEnabled && coordinator.modelFolderStatus.hasWordTimestamps {
                    Text("Beam search runs when word timestamps are turned off.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if coordinator.settings.quantization != .int4 && coordinator.modelFolderStatus.supportsDecoderPrecisionSelection {
                    Text("Beam search requires 4-bit precision (4-bit output head).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if coordinator.modelFolderStatus.bundleKind == .coreMLNano || coordinator.modelFolderStatus.bundleKind == .kirinki110M {
                    let backendLabel = coordinator.modelFolderStatus.bundleKind == .kirinki110M
                        ? "Apple Neural Engine (Kirinki-110M · EN + Edit-14M)"
                        : "Apple Neural Engine (Core ML · 10 ms Word Timestamps)"
                    LabeledContent("Encoder Backend", value: backendLabel)
                } else {
                    Picker("Encoder Backend", selection: $coordinator.settings.encoderPreference) {
                        Text("Metal GPU (Default · Word Timestamps)").tag(EncoderPreference.gpu)
                        Text(
                            coordinator.modelFolderStatus.supportsNeuralEngine
                            ? "Neural Engine (ANE · Fast, No Word Timestamps)"
                            : "Neural Engine (Nano + encoder.mlmodelc only)"
                        )
                        .tag(EncoderPreference.neuralEngine)
                    }
                    .disabled(!coordinator.modelFolderStatus.supportsNeuralEngine)
                }

                Picker("Unload Idle Model", selection: $coordinator.settings.idleUnloadMinutes) {
                    Text("Keep Loaded (~30 ms Latency)").tag(0)
                    Text("After 5 Minutes").tag(5)
                    Text("After 15 Minutes").tag(15)
                }

                LabeledContent("Engine Status", value: coordinator.engineStatus.label)

                if let info = coordinator.loadedEngineInfo {
                    LabeledContent(
                        "Runtime Profile",
                        value: "\(info.gpuProfile) · enc: \(info.encoderWeights) · dec: \(info.decoderPrecisionLabel)"
                    )
                }
            }

            Section("Apple Intelligence on This Mac") {
                Picker("Polish Mode", selection: $coordinator.settings.polishMode) {
                    ForEach(PolishMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Picker("On-Demand Polish (sussurro://toggle-polish)", selection: $coordinator.settings.onDemandPolishMode) {
                    ForEach(PolishMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                LabeledContent("Availability", value: coordinator.foundationModelsAvailability.label)
            }

            Section("Per-App Polish & Terminal Routing") {
                if coordinator.settings.appOverrides.isEmpty {
                    Text("No per-app overrides configured. Default Polish Mode applies everywhere.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach($coordinator.settings.appOverrides) { $override in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(override.appName)
                                    .font(.callout.weight(.medium))
                                Text(override.bundleIdentifier)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: $override.polishMode) {
                                ForEach(PolishMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 150)
                            Picker("", selection: $override.autoSubmitKey) {
                                ForEach(AutoSubmitKey.allCases) { key in
                                    Text(key.displayName).tag(key)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 110)
                            Toggle("1-Line", isOn: $override.terminalSingleLinePaste)
                                .toggleStyle(.checkbox)
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                coordinator.settings.appOverrides.removeAll { $0.id == override.id }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Menu("Add Preset App Override") {
                        Button("Ghostty (Technical / 1-Line)") {
                            upsertOverride(bundleID: "com.mitchellh.ghostty", name: "Ghostty", mode: .codeComment, singleLine: true)
                        }
                        Button("VS Code (Technical)") {
                            upsertOverride(bundleID: "com.microsoft.VSCode", name: "VS Code", mode: .codeComment, singleLine: false)
                        }
                        Button("Xcode (Technical)") {
                            upsertOverride(bundleID: "com.apple.dt.Xcode", name: "Xcode", mode: .codeComment, singleLine: false)
                        }
                        Button("Mail (Email / Message)") {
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
    @State private var sampleInput = "Testando o coerimetal no macbook."

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("Heard as (e.g. coerimetal)", text: $newFind)
                    .onSubmit(addRule)
                TextField("Replace with (e.g. cohere-metal)", text: $newReplace)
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
                        TextField("Replace", text: $rule.replace)
                        Toggle("Word", isOn: $rule.wholeWord)
                            .toggleStyle(.checkbox)
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            coordinator.settings.replacementRules.removeAll { $0.id == rule.id }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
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
                Label("Personal Vocabulary", systemImage: "text.book.closed")
                    .font(.headline)
                Text("Add names and terms for phonetic correction. Sync with iOS in Companion & Sync.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("Add term (e.g. Sussurro, ChargeBee, GraphQL)", text: $newVocabWord)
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
                Text("URLs, emails, and backtick code spans (`...`) are protected from replacement automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Live tester input", text: $sampleInput)
                    .textFieldStyle(.roundedBorder)
                Text("Result: \(ReplacementDictionary.apply(sampleInput, rules: coordinator.settings.replacementRules, vocabulary: coordinator.settings.personalVocabulary))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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

    var body: some View {
        Form {
            Section("macOS Privacy & Security") {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Microphone")
                            .font(.headline)
                        Text("Required to capture speech on demand.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Label(
                        coordinator.micAuthorized ? "Granted" : "Not Granted",
                        systemImage: coordinator.micAuthorized ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(coordinator.micAuthorized ? .green : .orange)
                    if !coordinator.micAuthorized {
                        Button("Grant") {
                            Task { _ = await coordinator.requestMicrophoneAccess() }
                        }
                    }
                }

                HStack {
                    VStack(alignment: .leading) {
                        Text("Accessibility")
                            .font(.headline)
                        Text("Needed for auto-pasting (⌘V) and Right Option Push-to-Talk.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Label(
                        coordinator.accessibilityTrusted ? "Granted" : "Not Granted",
                        systemImage: coordinator.accessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(coordinator.accessibilityTrusted ? .green : .orange)
                    if !coordinator.accessibilityTrusted {
                        Button("Prompt / Open Settings") {
                            coordinator.requestAccessibilityAccess()
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }

                Button("Re-check Permissions") {
                    coordinator.refreshPermissions()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { coordinator.refreshPermissions() }
    }
}

private struct CompanionSyncSettingsTab: View {
    @Bindable var coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("iOS Companion Server (Opt-In, Authenticated)") {
                Toggle("Enable LAN / Tailscale Companion Offload", isOn: $coordinator.settings.companionServerEnabled)
                TextField(
                    "Tailscale Host / IP (optional)",
                    text: Binding(
                        get: { coordinator.settings.companionTailscaleHost ?? "" },
                        set: { coordinator.settings.companionTailscaleHost = $0.isEmpty ? nil : $0 }
                    )
                )
                LabeledContent(
                    "Server Status",
                    value: coordinator.companionServerRunning
                        ? "Listening on port \(coordinator.companionListeningPort)"
                        : "Stopped"
                )
                if coordinator.companionServerRunning {
                    Button("Issue New One-Time Pairing Payload") {
                        Task { await coordinator.regenerateCompanionPairingPayload() }
                    }
                    if !coordinator.companionPairingJSON.isEmpty {
                        HStack {
                            Text(coordinator.companionPairingJSON)
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(2)
                                .textSelection(.enabled)
                            Spacer()
                            Button("Copy") {
                                ClipboardManager.writeText(coordinator.companionPairingJSON, transient: false)
                            }
                        }
                    }
                }
            }

            Section("Local OpenAI-Compatible API · 127.0.0.1") {
                Toggle("Enable Local /v1/audio/transcriptions Endpoint", isOn: $coordinator.settings.localOpenAIAPIEnabled)
                LabeledContent(
                    "Loopback API Status",
                    value: coordinator.localOpenAIAPIRunning
                        ? "http://127.0.0.1:\(coordinator.localOpenAIAPIListeningPort)/v1/audio/transcriptions"
                        : "Stopped"
                )
                if coordinator.localOpenAIAPIRunning {
                    let curlSample = "curl -F file=@clip.m4a -F response_format=verbose_json http://127.0.0.1:\(coordinator.localOpenAIAPIListeningPort)/v1/audio/transcriptions"
                    HStack {
                        Text(curlSample)
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Copy") {
                            ClipboardManager.writeText(curlSample, transient: false)
                        }
                    }
                }
            }

            Section("iCloud Sync (History & Dictionary)") {
                Toggle("Sync Transcripts & Dictionary via iCloud", isOn: $coordinator.settings.iCloudSyncEnabled)
                LabeledContent("Status", value: coordinator.cloudSyncStatus.label)
                Button("Sync Now") {
                    Task { await coordinator.syncWithICloudNow() }
                }
                .disabled(!coordinator.settings.iCloudSyncEnabled)
            }
        }
        .formStyle(.grouped)
    }
}

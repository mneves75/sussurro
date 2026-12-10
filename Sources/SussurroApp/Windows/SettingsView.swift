import Carbon
import ServiceManagement
import SussurroCore
import SwiftUI

struct SettingsView: View {
    let coordinator: DictationCoordinator

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettingsTab(coordinator: coordinator)
            }
            Tab("Hotkeys", systemImage: "command") {
                HotkeysSettingsTab(coordinator: coordinator)
            }
            Tab("Audio", systemImage: "mic") {
                AudioSettingsTab(coordinator: coordinator)
            }
            Tab("Engine & AI", systemImage: "cpu") {
                EngineSettingsTab(coordinator: coordinator)
            }
            Tab("Dictionary", systemImage: "text.book.closed") {
                DictionarySettingsTab(coordinator: coordinator)
            }
            Tab("Permissions", systemImage: "lock.shield") {
                PermissionsSettingsTab(coordinator: coordinator)
            }
        }
        .frame(minWidth: 580, idealWidth: 620, minHeight: 460)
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

                Toggle("Show Live Rolling Preview While Speaking (~0.6s)", isOn: $coordinator.settings.livePreviewEnabled)

                Toggle("Play Subtle Audio Cues on Start/Stop", isOn: $coordinator.settings.audioCuesEnabled)
            }

            Section("Insertion & History") {
                Toggle("Auto-Paste into Active App (Safe Clipboard Restore)", isOn: $coordinator.settings.autoPasteEnabled)

                Stepper(
                    "Clipboard Restore Delay: \(coordinator.settings.restoreClipboardDelayMs) ms",
                    value: $coordinator.settings.restoreClipboardDelayMs,
                    in: 100...1000,
                    step: 50
                )

                Toggle("Save Audio Clips in History (Enables Word-Synced Replay)", isOn: $coordinator.settings.saveAudioInHistory)

                LabeledContent("Saved Transcripts", value: "\(coordinator.history.count) (\(formattedClipsSize) audio)")
            }

            Section("Model Cache") {
                LabeledContent("Location", value: coordinator.modelFolderStatus.folderURL.path)
                LabeledContent(
                    "Weights",
                    value: coordinator.modelFolderStatus.hasRequiredWeights ? "Installed" : "Missing"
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

                LabeledContent(
                    "Event Tap Status",
                    value: coordinator.pttMonitorActive ? "Active" : "Inactive (Grant Accessibility or enable key)"
                )
            }

            Section("Standard Shortcut (Zero Permissions Needed)") {
                Toggle("Enable Global Toggle Shortcut (⌥ Space)", isOn: $coordinator.settings.carbonHotKeyEnabled)
            }

            Section("URL Scheme Automation (AeroSpace / Raycast / Scripts)") {
                Toggle("Enable URL Commands (sussurro://toggle|start|stop)", isOn: $coordinator.settings.urlAutomationEnabled)
                Toggle("Allow sussurro://paste-last (Opt-In)", isOn: $coordinator.settings.allowURLPasteLast)
                    .disabled(!coordinator.settings.urlAutomationEnabled)

                Text("open -g sussurro://toggle")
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
    let coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("Microphone Input (Prevents AirPods HFP Audio Drop)") {
                Picker("Input Device", selection: Binding(
                    get: { coordinator.settings.pinnedInputDeviceUID ?? "" },
                    set: { coordinator.settings.pinnedInputDeviceUID = $0.isEmpty ? nil : $0 }
                )) {
                    Text("System Default Microphone").tag("")
                    ForEach(coordinator.inputDevices) { dev in
                        Text(dev.isBluetooth ? "\(dev.name) (Bluetooth HFP)" : dev.name)
                            .tag(dev.uid)
                    }
                }

                if let uid = coordinator.settings.pinnedInputDeviceUID,
                   let selected = coordinator.inputDevices.first(where: { $0.uid == uid }),
                   selected.isBluetooth {
                    Text("Tip: Pinning your MacBook Pro Microphone keeps AirPods in high-quality A2DP stereo playback.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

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
}

private struct EngineSettingsTab: View {
    @Bindable var coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("Cohere Transcribe 2.0 Nano") {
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

                Toggle("Word-Level Timestamps (Karaoke & Subtitles)", isOn: $coordinator.settings.wordTimestampsEnabled)

                Picker("Encoder Backend", selection: $coordinator.settings.encoderPreference) {
                    Text("Metal GPU (Default · Word Timestamps)").tag(EncoderPreference.gpu)
                    Text(
                        coordinator.modelFolderStatus.hasNeuralEngineEncoder
                        ? "Neural Engine (ANE · Fast, No Word Timestamps)"
                        : "Neural Engine (Export encoder.mlmodelc first)"
                    )
                    .tag(EncoderPreference.neuralEngine)
                }

                Picker("Unload Idle Model", selection: $coordinator.settings.idleUnloadMinutes) {
                    Text("Keep Loaded (~30 ms Latency)").tag(0)
                    Text("After 5 Minutes").tag(5)
                    Text("After 15 Minutes").tag(15)
                }

                LabeledContent("Engine Status", value: coordinator.engineStatus.label)
            }

            Section("On-Device Apple Intelligence Post-Processing") {
                Picker("Polish Mode", selection: $coordinator.settings.polishMode) {
                    ForEach(PolishMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                LabeledContent("Availability", value: coordinator.foundationModelsAvailability.label)
            }
        }
        .formStyle(.grouped)
    }
}

private struct DictionarySettingsTab: View {
    @Bindable var coordinator: DictationCoordinator
    @State private var newFind = ""
    @State private var newReplace = ""
    @State private var sampleInput = "Testando o coerimetal no macbook."

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("Heard as (e.g. coerimetal)", text: $newFind)
                    .onSubmit(addRule)
                TextField("Replace with (e.g. cohere-metal)", text: $newReplace)
                    .onSubmit(addRule)
                Button("Add Rule", action: addRule)
                    .disabled(newFind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            List {
                ForEach($coordinator.settings.replacementRules) { $rule in
                    HStack(spacing: 10) {
                        Toggle("", isOn: $rule.isEnabled)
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
            .frame(minHeight: 200)

            VStack(alignment: .leading, spacing: 4) {
                TextField("Live tester input", text: $sampleInput)
                    .textFieldStyle(.roundedBorder)
                Text("Result: \(ReplacementDictionary.apply(sampleInput, rules: coordinator.settings.replacementRules))")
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

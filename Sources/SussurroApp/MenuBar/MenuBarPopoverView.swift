import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

struct MenuBarPopoverView: View {
    let coordinator: DictationCoordinator
    let openHistoryWindow: () -> Void
    let openSettingsWindow: () -> Void

    @State private var copiedEntryID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            quickControlsSection
            Divider()
            recentTranscriptsSection
            Divider()
            footerActions
        }
        .padding(14)
        .frame(width: 356)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sussurro")
                    .font(.headline)
                Text(coordinator.engineStatus.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if coordinator.phase.isRecording {
                Button("Stop", systemImage: "stop.fill") {
                    coordinator.stopRecording()
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .controlSize(.small)
            } else {
                Button("Dictate", systemImage: "mic.fill") {
                    coordinator.startRecording(handsFree: true)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
            }
        }
    }

    private var quickControlsSection: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Picker("Language", selection: languageBinding) {
                        Text("PT").tag(SupportedLanguage.pt)
                        Text("EN").tag(SupportedLanguage.en)
                        Text("Auto").tag(SupportedLanguage.auto)
                        if ![SupportedLanguage.pt, .en, .auto].contains(coordinator.settings.language) {
                            Text(coordinator.settings.language.shortBadge).tag(coordinator.settings.language)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Picker("Mode", selection: modeBinding) {
                        Text("Clean").tag(TranscriptMode.clean)
                        Text("Verbatim").tag(TranscriptMode.verbatim)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                HStack(spacing: 8) {
                    Menu {
                        ForEach(PolishMode.allCases) { mode in
                            Button(mode.displayName) {
                                coordinator.settings.polishMode = mode
                            }
                        }
                    } label: {
                        Label(
                            "Polish: \(coordinator.settings.polishMode.displayName)",
                            systemImage: "sparkles"
                        )
                        .font(.caption)
                    }
                    .buttonStyle(.glass)
                    .disabled(!coordinator.foundationModelsAvailability.isAvailable && coordinator.settings.polishMode == .off)

                    Spacer()

                    Button(coordinator.settings.quantization.shortLabel) {
                        coordinator.settings.quantization =
                            coordinator.settings.quantization == .int8 ? .int4 : .int8
                    }
                    .buttonStyle(.glass)
                    .font(.caption.monospaced())
                    .help("Toggle 8-bit (max PT-BR accuracy) vs 4-bit (max speed)")
                }
            }
        }
    }

    private var recentTranscriptsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent Transcripts")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let latest = coordinator.history.first {
                    Button("Paste Last") {
                        coordinator.pasteEntry(latest)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            if coordinator.history.isEmpty {
                Text("Hold \(coordinator.settings.modifierPTTKey.displayName) or press ⌥Space anywhere to dictate.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(coordinator.history.prefix(5)) { entry in
                    recentRow(entry)
                }
            }
        }
    }

    private func recentRow(_ entry: HistoryEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.finalText)
                    .font(.callout)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Text(entry.language.shortBadge)
                    Text("·")
                    Text(String(format: "%.0f ms", entry.timing.totalMs))
                    Text("·")
                    Text(entry.createdAt, style: .time)
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Button(
                copiedEntryID == entry.id ? "Copied" : "Copy",
                systemImage: copiedEntryID == entry.id ? "checkmark" : "doc.on.doc"
            ) {
                coordinator.copyEntry(entry)
                copiedEntryID = entry.id
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Copy transcript")
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .onTapGesture {
            coordinator.selectedHistoryID = entry.id
            openHistoryWindow()
        }
    }

    private var footerActions: some View {
        HStack {
            Button("Transcribe File…", systemImage: "waveform.badge.plus") {
                pickAudioFile()
            }
            .buttonStyle(.borderless)
            .font(.caption)

            Spacer()

            Button("History", systemImage: "clock.arrow.circlepath") {
                openHistoryWindow()
            }
            .buttonStyle(.borderless)
            .font(.caption)

            Button("Settings", systemImage: "gearshape") {
                openSettingsWindow()
            }
            .buttonStyle(.borderless)
            .font(.caption)

            Button("Quit", systemImage: "power") {
                NSApp.terminate(nil)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.caption)
            .help("Quit Sussurro")
        }
    }

    private var languageBinding: Binding<SupportedLanguage> {
        Binding(
            get: { coordinator.settings.language },
            set: { coordinator.settings.language = $0 }
        )
    }

    private var modeBinding: Binding<TranscriptMode> {
        Binding(
            get: { coordinator.settings.transcriptMode },
            set: { coordinator.settings.transcriptMode = $0 }
        )
    }

    private func pickAudioFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio, .mpeg4Movie, .quickTimeMovie]
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url {
            coordinator.transcribeFile(url: url)
        }
    }
}

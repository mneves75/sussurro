import SussurroCore
import SwiftUI

struct MenuBarPopoverView: View {
    let coordinator: DictationCoordinator
    let openHistoryWindow: () -> Void
    let openSettingsWindow: () -> Void
    let openAboutWindow: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copiedEntryID: UUID?
    @State private var copyResetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            if let progress = coordinator.phase.activeProgress {
                liveProgressBanner(progress)
            }
            quickControlsSection
                .disabled(coordinator.phase.isBusy)
            Divider()
            recentTranscriptsSection
            Divider()
            footerActions
        }
        .padding(16)
        .frame(width: 404)
        .onDisappear {
            copyResetTask?.cancel()
            copiedEntryID = nil
        }
    }

    private var statusColor: Color {
        switch coordinator.engineStatus {
        case .ready: .green
        case .loading, .unloaded: .orange
        case .missingModel, .failed: .red
        }
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            LiveVoiceSignal(coordinator: coordinator)
                .frame(width: 44, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text("Sussurro")
                    .font(.title3.weight(.semibold))
                HStack(spacing: 6) {
                    Circle()
                        .fill(coordinator.phase.isRecording ? Color.red : statusColor)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(coordinator.phase.isRecording ? String(localized: "Recording") : coordinator.engineStatus.studioLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if case .missingModel = coordinator.engineStatus {
                Button("Settings") {
                    openSettingsWindow()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            } else if coordinator.phase.isRecording {
                Button("Stop", systemImage: "stop.fill") {
                    coordinator.stopRecording()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
            } else {
                Button("Dictate", systemImage: "mic.fill") {
                    coordinator.startRecording(handsFree: true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(coordinator.phase.isBusy)
            }
        }
    }

    private var quickControlsSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("Language", selection: languageBinding) {
                    ForEach(SupportedLanguage.allCases) { language in
                        Text(language.studioLabel).tag(language)
                    }
                }
                .labelsHidden()
                .accessibilityLabel("Dictation language")
                .frame(maxWidth: .infinity, alignment: .leading)

                Picker("Transcript style", selection: modeBinding) {
                    ForEach(TranscriptMode.allCases) { mode in
                        Text(mode.studioLabel).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(minWidth: 146)
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(PolishMode.allCases) { mode in
                        Button(mode.studioLabel) {
                            coordinator.settings.polishMode = mode
                        }
                    }
                } label: {
                    Label(
                        "Editing · \(coordinator.settings.polishMode.studioLabel)",
                        systemImage: "sparkles"
                    )
                    .font(.caption)
                    .lineLimit(1)
                }
                .menuStyle(.button)
                .controlSize(.small)
                .disabled(!coordinator.foundationModelsAvailability.isAvailable && coordinator.settings.polishMode == .off)

                Spacer()

                Button {
                    coordinator.settings.quantization = switch coordinator.settings.quantization {
                    case .int4: .balanced
                    case .balanced: .int8
                    case .int8: .int4
                    }
                } label: {
                    Text(coordinator.settings.quantization.studioShortLabel)
                        .font(.caption.monospaced().weight(.semibold))
                        .frame(minWidth: 38)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!coordinator.modelFolderStatus.supportsDecoderPrecisionSelection)
                .accessibilityLabel("Decoder precision")
                .accessibilityValue(coordinator.settings.quantization.studioLabel)
                .help("Change decoder precision")
            }
        }
    }

    private var recentTranscriptsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button("History", systemImage: "clock.arrow.circlepath") {
                    coordinator.showingLiveStudio = false
                    openHistoryWindow()
                }
                .buttonStyle(.borderless)
                .font(.headline)
                Spacer()
                if let latest = coordinator.history.first {
                    Button("Paste Last") {
                        coordinator.pasteEntry(latest)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .disabled(coordinator.phase.isBusy)
                }
            }

            if coordinator.history.isEmpty {
                Text(coordinator.dictationHint)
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
            Button {
                coordinator.showingLiveStudio = false
                coordinator.selectedHistoryID = entry.id
                openHistoryWindow()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.preferredTranscript)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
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
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Button {
                triggerCopy(entry)
            } label: {
                Image(systemName: copiedEntryID == entry.id ? "checkmark" : "doc.on.doc")
                    .frame(width: 24, height: 24)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(copiedEntryID == entry.id ? String(localized: "Copied") : String(localized: "Copy transcript"))
            .help("Copy transcript")
        }
    }

    private var footerActions: some View {
        HStack {
            Button("Transcribe File…", systemImage: "waveform.badge.plus") {
                if let url = AudioFilePicker.pickMediaFile() {
                    coordinator.transcribeFile(url: url)
                }
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .disabled(coordinator.phase.isBusy)

            Spacer()

            Button("Studio", systemImage: "waveform") {
                coordinator.showingLiveStudio = true
                openHistoryWindow()
            }
            .buttonStyle(.borderless)
            .font(.caption)

            Button("Settings", systemImage: "gearshape") {
                openSettingsWindow()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.caption)
            .accessibilityLabel("Settings")
            .help("Settings (⌘,)")

            Button("About", systemImage: "info.circle") {
                openAboutWindow()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.caption)
            .accessibilityLabel("About Sussurro")
            .help("About Sussurro")

            Button("Quit", systemImage: "power") {
                NSApp.terminate(nil)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.caption)
            .accessibilityLabel("Quit Sussurro")
            .help("Quit Sussurro")
        }
    }

    private func liveProgressBanner(_ progress: TranscriptionProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(progress.displaySource)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(String(format: "%.0f%%", progress.fractionCompleted * 100.0))
                    .font(.caption.monospacedDigit().weight(.semibold))
            }

            ProgressView(value: progress.fractionCompleted, total: 1.0)
                .progressViewStyle(.linear)

            HStack {
                Text(progress.stage.studioLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Open Studio") {
                    coordinator.showLiveStudio()
                }
                .buttonStyle(.link)
                .font(.caption2)

                Button("Cancel") {
                    coordinator.cancelTranscription()
                }
                .buttonStyle(.link)
                .tint(.red)
                .font(.caption2)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
    }

    private func triggerCopy(_ entry: HistoryEntry) {
        coordinator.copyEntry(entry)
        copiedEntryID = entry.id
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            if copiedEntryID == entry.id {
                copiedEntryID = nil
            }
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
}

import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

struct HistoryWindowView: View {
    @Bindable var coordinator: DictationCoordinator
    let openSettingsWindow: () -> Void
    let openAboutWindow: () -> Void

    @State private var searchText = ""
    @State private var isDropTargeted = false
    @State private var showClearConfirmation = false
    @State private var entryToDelete: UUID?
    @State private var invalidDropAlert = false

    private var query: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredEntries: [HistoryEntry] {
        guard !query.isEmpty else { return coordinator.history }
        return coordinator.history.filter {
            $0.preferredTranscript.localizedCaseInsensitiveContains(query) ||
            $0.displaySource.localizedCaseInsensitiveContains(query)
        }
    }

    private func selectedEntry(in entries: [HistoryEntry]) -> HistoryEntry? {
        if let id = coordinator.selectedHistoryID,
           let found = entries.first(where: { $0.id == id }) {
            return found
        }
        return entries.first
    }

    private var sidebarSelectionBinding: Binding<UUID?> {
        Binding(
            get: { coordinator.showingLiveStudio ? nil : coordinator.selectedHistoryID },
            set: { newID in
                if let newID {
                    coordinator.showingLiveStudio = false
                    coordinator.selectedHistoryID = newID
                }
            }
        )
    }

    var body: some View {
        let entries = filteredEntries
        let activeEntry = selectedEntry(in: entries)
        NavigationSplitView {
            VStack(spacing: 0) {
                liveStudioSidebarButton
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 6)

                dropZoneBanner
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)

                HStack {
                    Text(query.isEmpty ? String(localized: "History") : String(localized: "Results"))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(entries.count, format: .number)
                        .monospacedDigit()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)
                .padding(.vertical, 6)

                if entries.isEmpty {
                    ContentUnavailableView(
                        query.isEmpty ? String(localized: "No Transcripts") : String(localized: "No Results"),
                        systemImage: query.isEmpty ? "mic.slash" : "magnifyingglass",
                        description: Text(
                            query.isEmpty
                            ? String(localized: "Start dictating in Live Studio or drop a file above.")
                            : String(localized: "No transcripts match “\(query)”.")
                        )
                    )
                    .frame(maxHeight: .infinity)
                } else {
                    List(entries, selection: sidebarSelectionBinding) { entry in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Label(entry.displaySource,
                                      systemImage: entry.isMicrophoneSource ? "mic" : "doc.audio")
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(entry.createdAt, format: .dateTime.day().month().hour().minute())
                                    .monospacedDigit()
                                    .layoutPriority(1)
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            Text(entry.preferredTranscript)
                                .font(.callout)
                                .lineLimit(2)
                            HStack(spacing: 6) {
                                Text(entry.language.shortBadge)
                                    .frame(minWidth: 26, alignment: .leading)
                                Spacer()
                                Text("\(formatDurationShort(entry.timing.audioSeconds)) · \(String(format: "%.0fx", entry.timing.rtfx))")
                                    .monospacedDigit()
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                        .tag(entry.id)
                        .contextMenu {
                            Button("Copy") { coordinator.copyEntry(entry) }
                            Button("Paste into Active App") { coordinator.pasteEntry(entry) }
                                .disabled(coordinator.phase.isBusy)
                            Divider()
                            Button("Delete…", role: .destructive) { entryToDelete = entry.id }
                                .disabled(coordinator.phase.isBusy)
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search history")
            .navigationSplitViewColumnWidth(min: 260, ideal: 310, max: 390)
        } detail: {
            if coordinator.phase.isBusy || coordinator.showingLiveStudio || activeEntry == nil {
                LiveStudioView(
                    coordinator: coordinator,
                    openSettingsWindow: openSettingsWindow,
                    onSelectHistoryEntry: { entry in
                        searchText = ""
                        coordinator.selectedHistoryID = entry.id
                        coordinator.showingLiveStudio = false
                    }
                )
            } else if let entry = activeEntry {
                TranscriptDetailView(entry: entry, coordinator: coordinator)
            }
        }
        .navigationTitle("Sussurro")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("Transcribe File…", systemImage: "waveform.badge.plus") {
                    if let url = AudioFilePicker.pickMediaFile() {
                        coordinator.transcribeFile(url: url)
                    }
                }
                .disabled(coordinator.phase.isBusy)
                .help("Transcribe audio or video (⌘O)")
            }

            ToolbarSpacer(.fixed)
            ToolbarItemGroup(placement: .automatic) {
                Button("Settings", systemImage: "gearshape") {
                    openSettingsWindow()
                }
                .labelStyle(.iconOnly)
                .help("Settings (⌘,)")

                Menu("More Options", systemImage: "ellipsis") {
                    Button("About Sussurro", systemImage: "info.circle", action: openAboutWindow)
                    if !coordinator.history.isEmpty {
                        Divider()
                        Button("Clear History…", systemImage: "trash", role: .destructive) {
                            showClearConfirmation = true
                        }
                        .disabled(coordinator.phase.isBusy)
                    }
                }
                .help("More Options")
            }
        }
        .alert("Delete this transcript?", isPresented: Binding(
            get: { entryToDelete != nil },
            set: { if !$0 { entryToDelete = nil } }
        ), presenting: entryToDelete) { id in
            Button("Delete", role: .destructive) { coordinator.deleteHistoryEntry(id) }
                .disabled(coordinator.phase.isBusy)
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            if coordinator.settings.iCloudSyncEnabled {
                Text("This permanently deletes the transcript and its audio. The deletion also syncs through iCloud.")
            } else {
                Text("This permanently deletes the transcript and its saved audio.")
            }
        }
        .alert("Delete all transcripts?", isPresented: $showClearConfirmation) {
            Button("Delete Transcripts and Audio", role: .destructive) {
                coordinator.clearHistory()
            }
            .disabled(coordinator.phase.isBusy)
            Button("Cancel", role: .cancel) {}
        } message: {
            if coordinator.settings.iCloudSyncEnabled {
                Text("This permanently deletes all transcripts and audio from this Mac. The deletion also syncs through iCloud.")
            } else {
                Text("This permanently deletes all transcripts and saved audio clips from this Mac.")
            }
        }
        .alert("Unsupported File", isPresented: $invalidDropAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Choose an audio or video file on this Mac, such as M4A, WAV, MP3, MP4 or MOV.")
        }
    }

    private var liveStudioSidebarButton: some View {
        let isActive = coordinator.phase.isBusy || coordinator.showingLiveStudio
        return Button {
            coordinator.showingLiveStudio = true
        } label: {
            HStack(spacing: 10) {
                LiveVoiceSignal(coordinator: coordinator)
                    .frame(width: 32, height: 25)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Live Studio")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(studioSidebarSubtitle)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isActive ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                in: .rect(cornerRadius: 10)
            )
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var studioSidebarSubtitle: String {
        switch coordinator.phase {
        case let .transcribing(progress):
            return String(format: "%.0f%% · %@", progress.fractionCompleted * 100.0, progress.stage.studioLabel)
        case .recording:
            return String(localized: "Recording…")
        case .polishing:
            return String(localized: "Editing with Apple Intelligence…")
        case .loadingModel:
            return String(localized: "Loading model…")
        default:
            return coordinator.engineStatus.studioLabel
        }
    }

    private var dropZoneBanner: some View {
        Button {
            if let url = AudioFilePicker.pickMediaFile() {
                coordinator.transcribeFile(url: url)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.doc")
                    .accessibilityHidden(true)
                Text(isDropTargeted ? String(localized: "Drop to transcribe") : String(localized: "Import Audio or Video…"))
                    .font(.caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                isDropTargeted ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                in: .rect(cornerRadius: 10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(coordinator.phase.isBusy)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    if AudioFilePicker.isSupportedMediaFile(url) {
                        coordinator.transcribeFile(url: url)
                    } else {
                        invalidDropAlert = true
                    }
                }
            }
            return true
        }
    }

    private func formatDurationShort(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s >= 3600 {
            return String(format: "%dh%02dm", s / 3600, (s % 3600) / 60)
        }
        if s >= 60 {
            return String(format: "%dm%02ds", s / 60, s % 60)
        }
        return "\(s)s"
    }
}

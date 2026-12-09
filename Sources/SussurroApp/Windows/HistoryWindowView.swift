import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

struct HistoryWindowView: View {
    @Bindable var coordinator: DictationCoordinator

    @State private var searchText = ""
    @State private var isDropTargeted = false

    private var filteredEntries: [HistoryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return coordinator.history }
        return coordinator.history.filter {
            $0.finalText.localizedCaseInsensitiveContains(query) ||
            $0.sourceName.localizedCaseInsensitiveContains(query)
        }
    }

    private var selectedEntry: HistoryEntry? {
        if let id = coordinator.selectedHistoryID,
           let found = filteredEntries.first(where: { $0.id == id }) {
            return found
        }
        return filteredEntries.first
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                dropZoneBanner
                    .padding(10)

                List(filteredEntries, selection: $coordinator.selectedHistoryID) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.finalText)
                            .font(.callout)
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            Text(entry.language.shortBadge)
                            Text("·")
                            Text(entry.sourceName)
                            Spacer()
                            Text(String(format: "%.0f ms", entry.timing.totalMs))
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                    .tag(entry.id)
                    .contextMenu {
                        Button("Copy") { coordinator.copyEntry(entry) }
                        Button("Paste into Active App") { coordinator.pasteEntry(entry) }
                        Divider()
                        Button("Delete", role: .destructive) { coordinator.deleteHistoryEntry(entry.id) }
                    }
                }
                .searchable(text: $searchText, prompt: "Search transcripts")
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 290, max: 360)
        } detail: {
            if let entry = selectedEntry {
                TranscriptDetailView(entry: entry, coordinator: coordinator)
            } else {
                ContentUnavailableView(
                    "No Transcript Selected",
                    systemImage: "waveform",
                    description: Text("Dictate with \(coordinator.settings.modifierPTTKey.displayName) or drop an audio/video file to transcribe.")
                )
            }
        }
        .navigationTitle("Sussurro History")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("Transcribe File…", systemImage: "waveform.badge.plus") {
                    pickFile()
                }
            }
            if !coordinator.history.isEmpty {
                ToolbarItem(placement: .automatic) {
                    Button("Clear All", systemImage: "trash", role: .destructive) {
                        coordinator.clearHistory()
                    }
                }
            }
        }
    }

    private var dropZoneBanner: some View {
        Button {
            pickFile()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.doc")
                Text("Drop audio/video or click to transcribe")
                    .font(.caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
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
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    coordinator.transcribeFile(url: url)
                }
            }
            return true
        }
    }

    private func pickFile() {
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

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
    @State private var invalidDropAlert = false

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
        NavigationSplitView {
            VStack(spacing: 0) {
                liveStudioSidebarButton
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 6)

                dropZoneBanner
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)

                if filteredEntries.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "Nenhuma Transcrição" : "Sem Resultados",
                        systemImage: searchText.isEmpty ? "mic.slash" : "magnifyingglass",
                        description: Text(
                            searchText.isEmpty
                            ? "Use o Estúdio ao vivo ou solte um arquivo acima."
                            : "Nenhuma transcrição corresponde a \"\(searchText)\"."
                        )
                    )
                    .frame(maxHeight: .infinity)
                } else {
                    List(filteredEntries, selection: sidebarSelectionBinding) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.createdAt, format: .dateTime.day().month().hour().minute())
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(entry.finalText)
                                .font(.callout)
                                .lineLimit(2)
                            HStack(spacing: 6) {
                                Text(entry.language.shortBadge)
                                    .frame(minWidth: 26, alignment: .leading)
                                Text("·")
                                Text(entry.sourceName)
                                    .lineLimit(1)
                                Spacer()
                                Text(formatDurationShort(entry.timing.audioSeconds))
                                    .monospacedDigit()
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                        .tag(entry.id)
                        .contextMenu {
                            Button("Copiar") { coordinator.copyEntry(entry) }
                            Button("Colar no App Ativo") { coordinator.pasteEntry(entry) }
                            Divider()
                            Button("Apagar", role: .destructive) { coordinator.deleteHistoryEntry(entry.id) }
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Buscar no histórico")
            .navigationSplitViewColumnWidth(min: 260, ideal: 310, max: 390)
        } detail: {
            if coordinator.phase.isBusy || coordinator.showingLiveStudio || selectedEntry == nil {
                LiveStudioView(
                    coordinator: coordinator,
                    openSettingsWindow: openSettingsWindow,
                    onSelectHistoryEntry: { entry in
                        coordinator.selectedHistoryID = entry.id
                        coordinator.showingLiveStudio = false
                    }
                )
            } else if let entry = selectedEntry {
                TranscriptDetailView(entry: entry, coordinator: coordinator)
            }
        }
        .navigationTitle("Sussurro")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("Transcrever Arquivo…", systemImage: "waveform.badge.plus") {
                    if let url = AudioFilePicker.pickMediaFile() {
                        coordinator.transcribeFile(url: url)
                    }
                }
                .disabled(coordinator.phase.isBusy)
                .help("Transcrever arquivo de áudio ou vídeo (⌘O)")
            }
            if !coordinator.history.isEmpty {
                ToolbarSpacer(.fixed)
                ToolbarItem(placement: .automatic) {
                    Button("Limpar Tudo", systemImage: "trash", role: .destructive) {
                        showClearConfirmation = true
                    }
                    .help("Apagar todo o histórico de transcrições")
                }
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup(placement: .automatic) {
                Button("Ajustes", systemImage: "gearshape") {
                    openSettingsWindow()
                }
                .labelStyle(.iconOnly)
                .help("Ajustes (⌘,)")

                Button("Sobre o Sussurro", systemImage: "info.circle") {
                    openAboutWindow()
                }
                .labelStyle(.iconOnly)
                .help("Sobre o Sussurro")
            }
        }
        .confirmationDialog(
            "Apagar todo o histórico de transcrições?",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Apagar Transcrições e Áudios", role: .destructive) {
                coordinator.clearHistory()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Isso remove permanentemente \(coordinator.history.count) transcrições e clipes salvos em disco.")
        }
        .alert("Arquivo não suportado", isPresented: $invalidDropAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Solte um arquivo local de áudio ou vídeo (.m4a, .wav, .mp3, .flac, .aiff, .mp4, .mov).")
        }
    }

    private var liveStudioSidebarButton: some View {
        let isActive = coordinator.phase.isBusy || coordinator.showingLiveStudio || selectedEntry == nil
        return Button {
            coordinator.showingLiveStudio = true
        } label: {
            HStack(spacing: 10) {
                VoiceSignal(levels: coordinator.phase.isRecording ? coordinator.audioLevels : nil, compact: true)
                    .frame(width: 32, height: 25)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Estúdio ao vivo")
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
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isActive ? Color.accentColor.opacity(0.45) : .clear, lineWidth: 1)
            )
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var studioSidebarSubtitle: String {
        switch coordinator.phase {
        case let .transcribing(progress):
            return String(format: "%.0f%% · %@", progress.fractionCompleted * 100.0, progress.stage.displayLabel)
        case .recording:
            return "Gravando agora…"
        case .polishing:
            return "Polindo com Apple Intelligence…"
        case .loadingModel:
            return "Aquecendo Metal…"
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
                Text("Importar áudio ou vídeo…")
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

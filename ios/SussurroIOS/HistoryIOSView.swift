import SussurroCore
import SwiftUI

struct HistoryIOSView: View {
    @Bindable var model: AppModel
    @State private var searchText = ""

    @State private var deleting = false
    @State private var showProgress = false
    @State private var deletionError: String?

    private var l: AppUILanguage { model.uiLanguage }

    private var filteredEntries: [HistoryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.history }
        return model.history.filter {
            $0.finalText.localizedCaseInsensitiveContains(query)
                || $0.rawText.localizedCaseInsensitiveContains(query)
                || $0.sourceName.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        let results = filteredEntries
        List {
            ForEach(results) { entry in
                NavigationLink {
                    TranscriptDetailIOSView(entry: entry, model: model)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text(entry.createdAt, format: .dateTime.day().month().year().hour().minute())
                        } icon: {
                            Image(systemName: entry.audioFileName == nil ? "text.alignleft" : "waveform")
                                .foregroundStyle(.tint)
                        }
                        .font(.subheadline.weight(.medium))
                        Text(entry.preferredTranscript)
                            .lineLimit(3)
                        let source = entry.sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
                        Text("\(source.isEmpty ? "" : source + " · ")\(entry.language.shortBadge) · \(entry.timing.totalMs, specifier: "%.0f") ms")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
                .deleteDisabled(deleting)
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    Button(L10n.copy(l), systemImage: "doc.on.doc") {
                        ClipboardManager.writeText(entry.preferredTranscript)
                        AccessibilityNotification.Announcement(L10n.copied(l)).post()
                    }
                    .tint(.accentColor)
                }
            }
            .onDelete { offsets in
                guard !deleting else { return }
                deleting = true
                let toDelete = offsets.map { results[$0] }
                Task {
                    deletionError = await model.deleteHistoryEntries(toDelete)
                    deleting = false
                    if deletionError == nil {
                        let message = l.resolvedIsPortuguese ? "Exclusão concluída" : "Deletion complete"
                        AccessibilityNotification.Announcement(message).post()
                    }
                }
            }
        }
        .delayedProgress(while: deleting, visible: $showProgress)
        .overlay(alignment: .top) {
            if deleting && showProgress {
                ProgressView(l.resolvedIsPortuguese ? "Excluindo…" : "Deleting…")
                    .padding().background(.bar).allowsHitTesting(false)
            }
        }
        .alert(l.resolvedIsPortuguese ? "Falha ao excluir" : "Couldn’t delete",
               isPresented: Binding(get: { deletionError != nil }, set: { if !$0 { deletionError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deletionError ?? "")
        }
        .overlay {
            if model.history.isEmpty {
                ContentUnavailableView(
                    l.resolvedIsPortuguese ? "Sem transcrições" : "No transcripts yet",
                    systemImage: "text.bubble",
                    description: Text(
                        l.resolvedIsPortuguese
                            ? "Dite no Sussurro, pelo Teclado ou compartilhe um arquivo de áudio."
                            : "Dictate in Sussurro, from Sussurro Keyboard, or share an audio file."
                    )
                )
            } else if results.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .searchable(
            text: $searchText,
            prompt: l.resolvedIsPortuguese ? "Buscar transcrições ou origem" : "Search transcripts or source"
        )
        .navigationTitle(L10n.historyTitle(l))
    }
}

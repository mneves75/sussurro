import SussurroCore
import SwiftUI

struct HistoryIOSView: View {
    @Bindable var model: AppModel
    @State private var searchText = ""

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
        List {
            if filteredEntries.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty
                        ? (l.resolvedIsPortuguese ? "Sem Transcrições" : "No Transcripts Yet")
                        : (l.resolvedIsPortuguese ? "Sem Resultados" : "No Matches"),
                    systemImage: "text.bubble",
                    description: Text(
                        l.resolvedIsPortuguese
                            ? "Dite no Sussurro, pelo Teclado ou compartilhe um arquivo de áudio."
                            : "Dictate in Sussurro, from Sussurro Keyboard, or share an audio file."
                    )
                )
            } else {
                ForEach(filteredEntries) { entry in
                    NavigationLink {
                        TranscriptDetailIOSView(entry: entry, model: model)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.finalText)
                                .font(.body)
                                .lineLimit(3)
                            HStack(spacing: 8) {
                                Text(entry.language.shortBadge)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                                Text(entry.sourceName)
                                Spacer()
                                Text(String(format: "%.0f ms", entry.timing.totalMs))
                                    .monospacedDigit()
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .frame(minHeight: 44)
                    }
                }
                .onDelete { offsets in
                    let toDelete = offsets.map { filteredEntries[$0] }
                    Task { await model.deleteHistoryEntries(toDelete) }
                }
            }
        }
        .searchable(
            text: $searchText,
            prompt: l.resolvedIsPortuguese ? "Buscar transcrições ou origem" : "Search transcripts or source"
        )
        .navigationTitle(L10n.historyTitle(l))
    }
}

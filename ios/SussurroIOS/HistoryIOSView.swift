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
                if searchText.isEmpty {
                    ContentUnavailableView(
                        l.resolvedIsPortuguese ? "Nenhuma transcrição" : "No transcripts yet",
                        systemImage: "waveform",
                        description: Text(l.resolvedIsPortuguese
                            ? "Dite pelo teclado ou importe um arquivo de áudio."
                            : "Dictate from the keyboard or import an audio file.")
                    )
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            } else {
                ForEach(filteredEntries) { entry in
                    NavigationLink {
                        TranscriptDetailIOSView(entry: entry, model: model)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(entry.createdAt.formatted(date: .abbreviated, time: .shortened),
                                      systemImage: entry.sourceName == "Microphone" ? "mic" : "waveform")
                                Spacer()
                                Text(Duration.seconds(entry.timing.audioSeconds).formatted(.time(pattern: .minuteSecond)))
                                    .monospacedDigit()
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            Text(entry.finalText)
                                .font(.body)
                                .lineSpacing(2)
                                .lineLimit(3)
                            Text("\(entry.language.shortBadge) · \(entry.sourceName) · \(String(format: "%.0f ms", entry.timing.totalMs))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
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

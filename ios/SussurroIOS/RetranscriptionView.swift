import SussurroCore
import SwiftUI

private struct TranscriptProposal {
    let result: TranscriptionResult
    let finalText: String
    let polishMode: PolishMode
}

private enum ReviewFailure: Error {
    case missing, busy, empty
}

extension AppModel {
    fileprivate func previewTranscript(for entry: HistoryEntry) async throws -> TranscriptProposal {
        guard work.beginImport() else { throw ReviewFailure.busy }
        defer { finishWork() }
        guard let url = await clipURL(for: entry.audioFileName) else { throw ReviewFailure.missing }
        let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url)
        try Task.checkCancellation()
        let result = try await transcribeBestAvailable(samples: samples, language: entry.language, mode: entry.mode)
        try Task.checkCancellation()
        let polish = polishMode
        guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let text = await formattedTranscript(result.text, language: entry.language) else {
            throw ReviewFailure.empty
        }
        return TranscriptProposal(result: result, finalText: text, polishMode: polish)
    }
}

struct RetranscriptionView: View {
    let original: HistoryEntry
    let model: AppModel
    let onAccept: (HistoryEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var proposal: TranscriptProposal?
    @State private var message: String?
    @State private var generating = false
    @State private var saving = false
    private var pt: Bool { model.uiLanguage.resolvedIsPortuguese }

    var body: some View {
        NavigationStack {
            Form {
                Section(pt ? "Atual" : "Current") {
                    Text(original.preferredTranscript)
                }
                Section(pt ? "Nova versão" : "New version") {
                    if let proposal {
                        Text(proposal.finalText)
                        if proposal.finalText == original.preferredTranscript {
                            Text(pt ? "O texto é igual." : "The text is unchanged.")
                                .foregroundStyle(.secondary)
                        }
                    } else if generating {
                        ProgressView(L10n.transcribingPill(model.uiLanguage))
                    } else {
                        Text(pt
                            ? "Usa o idioma e o modo originais. Se o Companion estiver habilitado, o áudio poderá ser processado no Mac pareado."
                            : "Uses the original language and mode. If Companion is enabled, the paired Mac may process this audio.")
                        Button(pt ? "Gerar prévia" : "Generate preview") { generating = true }
                    }
                    if let message { Text(message).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle(pt ? "Transcrever novamente" : "Transcribe again")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel(model.uiLanguage)) { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let proposal {
                        Button(pt ? "Substituir" : "Replace") {
                            saving = true
                            Task { await accept(proposal) }
                        }
                        .disabled(saving || proposal.finalText == original.preferredTranscript)
                    }
                }
            }
            .interactiveDismissDisabled(saving)
            .task(id: generating) {
                guard generating else { return }
                message = nil
                defer { generating = false }
                do {
                    let preview = try await model.previewTranscript(for: original)
                    try Task.checkCancellation()
                    proposal = preview
                } catch ReviewFailure.missing {
                    message = pt ? "Áudio indisponível." : "Recording unavailable."
                } catch ReviewFailure.empty {
                    message = L10n.noSpeechCaptured(model.uiLanguage)
                } catch ReviewFailure.busy {
                    message = pt ? "Aguarde a tarefa atual terminar." : "Wait for the current task to finish."
                } catch {
                    message = pt ? "Falha na transcrição. Tente novamente." : "Transcription failed. Try again."
                }
            }
        }
    }

    private func accept(_ preview: TranscriptProposal) async {
        defer { saving = false }
        do {
            guard let entries = try await model.historyStore.replaceTranscript(
                expected: original, result: preview.result, finalText: preview.finalText, polishMode: preview.polishMode
            ), let saved = entries.first(where: { $0.id == original.id }) else {
                proposal = nil
                message = pt ? "O registro mudou ou perdeu o áudio. Reabra o Histórico."
                             : "The entry changed or lost its audio. Reopen History."
                model.history = await model.historyStore.loadEntries()
                return
            }
            model.history = entries
            onAccept(saved)
            dismiss()
        } catch {
            message = pt ? "Não foi possível salvar. Tente novamente." : "Could not save. Try again."
        }
    }
}

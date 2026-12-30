import SussurroCore
import SwiftUI

struct VocabularyReviewView: View {
    let model: AppModel
    let entry: HistoryEntry?
    @Environment(\.dismiss) private var dismiss
    @State private var heard = ""
    @State private var proposed = ""
    @State private var createRule = false
    private var pt: Bool { model.uiLanguage.resolvedIsPortuguese }
    private var source: String { heard.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var spelling: String { proposed.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let review = VocabularyReview(lines: proposed, existing: model.personalVocabulary, rules: model.replacementRules)
        let validSource = entry.map { entry in
            VocabularyReview.isEligible(source, in: entry.rawText, rules: model.replacementRules)
        } ?? true
        let canOfferRule = entry != nil && validSource && source != spelling && review.replacementTarget == spelling
        let saveRule = canOfferRule && createRule
        let canSave = entry == nil ? !review.additions.isEmpty : validSource && (saveRule || review.additions == [spelling])
        NavigationStack {
            Form {
                if let entry {
                    Section(pt ? "Ouvido pelo Sussurro" : "What Sussurro heard") {
                        Text(entry.rawText).textSelection(.enabled)
                        LabeledContent(pt ? "Idioma da gravação" : "Recording language", value: entry.language.shortBadge)
                        TextField(pt ? "Como foi ouvido" : "Heard spelling", text: $heard)
                        TextField(pt ? "Grafia proposta" : "Proposed spelling", text: $proposed)
                        if !source.isEmpty && !validSource {
                            Text(pt ? "Use um termo inteiro da transcrição, sem proteção ou regra existente."
                                    : "Use a whole term from the transcript without protection or an existing rule.")
                        }
                        if canOfferRule {
                            Toggle(pt ? "Sempre substituir “\(source)” por “\(spelling)”"
                                      : "Always replace “\(source)” with “\(spelling)”", isOn: $createRule)
                        }
                    }
                    .onChange(of: heard) { createRule = false }
                    .onChange(of: proposed) { createRule = false }
                } else {
                    Section(pt ? "Cole uma palavra por linha" : "Paste one word per line") {
                        TextField(pt ? "Termos" : "Terms", text: $proposed, axis: .vertical)
                            .lineLimit(4...10)
                    }
                }
                Section(pt ? "Revisão" : "Review") {
                    Text(pt ? "Vale para todos os idiomas neste dispositivo. As transcrições anteriores não mudam."
                            : "Applies to all languages on this device. Earlier transcripts stay unchanged.")
                    LabeledContent(pt ? "Novos termos" : "New terms", value: String(review.additions.count))
                    LabeledContent(pt ? "Duplicados" : "Duplicates", value: String(review.duplicates))
                    LabeledContent(pt ? "Ignorados" : "Skipped", value: String(review.skipped))
                    LabeledContent(pt ? "Conflitos ignorados" : "Skipped conflicts", value: String(review.conflicts.count))
                    ForEach(review.conflicts, id: \.self) { Text($0).foregroundStyle(.secondary) }
                    ForEach(review.additions, id: \.self) { Text($0) }
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(entry == nil
                ? (pt ? "Importar vocabulário" : "Import vocabulary")
                : (pt ? "Adicionar ao vocabulário" : "Add to vocabulary"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel(model.uiLanguage)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(pt ? "Salvar" : "Save") {
                        if saveRule {
                            model.addReplacementRule(find: source, replace: spelling)
                        }
                        model.addVocabularyWords(review.additions)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}

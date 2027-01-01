import SussurroCore
import SwiftUI

/// Hex-inspired Dictation Settings page (pt-BR & en-US).
struct DictationSettingsIOSView: View {
    @Bindable var model: AppModel
    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        Form {
            Section {
                SettingsSummary(
                    symbol: "waveform",
                    title: L10n.dictationSubtitle(l, style: model.formatting.style, lang: model.selectedLanguage),
                    detail: L10n.styleDescription(model.formatting.style, l)
                )
                Picker(l.resolvedIsPortuguese ? "Estilo" : "Style", selection: Binding(
                    get: { model.formatting.style },
                    set: {
                        model.formatting.style = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(DictationStyle.allCases) { style in
                        Text(L10n.styleName(style, l)).tag(style)
                    }
                }

                Picker(l.resolvedIsPortuguese ? "Idioma do Ditado" : "Dictation Language", selection: Binding(
                    get: { model.selectedLanguage },
                    set: {
                        model.selectedLanguage = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(SupportedLanguage.allCases) { lang in
                        Text("\(lang.shortBadge) · \(lang.displayName)").tag(lang)
                    }
                }

                Picker(l.resolvedIsPortuguese ? "Polimento" : "Model Cleanup", selection: Binding(
                    get: { model.selectedMode },
                    set: {
                        model.selectedMode = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(TranscriptMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Picker("Apple Intelligence", selection: Binding(
                    get: { model.polishMode },
                    set: {
                        model.polishMode = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(PolishMode.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "O reconhecimento de fala usa o modelo local no aparelho por padrão (ou o seu Mac pareado, se ativado) e o polimento opcional usa a Apple Intelligence no aparelho (FoundationModels), sem serviços de IA de terceiros."
                        : "Speech recognition uses the on-device model by default (or your paired Mac, if enabled) and optional cleanup uses on-device Apple Intelligence (FoundationModels), with no third-party AI services."
                )
            }

            Section(l.resolvedIsPortuguese ? "Formatação" : "Formatting") {
                Toggle(l.resolvedIsPortuguese ? "Tudo em minúsculas" : "Lowercase", isOn: Binding(
                    get: { model.formatting.lowercase },
                    set: {
                        model.formatting.lowercase = $0
                        model.persistSettings()
                    }
                ))
                if model.formatting.style != .verbatim {
                    Toggle(l.resolvedIsPortuguese ? "Formatar listas faladas" : "Format lists", isOn: Binding(
                        get: { model.formatting.formatLists },
                        set: {
                            model.formatting.formatLists = $0
                            model.persistSettings()
                        }
                    ))
                    Toggle(l.resolvedIsPortuguese ? "Pontuação falada" : "Spoken punctuation", isOn: Binding(
                        get: { model.formatting.spokenPunctuation },
                        set: {
                            model.formatting.spokenPunctuation = $0
                            model.persistSettings()
                        }
                    ))
                } else {
                    Text(l.resolvedIsPortuguese ? "O estilo Literal preserva o texto exatamente como reconhecido." : "Verbatim preserves exact recognized output.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Picker(l.resolvedIsPortuguese ? "Manter microfone ativo" : "Keep mic warm", selection: Binding(
                    get: { model.warmDuration },
                    set: { model.setWarmDuration($0) }
                )) {
                    ForEach(WarmSessionDuration.allCases, id: \.self) { dur in
                        Text(L10n.warmLabel(dur, l)).tag(dur)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text(l.resolvedIsPortuguese ? "Sessão Contínua no Teclado" : "Warm Keyboard Session")
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "Mantém o microfone pronto pelo tempo selecionado (pré-rolo em RAM de até 500 ms enquanto ocioso) para ditar pelo teclado usando o motor configurado sem trocar de app."
                        : "Keeps the microphone ready for the selected window (up to 500 ms idle in-memory pre-roll) so keyboard dictation uses your configured engine with zero app switches."
                )
            }

            Section(L10n.speechModelTitle(l)) {
                NavigationLink(value: AppModel.Destination.modelManager) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.bundledModelReady
                             ? L10n.bundledModelSubtitle(l, sizeMB: model.bundledModelSizeMB)
                             : L10n.appleSpeechFallbackSubtitle(l))
                            .font(.subheadline)
                        Text(l.resolvedIsPortuguese ? "Gerenciar modelo embarcado, Core ML (ANE) e Kill Guard" : "Manage bundled weights, Core ML (ANE), and Kill Guard")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            VocabularySections(model: model, showLearning: true)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(L10n.dictationTitle(l))
    }
}

struct VocabularySections: View {
    @Bindable var model: AppModel
    let showLearning: Bool
    private var l: AppUILanguage { model.uiLanguage }
    @State private var newFind = ""
    @State private var newReplace = ""
    @State private var newVocabularyWord = ""

    private var trimmedNewVocabularyWord: String {
        newVocabularyWord.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var existingSpelling: String? {
        let key = trimmedNewVocabularyWord.lowercased()
        guard !key.isEmpty else { return nil }
        return model.personalVocabulary.first { $0.lowercased() == key }
    }

    var body: some View {
        personalVocabularySection

        Section(L10n.textReplacementsTitle(l)) {
            VStack(alignment: .leading, spacing: 14) {
                TextField(l.resolvedIsPortuguese ? "Ouvido como" : "Heard as", text: $newFind)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(l.resolvedIsPortuguese ? "Substituir por" : "Replace with", text: $newReplace)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Text(l.resolvedIsPortuguese ? "Deixe a substituição em branco para remover o trecho do ditado."
                                            : "Leave the replacement blank to remove the phrase from dictation.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button(l.resolvedIsPortuguese ? "Adicionar" : "Add") {
                    let f = newFind.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !f.isEmpty else { return }
                    model.addReplacementRule(find: f, replace: newReplace)
                    newFind = ""
                    newReplace = ""
                }
                .disabled(newFind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ForEach(model.replacementRules) { rule in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(rule.find)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: "arrow.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            if rule.replace.isEmpty {
                                Text(l.resolvedIsPortuguese ? "Remover trecho" : "Remove phrase")
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(rule.replace)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button(role: .destructive) {
                        model.removeReplacementRule(id: rule.id)
                    } label: {
                        Label(l.resolvedIsPortuguese ? "Remover regra para \(rule.find)" : "Remove rule for \(rule.find)", systemImage: "trash")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private var personalVocabularySection: some View {
        let saved = existingSpelling
        return Section {
            HStack(spacing: 12) {
                TextField(L10n.personalVocabularyPlaceholder(l), text: $newVocabularyWord)
                    // Names, acronyms and jargon are exactly what autocorrect would "fix".
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit { addVocabularyWord() }
                Button(L10n.personalVocabularyAdd(l)) { addVocabularyWord() }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .disabled(trimmedNewVocabularyWord.isEmpty || saved != nil)
            }
            if let saved {
                Text(l.resolvedIsPortuguese ? "Já está no dicionário como “\(saved)”." : "Already saved as “\(saved)”.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            ForEach(model.personalVocabulary, id: \.self) { word in
                HStack {
                    Text(word)
                    Spacer()
                    Button(role: .destructive) {
                        model.removeVocabularyWord(word)
                    } label: {
                        Label(L10n.removeVocabularyWord(l, word: word), systemImage: "trash")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
            }
            .onDelete { offsets in
                let words = offsets.map { model.personalVocabulary[$0] }
                words.forEach { model.removeVocabularyWord($0) }
            }

            if showLearning { LearningLink(model: model) }
        } header: {
            Text(L10n.personalVocabularyTitle(l))
        } footer: {
            Text(L10n.personalVocabularyFooter(l))
        }
    }

    private func addVocabularyWord() {
        let word = trimmedNewVocabularyWord
        guard !word.isEmpty, existingSpelling == nil else { return }
        model.addVocabularyWord(word)
        newVocabularyWord = ""
    }
}

import SussurroCore
import SwiftUI

/// Hex-inspired Dictation Settings page (pt-BR & en-US).
struct DictationSettingsIOSView: View {
    @Bindable var model: AppModel
    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        VocabularyForm(model: model, showLearning: true) {
            Section {
                Picker(l.resolvedIsPortuguese ? "Idioma" : "Language", selection: Binding(
                    get: { model.selectedLanguage },
                    set: {
                        model.selectedLanguage = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(SupportedLanguage.allCases) { lang in
                        Text(L10n.languageName(lang, l)).tag(lang)
                    }
                }
                .pickerStyle(.navigationLink)

                Picker(l.resolvedIsPortuguese ? "Transcrição" : "Transcription", selection: Binding(
                    get: { model.selectedMode },
                    set: {
                        model.selectedMode = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(TranscriptMode.allCases) { mode in
                        Text(L10n.transcriptModeName(mode, l)).tag(mode)
                    }
                }
            } footer: {
                Text(l.resolvedIsPortuguese
                     ? "A transcrição limpa reduz as hesitações. A literal mantém as palavras como foram ditas."
                     : "Clean reduces hesitations. Verbatim keeps the words as spoken.")
            }

            Section {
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
                Toggle(l.resolvedIsPortuguese ? "Tudo em minúsculas" : "All lowercase", isOn: Binding(
                    get: { model.formatting.lowercase },
                    set: {
                        model.formatting.lowercase = $0
                        model.persistSettings()
                    }
                ))
                if model.formatting.style != .verbatim {
                    Toggle(l.resolvedIsPortuguese ? "Formatar listas faladas" : "Format spoken lists", isOn: Binding(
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
                }
            } header: {
                Text(l.resolvedIsPortuguese ? "Formatação" : "Formatting")
            } footer: {
                Text(L10n.styleDescription(model.formatting.style, l))
            }

            Section {
                Picker(l.resolvedIsPortuguese ? "Revisão" : "Editing", selection: Binding(
                    get: { model.polishMode },
                    set: {
                        model.polishMode = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(PolishMode.allCases) { mode in
                        Text(L10n.polishModeName(mode, l)).tag(mode)
                    }
                }
            } header: {
                Text("Apple Intelligence")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if model.polishMode != .off {
                        let status = FoundationModelsPolisher.availability()
                        if !status.isAvailable {
                            Label(L10n.intelligenceStatus(status, l), systemImage: "info.circle")
                                .fontWeight(.medium)
                        }
                    }
                    Text(l.resolvedIsPortuguese
                         ? "A revisão é opcional e acontece neste aparelho. Nenhum texto é enviado a serviços de IA de terceiros."
                         : "Editing is optional and runs on this device. No text is sent to third-party AI services.")
                }
            }

            Section {
                Picker(l.resolvedIsPortuguese ? "Microfone ativo" : "Keep mic active", selection: Binding(
                    get: { model.warmDuration },
                    set: { model.setWarmDuration($0) }
                )) {
                    ForEach(WarmSessionDuration.allCases, id: \.self) { dur in
                        Text(L10n.warmLabel(dur, l)).tag(dur)
                    }
                }
            } header: {
                Text(l.resolvedIsPortuguese ? "Ditado pelo teclado" : "Keyboard dictation")
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "Dite pelo teclado sem trocar de app. Enquanto o microfone estiver ativo entre ditados, só os últimos 500 ms de áudio ficam na memória."
                        : "Dictate from the keyboard without switching apps. While the mic stays active between dictations, only the last 500 ms of audio are kept in memory."
                )
            }

            Section(L10n.speechModelTitle(l)) {
                NavigationLink(value: AppModel.Destination.modelManager) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.bundledModelReady
                             ? L10n.bundledModelSubtitle(l, sizeMB: model.bundledModelSizeMB)
                             : model.coreMLInstalled ? L10n.coreMLSubtitle(l) : L10n.appleSpeechFallbackSubtitle(l))
                            .font(.subheadline)
                        Text(l.resolvedIsPortuguese ? "Gerenciar modelos e uso de memória" : "Manage models and memory use")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .modifier(SettingsPickerLayout())
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(L10n.dictationTitle(l))
    }
}

struct VocabularyForm<Header: View>: View {
    @Bindable var model: AppModel
    let showLearning: Bool
    @ViewBuilder var header: Header
    @Environment(\.dynamicTypeSize) private var textSize
    private var l: AppUILanguage { model.uiLanguage }
    @State private var newFind = ""
    @State private var newReplace = ""
    @State private var newVocabularyWord = ""

    private struct Removal: Identifiable {
        let id = UUID()
        let items: AppModel.DictionaryRemoval
    }

    @State private var removals: [Removal] = []
    @State private var undoFailed = false

    private func remove(_ items: AppModel.DictionaryRemoval) {
        if case .words(let words) = items, words.isEmpty { return }
        model.removeDictionaryItems(items)
        removals.append(Removal(items: items))
        undoFailed = false
        AccessibilityNotification.Announcement(removalMessage).post()
    }

    private var removalMessage: String {
        if undoFailed { return l.resolvedIsPortuguese ? "Não foi possível restaurar." : "Couldn’t restore." }
        if case .rule = removals.last?.items {
            return l.resolvedIsPortuguese ? "Regra removida" : "Rule removed"
        }
        return l.resolvedIsPortuguese ? "Vocabulário atualizado" : "Vocabulary updated"
    }

    private func undoBar(_ removal: Removal) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout())
        return layout {
            Text(removalMessage).font(.subheadline)
            HStack {
                Spacer(minLength: 0)
                Button {
                    guard removals.last?.id == removal.id else { return }
                    undoFailed = !model.restoreDictionaryItems(removal.items)
                    if !undoFailed { removals.removeLast() }
                    let restored = l.resolvedIsPortuguese ? "Restaurado" : "Restored"
                    AccessibilityNotification.Announcement(undoFailed ? removalMessage : restored).post()
                } label: {
                    Text(l.resolvedIsPortuguese ? "Desfazer" : "Undo")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                Button {
                    guard removals.last?.id == removal.id else { return }
                    removals.removeAll()
                    undoFailed = false
                } label: {
                    Label(L10n.close(l), systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal)
        .background(.bar)
    }

    private var trimmedNewVocabularyWord: String {
        newVocabularyWord.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var existingSpelling: String? {
        let key = trimmedNewVocabularyWord.lowercased()
        guard !key.isEmpty else { return nil }
        return model.personalVocabulary.first { $0.lowercased() == key }
    }

    var body: some View {
        Form {
            header
            personalVocabularySection
            replacementRulesSection
        }
        .safeAreaInset(edge: .bottom) {
            if let removal = removals.last { undoBar(removal).id(removal.id) }
        }
    }

    private var replacementRulesSection: some View {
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
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 8)
                    Button(role: .destructive) {
                        if let index = model.replacementRules.firstIndex(of: rule) {
                            remove(.rule(index, rule))
                        }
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
        let words = model.personalVocabulary
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return Section {
            layout {
                TextField(L10n.personalVocabularyPlaceholder(l), text: $newVocabularyWord)
                    // Names, acronyms and jargon are exactly what autocorrect would "fix".
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit { addVocabularyWord() }
                Button(L10n.personalVocabularyAdd(l)) { addVocabularyWord() }
                    .buttonStyle(.borderless)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minHeight: 44)
                    .disabled(trimmedNewVocabularyWord.isEmpty || saved != nil)
            }
            if let saved {
                Text(l.resolvedIsPortuguese ? "Já está no dicionário como “\(saved)”." : "Already saved as “\(saved)”.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            ForEach(words, id: \.self) { word in
                HStack {
                    Text(word)
                    Spacer()
                    Button(role: .destructive) {
                        if let index = model.personalVocabulary.firstIndex(of: word) {
                            remove(.words([(index, word)]))
                        }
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
                guard words == model.personalVocabulary else { return }
                remove(.words(offsets.map { ($0, words[$0]) }))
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

import SussurroCore
import SwiftUI

/// Hex-inspired Dictation Settings page (pt-BR & en-US).
struct DictationSettingsIOSView: View {
    @Bindable var model: AppModel
    @State private var newFind = ""
    @State private var newReplace = ""
    @State private var newVocabularyWord = ""
    @State private var showClearLearnedConfirm = false
    @State private var clearIncomplete = false

    private struct Removal: Identifiable {
        let id = UUID()
        let items: AppModel.DictionaryRemoval
    }

    @State private var removals: [Removal] = []
    @State private var undoFailed = false

    private func remove(_ items: AppModel.DictionaryRemoval) {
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
        HStack {
            Text(removalMessage).font(.subheadline)
            Spacer()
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
        .padding(.horizontal)
        .background(.bar)
    }

    private var trimmedNewVocabularyWord: String {
        newVocabularyWord.trimmingCharacters(in: .whitespacesAndNewlines)
    }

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

            personalVocabularySection

            Section(L10n.textReplacementsTitle(l)) {
                VStack(alignment: .leading, spacing: 14) {
                    TextField(l.resolvedIsPortuguese ? "Ouvido como" : "Heard as", text: $newFind)
                    TextField(l.resolvedIsPortuguese ? "Substituir por" : "Replace with", text: $newReplace)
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
                    HStack {
                        Text(rule.find)
                        Image(systemName: "arrow.right")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(rule.replace)
                        Spacer()
                        Button(role: .destructive) {
                            if let index = model.replacementRules.firstIndex(of: rule) {
                                remove(.rule(index, rule))
                            }
                        } label: {
                            Label(l.resolvedIsPortuguese ? "Remover regra" : "Remove rule", systemImage: "trash")
                                .labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let removal = removals.last { undoBar(removal).id(removal.id) }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(L10n.dictationTitle(l))
    }

    private var personalVocabularySection: some View {
        Section {
            HStack(spacing: 12) {
                TextField(L10n.personalVocabularyPlaceholder(l), text: $newVocabularyWord)
                    // Names, acronyms and jargon are exactly what autocorrect would "fix".
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { addVocabularyWord() }
                Button(L10n.personalVocabularyAdd(l)) { addVocabularyWord() }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .disabled(trimmedNewVocabularyWord.isEmpty)
            }

            ForEach(model.personalVocabulary, id: \.self) { word in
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
                remove(.words(offsets.map { ($0, model.personalVocabulary[$0]) }))
            }

            HStack(spacing: 12) {
                Image(systemName: "keyboard")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(L10n.learnedWordsTitle(l))
                Spacer()
                Text("\(model.learnedWordsCount)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.learnedWordsTitle(l))
            .accessibilityValue(L10n.learnedWordsCountA11y(l, count: model.learnedWordsCount, pending: model.pendingLearnedWordsCount))

            if clearIncomplete && model.hasStoredLearnedWords {
                Text(l.resolvedIsPortuguese
                     ? "Não foi possível concluir a exclusão. Tente novamente."
                     : "Couldn’t finish clearing learned words. Try again.")
                    .foregroundStyle(.secondary)
            }
            Button(L10n.clearLearnedWords(l), role: .destructive) {
                showClearLearnedConfirm = true
            }
            .frame(minHeight: 44)
            .disabled(!model.hasStoredLearnedWords)
            .confirmationDialog(
                L10n.clearLearnedWordsConfirmTitle(l),
                isPresented: $showClearLearnedConfirm,
                titleVisibility: .visible
            ) {
                Button(L10n.clearLearnedWords(l), role: .destructive) {
                    clearIncomplete = !model.clearLearnedWords()
                }
                Button(L10n.cancel(l), role: .cancel) {}
            } message: {
                Text(L10n.clearLearnedWordsConfirmMessage(l, count: model.learnedWordsCount, pending: model.pendingLearnedWordsCount))
            }
        } header: {
            Text(L10n.personalVocabularyTitle(l))
        } footer: {
            Text(L10n.personalVocabularyFooter(l))
        }
    }

    private func addVocabularyWord() {
        let word = trimmedNewVocabularyWord
        guard !word.isEmpty else { return }
        model.addVocabularyWord(word)
        newVocabularyWord = ""
    }
}

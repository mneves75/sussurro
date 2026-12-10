import SussurroCore
import SwiftUI

/// Hex-inspired Dictation Settings page (pt-BR & en-US).
struct DictationSettingsIOSView: View {
    @Bindable var model: AppModel
    @State private var newFind = ""
    @State private var newReplace = ""

    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        Form {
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
                Text(L10n.styleDescription(model.formatting.style, l))
                    .font(.caption)
                    .foregroundStyle(.secondary)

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
            } header: {
                Text(L10n.dictationTitle(l))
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
                .pickerStyle(.segmented)
            } header: {
                Text(l.resolvedIsPortuguese ? "Sessão Contínua no Teclado" : "Warm Keyboard Session")
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "Mantém o microfone pronto pelo tempo selecionado para ditar direto pelo teclado usando o modelo Cohere embarcado sem trocar de app."
                        : "Keeps capture ready for the selected window so tapping Dictate in the keyboard records via the bundled Cohere model with zero app switches."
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

            Section(l.resolvedIsPortuguese ? "Vocabulário e Substituições" : "Custom Vocabulary") {
                HStack {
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
                        Text(rule.replace)
                        Spacer()
                        Button(role: .destructive) {
                            model.removeReplacementRule(id: rule.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .navigationTitle(L10n.dictationTitle(l))
    }
}

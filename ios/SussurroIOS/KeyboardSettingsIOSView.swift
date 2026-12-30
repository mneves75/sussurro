import Combine
import SussurroCore
import SwiftUI
import UIKit

/// Hex-inspired Keyboard Settings page (layout mode, auto-start, typing toggles, haptics, themes, live try field).
struct KeyboardSettingsIOSView: View {
    @Bindable var model: AppModel
    @State private var practiceText = ""
    @FocusState private var practicing: Bool

    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        ScrollViewReader { reader in
            settingsForm
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in
                    // A third-party keyboard may replace the short system input bar after focus.
                    if practicing { reader.scrollTo("practice", anchor: .center) }
                }
#if SUSSURRO_DIAGNOSTICS
                .modifier(DiagnosticPracticeFlag(practicing: practicing))
#endif
        }
    }

    private var settingsForm: some View {
        Form {
            Section {
                SettingsSummary(
                    symbol: model.keyboardPrefs.presentationMode == .full ? "keyboard" : "waveform",
                    title: L10n.keyboardSubtitle(l, mode: model.keyboardPrefs.presentationMode, theme: model.keyboardPrefs.theme),
                    detail: keyboardDescription
                )
                Picker(l.resolvedIsPortuguese ? "Modo do Teclado" : "Keyboard Mode", selection: Binding(
                    get: { model.keyboardPrefs.presentationMode },
                    set: {
                        model.keyboardPrefs.presentationMode = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(KeyboardPresentationMode.allCases) { mode in
                        Text(L10n.presentationName(mode, l)).tag(mode)
                    }
                }
                .pickerStyle(.menu)

                if model.keyboardPrefs.presentationMode == .dictationBar {
                    Picker(l.resolvedIsPortuguese ? "Início automático" : "Auto-start", selection: Binding(
                        get: { model.keyboardPrefs.autoStart },
                        set: {
                            model.keyboardPrefs.autoStart = $0
                            model.persistSettings()
                        }
                    )) {
                        ForEach(KeyboardAutoStart.allCases) { opt in
                            Text(L10n.autoStartName(opt, l)).tag(opt)
                        }
                    }
                } else {
                    Toggle(l.resolvedIsPortuguese ? "Linha numérica (1–0)" : "Number row (1–0)", isOn: Binding(
                        get: { model.keyboardPrefs.showNumberRow },
                        set: {
                            model.keyboardPrefs.showNumberRow = $0
                            model.persistSettings()
                        }
                    ))
                    Toggle(l.resolvedIsPortuguese ? "Maiúscula automática" : "Auto-capitalization", isOn: Binding(
                        get: { model.keyboardPrefs.autoCapitalization },
                        set: {
                            model.keyboardPrefs.autoCapitalization = $0
                            model.persistSettings()
                        }
                    ))
                }
            }

            if model.keyboardPrefs.presentationMode == .full {
                typingSection
            }

            Section {
                LearningLink(model: model)
#if DEBUG || SUSSURRO_DIAGNOSTICS
                if model.keyboardPrefs.presentationMode == .full {
                    Toggle(l.resolvedIsPortuguese ? "Prévia do ditado local" : "Local dictation preview",
                           isOn: typingBinding(\.previewLocalDictation))
                    Toggle(l.resolvedIsPortuguese ? "Testar sugestões por contexto" : "Test contextual completions",
                           isOn: typingBinding(\.testContextualCompletions))
                    Toggle(l.resolvedIsPortuguese ? "Testar deslize bilíngue" : "Test bilingual swipe ranking",
                           isOn: typingBinding(\.testSwipeGeometry))
                }
#endif
            }

            Section(l.resolvedIsPortuguese ? "Resposta e Visual" : "Feedback & Appearance") {
                if model.keyboardPrefs.presentationMode == .full {
                    Toggle(l.resolvedIsPortuguese ? "Pop-up nas teclas" : "Key pop-ups", isOn: Binding(
                        get: { model.keyboardPrefs.keyPopups },
                        set: {
                            model.keyboardPrefs.keyPopups = $0
                            model.persistSettings()
                        }
                    ))
                    Toggle(l.resolvedIsPortuguese ? "Tecla de Emoji" : "Emoji key", isOn: Binding(
                        get: { model.keyboardPrefs.showEmojiKey },
                        set: {
                            model.keyboardPrefs.showEmojiKey = $0
                            model.persistSettings()
                        }
                    ))
                }

                Toggle(l.resolvedIsPortuguese ? "Som das teclas" : "Key sounds", isOn: Binding(
                    get: { model.keyboardPrefs.keySounds },
                    set: {
                        model.keyboardPrefs.keySounds = $0
                        model.persistSettings()
                    }
                ))
                Picker(l.resolvedIsPortuguese ? "Resposta tátil" : "Haptic feedback", selection: Binding(
                    get: { model.keyboardPrefs.hapticStrength },
                    set: { newVal in
                        model.keyboardPrefs.hapticStrength = newVal
                        model.persistSettings()
                        playPreviewHaptic(newVal)
                    }
                )) {
                    ForEach(KeyboardHapticStrength.allCases) { strength in
                        Text(L10n.hapticName(strength, l)).tag(strength)
                    }
                }

                Picker(l.resolvedIsPortuguese ? "Cor das Teclas" : "Key Color Theme", selection: Binding(
                    get: { model.keyboardPrefs.theme },
                    set: {
                        model.keyboardPrefs.theme = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(KeyboardColorTheme.allCases) { theme in
                        Text(L10n.themeName(theme, l)).tag(theme)
                    }
                }
            }

            Section {
                TextField(L10n.testKeyboardFieldPrompt(l), text: $practiceText, axis: .vertical)
                    .lineLimit(2...5)
                    .focused($practicing)
                    .practiceReceipt(focused: practicing && model.keyboardPrefs.typing.calibrateTouches) {}
                    .id("practice")
            } header: {
                Text(l.resolvedIsPortuguese ? "Testar Teclado" : "Try the Keyboard")
            } footer: {
                Text(l.resolvedIsPortuguese
                    ? "Segure 🌐 e escolha Sussurro. Deslize pelas letras de “café” e solte. Toque em outra sugestão para trocar a palavra."
                    : "Hold 🌐 and choose Sussurro. Swipe through “hello” and lift. Tap another suggestion to change the word.")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(L10n.keyboardTitle(l))
    }

    private var keyboardDescription: String {
        if model.keyboardPrefs.presentationMode == .full {
            return l.resolvedIsPortuguese
                ? "Digite, escolha sugestões ou dite sem trocar de teclado."
                : "Type, pick suggestions or dictate without switching keyboards."
        }
        return l.resolvedIsPortuguese
            ? "Use a barra compacta para ditar. Troque de teclado para digitar."
            : "Dictate with the compact bar. Switch keyboards to type."
    }

    private var typingSection: some View {
        let pt = l.resolvedIsPortuguese
        return Section {
            Picker(pt ? "Prioridade" : "Priority", selection: typingBinding(\.language)) {
                Text(pt ? "Ambos" : "Both").tag(KeyboardTypingPreferences.DictionaryLanguage.automatic)
                Text("Português (Brasil)").tag(KeyboardTypingPreferences.DictionaryLanguage.ptBR)
                Text("English (US)").tag(KeyboardTypingPreferences.DictionaryLanguage.enUS)
            }
            Toggle(pt ? "Deslizar para digitar" : "Swipe to type", isOn: typingBinding(\.swipeTyping))
            Toggle(pt ? "Correção automática" : "Autocorrect", isOn: typingBinding(\.autocorrection))
            Toggle(pt ? "Sugerir com Apple Intelligence" : "Suggest with Apple Intelligence",
                   isOn: typingBinding(\.predictWithAppleIntelligence))
        } header: {
            Text(pt ? "Digitação e sugestões" : "Typing and suggestions")
        } footer: {
            Text(pt
                ? "O teclado consulta português do Brasil e inglês dos EUA. Em “Ambos”, o idioma do ditado desempata. A correção usa listas locais mesmo com o deslize desativado. Para desfazer, toque em apagar logo depois. A Apple Intelligence pode usar até seis palavras no aparelho para sugerir a próxima. Nenhum texto digitado é enviado a serviços de IA de terceiros."
                : "The keyboard checks Brazilian Portuguese and US English. With Both, dictation language breaks ties. Autocorrect uses local word lists even with swipe typing off. Tap Backspace immediately to undo. Apple Intelligence can use up to six words on device to suggest the next one. No typed text is sent to third-party AI services.")
        }
    }

    private func typingBinding<T>(_ key: WritableKeyPath<KeyboardTypingPreferences, T>) -> Binding<T> {
        Binding(
            get: { model.keyboardPrefs.typing[keyPath: key] },
            set: {
                model.keyboardPrefs.typing[keyPath: key] = $0
                model.persistSettings()
            }
        )
    }

    private func playPreviewHaptic(_ strength: KeyboardHapticStrength) {
        guard let intensity = strength.intensity else { return }
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: intensity)
    }
}

#if SUSSURRO_DIAGNOSTICS
/// Plan 004 Phase 0. The diagnostic keyboard logs coordinates and typed words only while this
/// practice field has focus in the foreground. Release builds do not compile this type.
private struct DiagnosticPracticeFlag: ViewModifier {
    let practicing: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: practicing, initial: true) { update() }
            .onChange(of: scenePhase) { update() }
    }

    private func update() {
        let until = practicing && scenePhase == .active ? Date().timeIntervalSince1970 + 1800 : 0
        UserDefaults(suiteName: CohereCoreMLModelStore.appGroupIdentifier)?.set(until, forKey: "diag.practiceUntil")
    }
}
#endif

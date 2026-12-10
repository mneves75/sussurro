import SussurroCore
import SwiftUI
import UIKit

/// Hex-inspired Keyboard Settings page (layout mode, auto-start, typing toggles, haptics, themes, live try field).
struct KeyboardSettingsIOSView: View {
    @Bindable var model: AppModel
    @State private var practiceText = ""

    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        Form {
            Section(L10n.keyboardTitle(l)) {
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
                .pickerStyle(.segmented)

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

                Picker(l.resolvedIsPortuguese ? "Vibração (Haptics)" : "Haptics", selection: Binding(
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

            Section(l.resolvedIsPortuguese ? "Testar Teclado" : "Try the Keyboard") {
                TextField(L10n.testKeyboardFieldPrompt(l), text: $practiceText, axis: .vertical)
                    .lineLimit(2...5)
            }
        }
        .navigationTitle(L10n.keyboardTitle(l))
    }

    private func playPreviewHaptic(_ strength: KeyboardHapticStrength) {
        let style: UIImpactFeedbackGenerator.FeedbackStyle? = switch strength {
        case .off: nil
        case .light: .light
        case .medium: .medium
        case .strong: .heavy
        }
        if let style {
            UIImpactFeedbackGenerator(style: style).impactOccurred()
        }
    }
}

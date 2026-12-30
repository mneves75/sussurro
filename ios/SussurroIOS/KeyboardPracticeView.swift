import SussurroCore
import SwiftUI

struct KeyboardPracticeView: View {
    let model: AppModel
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var dictated = false

    private var pt: Bool { model.uiLanguage.resolvedIsPortuguese }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(pt
                ? "Digite “voce” e toque em Espaço. Se aparecer “você”, toque em Apagar uma vez para desfazer."
                : "Type “teh” and press Space. If it becomes “the”, press Backspace once to undo.")
            TextField(L10n.testKeyboardFieldPrompt(model.uiLanguage), text: $text, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
            checkpoint(!text.isEmpty, icon: "keyboard",
                       pending: pt ? "Você pode digitar sem usar o microfone." : "You can type without the microphone.",
                       confirmed: pt ? "O campo recebeu texto." : "The field received text.")
            checkpoint(model.fullAccessConfirmed, icon: model.fullAccessConfirmed ? "lock.open" : "lock",
                       pending: pt ? "Acesso Completo ainda não confirmado" : "Full Access not confirmed yet",
                       confirmed: pt ? "Acesso Completo confirmado" : "Full Access confirmed")
            checkpoint(dictated, icon: dictated ? "checkmark.circle.fill" : "mic",
                       pending: pt ? "Ditado ainda não confirmado" : "Dictation not confirmed yet",
                       confirmed: pt ? "Ditado inserido pelo Sussurro" : "Dictation inserted by Sussurro")
            Text(pt
                ? "Opcional • Com Acesso Completo e microfone, toque em Ditar no teclado Sussurro, diga “Bom dia” e toque em Parar. O ditado fica no Histórico."
                : "Optional • With Full Access and microphone access, tap Dictate on Sussurro Keyboard, say “Good morning”, then tap Stop. Dictation is saved in History.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .practiceReceipt(focused: focused) {
            if !text.isEmpty { dictated = true }
        }
    }

    private func checkpoint(_ done: Bool, icon: String, pending: String, confirmed: String) -> some View {
        Label {
            // Measure both strings at the current Dynamic Type size so later steps stay in place.
            ZStack(alignment: .topLeading) {
                Text(pending).opacity(done ? 0 : 1).accessibilityHidden(done)
                Text(confirmed).opacity(done ? 1 : 0).accessibilityHidden(!done)
            }
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon)
        }
    }
}

extension View {
    func practiceReceipt(focused: Bool, onDelivery: @escaping () -> Void) -> some View {
        modifier(PracticeFocus(focused: focused, onDelivery: onDelivery))
    }
}

private struct PracticeFocus: ViewModifier {
    let focused: Bool
    let onDelivery: () -> Void
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.task(id: focused && phase == .active) {
            guard focused, phase == .active else { return }
            let id = UUID()
            let defaults = KeyboardBridgeStore().sharedDefaults
            defer { PracticeDictationReceipt.end(id, in: defaults) }
            while !Task.isCancelled {
                if PracticeDictationReceipt.refresh(id, in: defaults) { onDelivery() }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }
}

struct PracticeReviewView: View {
    let portuguese: Bool
    @State private var text = ""
    @State private var review = PracticeDictationReview()
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                TextField(portuguese ? "Dite uma frase aqui" : "Dictate a sentence here", text: $text, axis: .vertical)
                    .lineLimit(2...6)
                    .focused($focused)
                    .practiceReceipt(focused: focused) { review.received() }
            } footer: {
                Text(portuguese
                     ? "Use o microfone do teclado Sussurro. Só contam ditados recebidos aqui. O Histórico guarda o ditado. Ao sair, as avaliações são apagadas."
                     : "Use the Sussurro keyboard microphone. Only dictations received here count. History saves the dictation. Leaving clears your ratings.")
            }
            if review.awaitingReview {
                Section(portuguese ? "Como ficou o último ditado?" : "How did you use the last dictation?") {
                    Button(portuguese ? "Mantive como estava" : "I kept it as is") { review.confirm(kept: true) }
                    Button(portuguese ? "Fiz alterações" : "I edited it") { review.confirm(kept: false) }
                }
            }
            if review.total > 0 {
                Section(portuguese ? "Suas avaliações neste teste" : "Your feedback in this practice") {
                    LabeledContent(portuguese ? "Mantido" : "Kept as is", value: fraction(review.kept))
                    LabeledContent(portuguese ? "Editado" : "Edited", value: fraction(review.edited))
                    LabeledContent(portuguese ? "Sem confirmação" : "Unconfirmed", value: fraction(review.unconfirmed))
                }
                Button(portuguese ? "Limpar teste" : "Clear practice", role: .destructive) {
                    review = PracticeDictationReview()
                    text = ""
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(portuguese ? "Ditado de teste" : "Practice dictation")
    }

    private func fraction(_ count: Int) -> String {
        portuguese ? "\(count) de \(review.total)" : "\(count) of \(review.total)"
    }
}

import SussurroCore
import SwiftUI

struct LearningLink: View {
    let model: AppModel

    var body: some View {
        NavigationLink {
            LearningIOSView(model: model)
        } label: {
            Label(L10n.learningTitle(model.uiLanguage), systemImage: "text.book.closed")
        }
    }
}

private struct LearningIOSView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var review: LearnedWordsStore.Review?
    @State private var hasCalibration = false
    @State private var calibration: KeyboardTouchCalibration.Summary?
    @State private var query = ""
    @State private var confirming = false
    @State private var failed = false
    @State private var adding: String?

    private var l: AppUILanguage { model.uiLanguage }
    private var pt: Bool { l.resolvedIsPortuguese }

    var body: some View {
        List {
            if let review {
                if query.isEmpty {
                    preferences
                    manualVocabulary
                    erasure(review)
                }
                rejectedCorrections(review)
                learnedWords(review)
            }
        }
        .navigationTitle(L10n.learningTitle(l))
        .searchable(text: $query, prompt: pt ? "Buscar palavras e correções" : "Search words and corrections")
        .autocorrectionDisabled()
        .onAppear { refresh() }
        .onChange(of: phase) { _, new in if new == .active { refresh() } }
        .onChange(of: model.keyboardPrefs.typing) { refresh() }
        .refreshable { refresh() }
        .alert(pt ? "Adicionar ao vocabulário?" : "Add to vocabulary?", isPresented: Binding(
            get: { adding != nil }, set: { if !$0 { adding = nil } }
        ), presenting: adding) { word in
            Button(L10n.personalVocabularyAdd(l)) { model.addVocabularyWord(word) }
            Button(L10n.cancel(l), role: .cancel) {}
        } message: { word in
            Text(pt
                 ? "O teclado e o ditado usarão a grafia “\(word)” mesmo com o aprendizado desativado."
                 : "Typing and dictation will use the spelling “\(word)” even with learning off.")
        }
        .alert(pt ? "Não foi possível apagar os dados. Tente novamente." : "Couldn’t erase the data. Try again.",
               isPresented: $failed) {}
    }

    @ViewBuilder
    private var preferences: some View {
        Section {
            Toggle(pt ? "Aprender enquanto digito" : "Learn as I type",
                   isOn: Binding(get: { model.keyboardPrefs.typing.learnsTyping }, set: { model.setLearning($0) }))
        } footer: {
            Text(pt
                 ? "O aprendizado fica neste dispositivo. O teclado guarda palavras e correções recusadas, sem as frases ao redor. Ao desativar, esses dados ficam disponíveis para revisão e exclusão, mas deixam de ser usados. A correção padrão continua disponível. Toque em Apagar para desfazer."
                 : "Learning stays on this device. The keyboard saves words and rejected corrections without surrounding sentences. Turning it off stops using this data and keeps it available for review and deletion. Standard corrections and Backspace to undo still work.")
        }
        Section {
            Toggle(pt ? "Calibrar toques no campo de teste" : "Calibrate taps in the practice field",
                   isOn: Binding(get: { model.keyboardPrefs.typing.calibrateTouches }, set: { model.setTouchCalibration($0) }))
                .disabled(!model.keyboardPrefs.typing.learnsTyping)
            if let calibration {
                let direction = switch calibration.direction {
                case .left: pt ? "à esquerda" : "left of center"
                case .right: pt ? "à direita" : "right of center"
                case .high: pt ? "acima do centro" : "above center"
                case .low: pt ? "abaixo do centro" : "below center"
                }
                Text(pt
                     ? "No último layout, a média de \(calibration.count) toques ficou \(direction)."
                     : "On the last layout, \(calibration.count) taps averaged \(direction).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if hasCalibration {
                Button(pt ? "Redefinir calibração" : "Reset calibration", role: .destructive) {
                    model.resetTouchCalibration()
                    refresh()
                }
            }
        } footer: {
            Text(pt
                 ? "Requer a correção automática e um campo de teste do Sussurro. Usa médias dos toques sem mover as teclas. Desativar a calibração ou o aprendizado apaga as médias."
                 : "Requires autocorrection and a Sussurro practice field. It uses tap averages without moving keys. Turning off calibration or learning clears the averages.")
        }
    }

    @ViewBuilder
    private var manualVocabulary: some View {
        Section {
            NavigationLink(pt ? "Avaliar um ditado de teste" : "Review practice dictation") {
                PracticeReviewView(portuguese: pt)
            }
        }

        Section {
            NavigationLink(pt ? "Vocabulário pessoal" : "Personal vocabulary") {
                VocabularyForm(model: model, showLearning: false) { EmptyView() }
                    .scrollDismissesKeyboard(.interactively)
                    .navigationTitle(L10n.personalVocabularyTitle(l))
            }
        } footer: {
            Text(pt
                 ? "Os termos e as substituições que você adiciona valem para a digitação e o ditado, mesmo com o aprendizado desativado."
                 : "Terms and replacements you add apply to typing and dictation even when learning is off.")
        }
    }

    private func erasure(_ review: LearnedWordsStore.Review) -> some View {
        Section {
            if !review.hasStoredData && !hasCalibration {
                Text(pt ? "Nenhum aprendizado salvo." : "No learning saved.").foregroundStyle(.secondary)
            } else {
                Button(L10n.clearLearnedWords(l), role: .destructive) {
                    refresh()
                    confirming = true
                }
                .alert(L10n.clearLearnedWordsConfirmTitle(l), isPresented: $confirming) {
                    Button(L10n.clearLearnedWords(l), role: .destructive) { remove(.all) }
                    Button(L10n.cancel(l), role: .cancel) {}
                } message: {
                    Text(L10n.clearLearnedWordsConfirmMessage(l, count: review.words.count,
                         pending: review.pendingCount, rejections: review.pairs.count, calibration: hasCalibration))
                }
            }
        }
    }

    private func rejectedCorrections(_ review: LearnedWordsStore.Review) -> some View {
        let pairs = review.pairs.filter { matches($0.typed) || matches($0.correction) }
        return Section {
            if pairs.isEmpty {
                Text(pt ? "Nenhuma correção recusada encontrada." : "No rejected corrections found.")
                    .foregroundStyle(.secondary)
            }
            ForEach(pairs, id: \.self) { pair in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "\(pair.typed) → \(pair.correction)")
                        .fixedSize(horizontal: false, vertical: true)
                    Button(pt ? "Voltar a sugerir" : "Suggest again") { remove(.rejection(pair)) }
                        .frame(minHeight: 44, alignment: .leading)
                        .accessibilityLabel(pt ? "Voltar a sugerir \(pair.correction) para \(pair.typed)"
                                                : "Suggest \(pair.correction) again for \(pair.typed)")
                }
            }
        } header: {
            Text(pt ? "Correções recusadas" : "Rejected corrections")
        } footer: {
            Text(pt
                 ? "Desfazer uma vez evita a troca nesta sessão. Recusas repetidas suspendem a correção automática por mais tempo, apenas no sentido da seta."
                 : "Undo once to skip a change for this session. Repeated rejections pause autocorrection for longer, only in the direction shown.")
        }
    }

    private func learnedWords(_ review: LearnedWordsStore.Review) -> some View {
        let words = review.words.filter { matches($0) }
        return Section {
            if query.isEmpty {
                LabeledContent(pt ? "Pendentes" : "Pending") {
                    Text(review.pendingCount, format: .number)
                        .monospacedDigit()
                }
                Text(pt
                     ? "Uma palavra fica pendente até aparecer em três sessões. Palavras de duas letras precisam ser mantidas duas vezes."
                     : "A word waits until it appears in three sessions. Choose Keep twice for two-letter words.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if words.isEmpty {
                Text(pt ? "Nenhuma palavra aprendida encontrada." : "No learned words found.")
                    .foregroundStyle(.secondary)
            }
            ForEach(words, id: \.self) { word in
                Menu {
                    Button(pt ? "Adicionar ao vocabulário" : "Add to vocabulary") { adding = word }
                        .disabled(model.personalVocabulary.contains { $0.lowercased() == word.lowercased() })
                    Button(pt ? "Esquecer" : "Forget", role: .destructive) { remove(.word(word)) }
                } label: {
                    HStack {
                        Text(verbatim: word).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        } header: {
            Text("\(L10n.learnedWordsTitle(l)) (\(words.count.formatted(.number)))")
                .monospacedDigit()
        }
    }

    private func matches(_ word: String) -> Bool {
        query.isEmpty || word.localizedStandardContains(query)
    }

    private func remove(_ item: AppModel.LearningRemoval) {
        failed = !model.removeLearning(item)
        refresh()
    }

    private func refresh() {
        review = model.reviewLearning()
        hasCalibration = model.hasCalibrationData
        calibration = model.calibrationSummary
    }
}

import SussurroCore
import SwiftUI

/// 4-step Hex-inspired onboarding in pt-BR and en-US.
/// Strictly complies with App Review 5.1.1(iv): pre-permission CTAs use "Continue" / "Continuar".
struct OnboardingIOSView: View {
    @Bindable var model: AppModel
    let onComplete: () -> Void

    enum Step: Int, CaseIterable {
        case welcome
        case permissions
        case practice
        case ready
    }

    @State private var step: Step = .welcome

    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count))
                        .accessibilityLabel(l.resolvedIsPortuguese ? "Configuração" : "Setup")
                    switch step {
                    case .welcome: welcomePage
                    case .permissions: permissionsPage
                    case .practice: practicePage
                    case .ready: readyPage
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .id(step)
            .background(Color(uiColor: .systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .safeAreaBar(edge: .bottom) {
                primaryButton
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if step != .welcome {
                        Button(L10n.back(l), systemImage: "chevron.backward") {
                            step = Step(rawValue: step.rawValue - 1) ?? .welcome
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu(L10n.interfaceLanguageLabel(l), systemImage: "globe") {
                        Picker(L10n.interfaceLanguageLabel(l), selection: Binding(
                            get: { model.uiLanguage }, set: { model.setUILanguage($0) }
                        )) {
                            ForEach(AppUILanguage.allCases) { opt in
                                Text(opt.displayName(in: l)).tag(opt)
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if step == .practice {
                        Button(L10n.skip(l)) { step = .ready }
                    }
                }
            }
            .onAppear { model.startSetupMonitoring() }
            .onDisappear { model.stopSetupMonitoring() }
        }
    }

    private var welcomePage: some View {
        VStack(alignment: .leading, spacing: 14) {
            VoiceSignal()
                .frame(height: 140)
                .padding(.vertical, 12)
            Text(L10n.welcomeTitle(l))
                .font(.largeTitle.bold())
            Text(L10n.welcomeBody(l))
                .font(.body)
                .foregroundStyle(.secondary)
            if model.offlineModelReady {
                Label(l.resolvedIsPortuguese ? "Modelo instalado para uso offline" : "Model installed for offline use", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            Label(L10n.onDeviceNoThirdPartyAISummary(l), systemImage: "lock.shield.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: L10n.privacyPolicyURL) {
                Text(L10n.privacyPolicyTitle(l))
                    .font(.footnote)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
        }
    }

    private var permissionsPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.stepPermissionsTitle(l))
                .font(.title.bold())

            VStack(alignment: .leading, spacing: 12) {
                MicrophoneSetupRow(model: model)
                Divider()
                KeyboardAccessRow(model: model)

                if !model.fullAccessConfirmed {
                    Text(L10n.fullAccessHint(l))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var practicePage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.yourTurnTitle(l))
                .font(.title.bold())
            KeyboardPracticeView(model: model)
        }
    }

    private var readyPage: some View {
        let remaining = model.missingSetupCount
        return VStack(alignment: .leading, spacing: 14) {
            Image(systemName: remaining == 0 ? "checkmark.circle.fill" : "checklist")
                .font(.system(size: 76))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            if remaining == 0 {
                Text(L10n.setupCompleteTitle(l)).font(.largeTitle.bold())
                Text(l.resolvedIsPortuguese
                     ? "Na tela inicial, toque em Ditar para gravar. Você também pode ditar pelo teclado Sussurro."
                     : "Tap Dictate on the Home screen to record. You can also dictate from the Sussurro keyboard.")
            } else {
                Text(l.resolvedIsPortuguese ? "Ajustes pendentes" : "Remaining setup")
                    .font(.largeTitle.bold())
                if !model.micGranted { Label(L10n.micAccessTitle(l), systemImage: "mic") }
                if !model.keyboardAdded { Label(L10n.keyboardSetupTitle(l), systemImage: "keyboard") }
                if !model.fullAccessConfirmed { Label(L10n.fullAccessTitle(l), systemImage: "keyboard.badge.ellipsis") }
                if !model.offlineModelReady { Label(L10n.modelReadyTitle(l), systemImage: "cpu") }

                let action = L10n.finishSetupPill(l, remaining: remaining)
                Text(l.resolvedIsPortuguese
                     ? "Você já pode importar áudio. Para retomar a configuração, toque em “\(action)” na tela inicial."
                     : "You can import audio now. To continue setup, tap “\(action)” on the Home screen.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var primaryTitle: String {
        switch step {
        case .ready: L10n.done(l)
        case .permissions: l.resolvedIsPortuguese ? "Avançar" : "Next"
        case .welcome, .practice: L10n.continueCTA(l)
        }
    }

    private var primaryButton: some View {
        Button {
            switch step {
            case .welcome:
                step = .permissions
            case .permissions:
                step = .practice
            case .practice:
                step = .ready
            case .ready:
                onComplete()
            }
        } label: {
            Text(primaryTitle)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
        }
        .buttonStyle(.glassProminent)
    }
}

import AVFoundation
import SussurroCore
import SwiftUI
import UIKit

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
    @State private var practiceText = ""

    private var l: AppUILanguage { model.uiLanguage }

    private var practiceCompleted: Bool {
        let wordCount = practiceText.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        return wordCount >= 3 || (model.fullAccessConfirmed && !practiceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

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
            if model.bundledModelReady {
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
                HStack {
                    Label(L10n.micAccessTitle(l), systemImage: model.micGranted ? "checkmark.circle.fill" : "mic.fill")
                        .foregroundStyle(model.micGranted ? .green : .primary)
                    Spacer()
                    if !model.micGranted {
                        Button(L10n.continueCTA(l)) {
                            Task {
                                _ = await AVAudioApplication.requestRecordPermission()
                                model.refreshSetupStatus()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                Divider()

                HStack {
                    Label(
                        L10n.fullAccessTitle(l),
                        systemImage: model.fullAccessConfirmed ? "checkmark.circle.fill" : "keyboard"
                    )
                    .foregroundStyle(model.fullAccessConfirmed ? .green : .primary)
                    Spacer()
                    if !model.fullAccessConfirmed {
                        Button(L10n.openSettings(l)) {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }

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
            Text(L10n.yourTurnSubtitle(l))
                .font(.subheadline)
                .foregroundStyle(.secondary)

            TextField(L10n.testKeyboardFieldPrompt(l), text: $practiceText, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 8) {
                Image(systemName: practiceCompleted ? "checkmark.circle.fill" : "keyboard")
                    .foregroundStyle(practiceCompleted ? .green : .secondary)
                    .accessibilityHidden(true)
                Text(
                    practiceCompleted
                        ? L10n.setupCompleteTitle(l)
                        : (model.fullAccessConfirmed ? L10n.readyPill(l) : L10n.fullAccessNotConfirmed(l))
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var readyPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: model.missingSetupCount == 0 ? "checkmark.circle.fill" : "waveform.circle.fill")
                .font(.system(size: 76))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text(model.missingSetupCount == 0 ? L10n.setupCompleteTitle(l) : L10n.appName())
                .font(.largeTitle.bold())
            Text(model.missingSetupCount == 0
                 ? L10n.readyPill(l)
                 : L10n.finishSetupPill(l, remaining: model.missingSetupCount))
                .font(.subheadline)
                .foregroundStyle(.secondary)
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

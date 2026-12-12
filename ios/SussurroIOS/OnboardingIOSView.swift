import AVFoundation
import SussurroCore
import SwiftUI
import UIKit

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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Step = .welcome
    @State private var practiceText = ""

    private var l: AppUILanguage { model.uiLanguage }

    private var practiceCompleted: Bool {
        let wordCount = practiceText.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        return wordCount >= 3 || (model.fullAccessConfirmed && !practiceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Picker(L10n.interfaceLanguageLabel(l), selection: Binding(
                        get: { model.uiLanguage },
                        set: { model.setUILanguage($0) }
                    )) {
                        ForEach(AppUILanguage.allCases) { opt in
                            Text(opt.displayName(in: l)).tag(opt)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    Spacer()
                    if step == .practice {
                        Button(L10n.skip(l)) {
                            step = .ready
                        }
                    }
                }

                ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count))
                    .accessibilityLabel(l.resolvedIsPortuguese ? "Configuração" : "Setup")
                    .animation(reduceMotion ? nil : .smooth, value: step)

                ScrollView {
                    page
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                        .id(step)
                        .transition(.opacity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: step)
                primaryButton
                    .controlSize(.large)
                    .buttonBorderShape(.roundedRectangle(radius: 16))
            }
            .padding(24)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
            .onAppear { model.startSetupMonitoring() }
            .onDisappear { model.stopSetupMonitoring() }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch step {
        case .welcome: welcomePage
        case .permissions: permissionsPage
        case .practice: practicePage
        case .ready: readyPage
        }
    }

    private var welcomePage: some View {
        VStack(alignment: .leading, spacing: 14) {
            VoiceSignal()
                .frame(height: 154)
                .padding(.vertical, 16)
            Text(L10n.welcomeTitle(l))
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text(L10n.welcomeBody(l))
                .font(.body)
                .foregroundStyle(.secondary)
            if model.bundledModelReady {
                Label(l.resolvedIsPortuguese ? "Modelo instalado para uso offline" : "Model installed for offline use", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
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
            Image(systemName: "checkmark.circle.fill")
                .font(.largeTitle)
                .imageScale(.large)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(L10n.setupCompleteTitle(l))
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text(model.bundledModelReady ? L10n.bundledModelSubtitle(l, sizeMB: model.bundledModelSizeMB) : L10n.appleSpeechFallbackSubtitle(l))
                .font(.subheadline)
                .foregroundStyle(.secondary)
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
            Text(step == .ready ? L10n.done(l) : L10n.continueCTA(l))
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
    }
}

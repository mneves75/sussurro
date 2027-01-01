import AVFoundation
import SussurroCore
import SwiftUI
import UIKit

/// Hex-inspired Setup Sheet with live permission monitors, "Continue" mic CTA (App Review 5.1.1(iv)),
/// and optional typing and dictation practice.
struct SetupSheetIOSView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let count = 4 - model.missingSetupCount
                    ProgressView(value: Double(count), total: 4) {
                        Label(l.resolvedIsPortuguese ? "\(count) de 4 itens prontos" : "\(count) of 4 items ready",
                              systemImage: "checklist")
                            .font(.headline)
                            .monospacedDigit()
                    }
                    .padding(.vertical, 8)
                }
                Section {
                    MicrophoneSetupRow(model: model)
                    SetupRequirementRow(
                        title: L10n.keyboardSetupTitle(l), symbol: "keyboard",
                        ready: model.keyboardAdded, language: l
                    ) {
                        OpenSettingsButton(language: l)
                    }
                    KeyboardAccessRow(model: model)
                    LabeledContent {
                        Text(model.offlineModelReady ? L10n.readyPill(l) : L10n.appleSpeechFallbackSubtitle(l))
                    } label: {
                        Label(L10n.modelReadyTitle(l), systemImage: model.offlineModelReady ? "checkmark.circle.fill" : "cpu")
                    }
                }

                Section {
                    KeyboardPracticeView(model: model)
                } footer: {
                    if !model.keyboardAdded || model.fullAccessKnownOff {
                        Text(L10n.fullAccessHint(l))
                    } else if !model.fullAccessConfirmed {
                        Text(L10n.fullAccessNotConfirmed(l))
                    }
                }
            }
            .navigationTitle(model.missingSetupCount == 0 ? L10n.setupCompleteTitle(l) : L10n.stepPermissionsTitle(l))
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.done(l), systemImage: "checkmark") { dismiss() }
                }
            }
            .onAppear { model.startSetupMonitoring() }
            .onDisappear { model.stopSetupMonitoring() }
        }
    }
}

/// Keep the action intact when the label and button no longer fit side by side.
private struct SetupRequirementRow<Action: View>: View {
    let title: String
    let symbol: String
    let ready: Bool
    let language: AppUILanguage
    @ViewBuilder var action: Action

    var body: some View {
        if ready {
            Label(title, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.primary, .green)
                .accessibilityValue(L10n.readyPill(language))
        } else {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Label(title, systemImage: symbol)
                    Spacer()
                    action
                }
                VStack(alignment: .leading, spacing: 10) {
                    Label(title, systemImage: symbol)
                    action
                }
            }
        }
    }
}

private struct OpenSettingsButton: View {
    let language: AppUILanguage

    var body: some View {
        Button(L10n.openSettings(language)) {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
        .buttonStyle(.bordered)
    }
}

struct MicrophoneSetupRow: View {
    let model: AppModel

    var body: some View {
        let l = model.uiLanguage
        SetupRequirementRow(title: L10n.micAccessTitle(l), symbol: "mic.fill", ready: model.micGranted, language: l) {
            MicrophonePermissionButton(model: model)
        }
    }
}

struct KeyboardAccessRow: View {
    let model: AppModel

    var body: some View {
        let l = model.uiLanguage
        SetupRequirementRow(title: L10n.fullAccessTitle(l), symbol: "keyboard", ready: model.fullAccessConfirmed, language: l) {
            OpenSettingsButton(language: l)
        }
    }
}

struct MicrophonePermissionButton: View {
    let model: AppModel
    @State private var requesting = false
    @State private var showProgress = false
    private var denied: Bool { model.microphonePermission == .denied }

    var body: some View {
        let l = model.uiLanguage
        Button {
            guard !requesting else { return }
            if AVAudioApplication.shared.recordPermission == .denied {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                return
            }
            requesting = true
            Task {
                let granted = await AVAudioApplication.requestRecordPermission()
                model.refreshSetupStatus()
                requesting = false
                if !granted {
                    let message = l.resolvedIsPortuguese
                        ? "Microfone sem acesso. Ative nos Ajustes."
                        : "Microphone access denied. Enable it in Settings."
                    AccessibilityNotification.Announcement(message).post()
                }
            }
        } label: {
            Text(denied ? L10n.openSettings(l) : L10n.continueCTA(l))
                .opacity(requesting && showProgress ? 0 : 1)
                .overlay {
                    if requesting && showProgress { ProgressView() }
                }
        }
        .buttonStyle(.borderedProminent)
        .disabled(requesting)
        .delayedProgress(while: requesting, visible: $showProgress)
    }
}

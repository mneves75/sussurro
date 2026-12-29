import AVFoundation
import SussurroCore
import SwiftUI
import UIKit

/// Hex-inspired Setup Sheet with live permission monitors, "Continue" mic CTA (App Review 5.1.1(iv)),
/// and embedded test field to confirm Keyboard Full Access in real time.
struct SetupSheetIOSView: View {
    @Bindable var model: AppModel
    @State private var confirmationText = ""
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
                    }
                    .padding(.vertical, 8)
                }
                Section {
                    HStack {
                        Label(
                            L10n.micAccessTitle(l),
                            systemImage: model.micGranted ? "checkmark.circle.fill" : "mic.fill"
                        )
                        .foregroundStyle(model.micGranted ? .green : .primary)
                        Spacer()
                        if !model.micGranted {
                            MicrophonePermissionButton(model: model)
                        }
                    }

                    HStack {
                        Label(
                            L10n.keyboardAddedTitle(l),
                            systemImage: model.keyboardAdded ? "checkmark.circle.fill" : "keyboard"
                        )
                        .foregroundStyle(model.keyboardAdded ? .green : .primary)
                        Spacer()
                        if !model.keyboardAdded {
                            Button(L10n.openSettings(l)) {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(
                                L10n.fullAccessTitle(l),
                                systemImage: model.fullAccessConfirmed ? "checkmark.circle.fill" : "lock.open"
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
                            Text(L10n.fullAccessNotConfirmed(l))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack {
                        Label(
                            L10n.modelReadyTitle(l),
                            systemImage: model.bundledModelReady ? "checkmark.circle.fill" : "cpu"
                        )
                        .foregroundStyle(model.bundledModelReady ? .green : .primary)
                        Spacer()
                        Text(model.bundledModelReady ? "OK" : "Fallback")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextField(
                        model.keyboardAdded && model.fullAccessConfirmed
                            ? L10n.testKeyboardReadyPrompt(l)
                            : L10n.testKeyboardFieldPrompt(l),
                        text: $confirmationText,
                        axis: .vertical
                    )
                    .lineLimit(2...4)
                } footer: {
                    if !model.keyboardAdded || !model.fullAccessConfirmed {
                        Text(L10n.fullAccessHint(l))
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

struct MicrophonePermissionButton: View {
    let model: AppModel
    @State private var requesting = false
    @State private var showProgress = false
    @State private var denied = AVAudioApplication.shared.recordPermission == .denied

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
                denied = !granted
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

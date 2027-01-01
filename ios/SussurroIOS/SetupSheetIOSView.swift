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
                    adaptiveRow(
                        label: Label(
                            L10n.micAccessTitle(l),
                            systemImage: model.micGranted ? "checkmark.circle.fill" : "mic.fill"
                        )
                        .foregroundStyle(model.micGranted ? .green : .primary)
                    ) {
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

                    adaptiveRow(
                        label: Label(
                            L10n.keyboardAddedTitle(l),
                            systemImage: model.keyboardAdded ? "checkmark.circle.fill" : "keyboard"
                        )
                        .foregroundStyle(model.keyboardAdded ? .green : .primary)
                    ) {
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
                        adaptiveRow(
                            label: Label(
                                L10n.fullAccessTitle(l),
                                systemImage: model.fullAccessConfirmed ? "checkmark.circle.fill" : "lock.open"
                            )
                            .foregroundStyle(model.fullAccessConfirmed ? .green : .primary)
                        ) {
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

                    adaptiveRow(
                        label: Label(
                            L10n.modelReadyTitle(l),
                            systemImage: model.bundledModelReady ? "checkmark.circle.fill" : "cpu"
                        )
                        .foregroundStyle(model.bundledModelReady ? .green : .primary)
                    ) {
                        Text(model.bundledModelReady ? "OK" : "Fallback")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    KeyboardPracticeView(model: model)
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

    @ViewBuilder
    private func adaptiveRow<LabelContent: View, Trailing: View>(
        label: LabelContent,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                label.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                trailing().fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 8) {
                label.fixedSize(horizontal: false, vertical: true)
                trailing()
            }
        }
        .frame(minHeight: 44)
    }
}

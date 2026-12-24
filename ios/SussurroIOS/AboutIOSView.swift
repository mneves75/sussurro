import SussurroCore
import SwiftUI

struct AboutIOSView: View {
    let uiLanguage: AppUILanguage
    @Environment(\.dismiss) private var dismiss

    private var pt: Bool { uiLanguage.resolvedIsPortuguese }

    private var release: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                VStack(spacing: 10) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 76))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    Text(L10n.appName())
                        .font(.largeTitle.bold())
                    Text(pt ? "Versão \(release)" : "Version \(release)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)

                Section {
                    Link(destination: L10n.privacyPolicyURL) {
                        Label(L10n.privacyPolicyTitle(uiLanguage), systemImage: "hand.raised.fill")
                    }
                    Link(destination: URL(string: "https://mneves75.github.io/sussurro/")!) {
                        Label(pt ? "Site do Sussurro" : "Sussurro website", systemImage: "globe")
                    }
                    Link(destination: URL(string: "https://github.com/mneves75/sussurro")!) {
                        Label(pt ? "Código no GitHub" : "Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                } footer: {
                    Text(L10n.onDeviceNoThirdPartyAISummary(uiLanguage))
                }

                Section {
                    LabeledContent("Sussurro", value: "MIT")
                    LabeledContent("BradleyFarquharson/cohere-metal", value: "MIT")
                    LabeledContent("Cohere Transcribe 2.0 Nano", value: "Apache 2.0")
                    Link(destination: URL(string: "https://github.com/WhisperNotesHQ/cohere-transcribe-2-nano-coreml")!) {
                        LabeledContent("WhisperNotes Core ML", value: "Apache 2.0")
                    }
                    Link(destination: URL(string: "https://huggingface.co/FeanorLabs/Kirinki-110M")!) {
                        LabeledContent("Feanor Labs · Kirinki-110M", value: "CC BY 4.0 / Apache 2.0")
                    }
                    LabeledContent("anomalyco/hex", value: "MIT")
                    Link(destination: URL(string: "https://github.com/mneves75/sussurro/blob/main/THIRD_PARTY_NOTICES.md#keyboard-word-lists")!) {
                        LabeledContent("Hermit Dave · FrequencyWords", value: "CC BY-SA 4.0")
                    }
                    LabeledContent("Robyn Speer · wordfreq", value: "CC BY-SA 4.0")
                    LabeledContent("Leipzig Corpora · ParlaIbero", value: "CC BY 4.0")
                } header: {
                    Text(L10n.acknowledgements(uiLanguage))
                } footer: {
                    Text(
                        pt
                            ? "Cohere Transcribe 2.0 Nano e WhisperNotes Core ML são modelos de pesos abertos executados localmente no aparelho, sem chamadas a APIs na nuvem."
                            : "Cohere Transcribe 2.0 Nano and WhisperNotes Core ML are open-weight models executed locally on-device with no cloud API calls."
                    )
                }
            }
            .navigationTitle(pt ? "Sobre" : "About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.done(uiLanguage), systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }
}

import AppKit
import SussurroCore
import SwiftUI

struct AboutView: View {
    let coordinator: DictationCoordinator

    private var version: String {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String,
              let build = info?["CFBundleVersion"] as? String else { return "Desenvolvimento" }
        return "Versão \(version) (\(build))"
    }

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 4) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 92, height: 92)
                    .accessibilityHidden(true)
                Text("Sussurro")
                    .font(.title.bold())
                Text(version)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            VStack(spacing: 10) {
                Label("Ditado e transcrição no Mac", systemImage: "waveform")
                    .font(.headline)
                    .foregroundStyle(.tint)
                LabeledContent("Motor", value: coordinator.engineStatus.label)
                LabeledContent("Modelo", value: coordinator.settings.modelVariant.displayName)
            }
            .padding(16)
            .background(.background.secondary, in: .rect(cornerRadius: 16))

            HStack(spacing: 18) {
                resource("Site", "safari", "https://mneves75.github.io/sussurro/")
                resource("GitHub", "chevron.left.forwardslash.chevron.right", "https://github.com/mneves75/sussurro")
                resource("Novidades", "sparkles", "https://github.com/mneves75/sussurro/blob/main/CHANGELOG.md")
            }

            Divider()

            VStack(spacing: 6) {
                resource("BradleyFarquharson/cohere-metal", "cpu", "https://github.com/BradleyFarquharson/cohere-metal")
                resource("Cohere Transcribe 2.0 Nano", "waveform", "https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano")
                resource("WhisperNotes Core ML (Apache 2.0)", "cpu", "https://github.com/WhisperNotesHQ/cohere-transcribe-2-nano-coreml")
                resource("Kirinki-110M (CC BY 4.0 / Apache 2.0)", "waveform.badge.magnifyingglass", "https://huggingface.co/FeanorLabs/Kirinki-110M")
                Text("© 2026 Marcus Neves · Licença MIT")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 26)
        .frame(width: 396)
    }

    @ViewBuilder
    private func resource(_ name: String, _ symbol: String, _ address: String) -> some View {
        if let url = URL(string: address) {
            Link(destination: url) {
                Label(name, systemImage: symbol)
            }
            .help(address)
        }
    }
}

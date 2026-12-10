import AppKit
import SussurroCore
import SwiftUI

struct AboutView: View {
    let coordinator: DictationCoordinator

    private var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.0"
    }

    private var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "2"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 84, height: 84)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text("Sussurro")
                    .font(.title2.weight(.semibold))
                Text("Versão \(shortVersion) (\(buildNumber))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text("Ditado e transcrição offline em Apple Silicon com Cohere Transcribe 2.0 Nano via Metal.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Label(coordinator.engineStatus.label, systemImage: "cpu")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.45), in: .capsule)

            Divider()
                .padding(.horizontal, 12)

            VStack(spacing: 4) {
                if let repoURL = URL(string: "https://github.com/mneves75/sussurro") {
                    Link("github.com/mneves75/sussurro", destination: repoURL)
                        .font(.caption)
                }
                if let cohereMetalURL = URL(string: "https://github.com/BradleyFarquharson/cohere-metal") {
                    Link("Motor Metal: BradleyFarquharson/cohere-metal", destination: cohereMetalURL)
                        .font(.caption)
                }
                if let modelURL = URL(string: "https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano") {
                    Link("Modelo: Cohere Transcribe 2.0 Nano", destination: modelURL)
                        .font(.caption)
                }
                Text("© 2026 Marcus Neves · Licença MIT")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(24)
        .frame(width: 350)
    }
}

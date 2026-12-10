import SussurroCore
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        importSharedAudioAndOpenHost()
    }

    private func importSharedAudioAndOpenHost() {
        guard let item = extensionContext?.inputItems.first as? NSExtensionItem,
              let providers = item.attachments, !providers.isEmpty else {
            extensionContext?.completeRequest(returningItems: nil)
            return
        }

        let supportedTypes = [UTType.audio.identifier, UTType.movie.identifier]
        for provider in providers {
            if let matchedType = supportedTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) {
                provider.loadFileRepresentation(forTypeIdentifier: matchedType) { @Sendable [weak self] url, _ in
                    if let url,
                       let container = FileManager.default.containerURL(
                           forSecurityApplicationGroupIdentifier: CohereCoreMLModelStore.appGroupIdentifier
                       ) {
                        let inbox = container.appendingPathComponent("Inbox", isDirectory: true)
                        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
                        let dest = inbox.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
                        try? FileManager.default.copyItem(at: url, to: dest)
                    }
                    Task { @MainActor [weak self] in
                        self?.openHostApp()
                    }
                }
                return
            }
        }
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func openHostApp() {
        let url = KeyboardLaunchRequest.home.url()
        extensionContext?.open(url) { [weak self] _ in
            Task { @MainActor in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        }
    }
}

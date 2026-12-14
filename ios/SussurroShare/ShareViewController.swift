import SussurroCore
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let language: AppUILanguage = {
        guard let defaults = UserDefaults(suiteName: CohereCoreMLModelStore.appGroupIdentifier) else {
            return .system
        }
        return AppUILanguage(rawValue: IOSKeyboardPreferences.load(from: defaults).uiLanguageCode) ?? .system
    }()
    private var started = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        var loading = UIContentUnavailableConfiguration.loading()
        loading.text = language.resolvedIsPortuguese ? "Importando para o Sussurro…" : "Importing into Sussurro…"
        contentUnavailableConfiguration = loading
        importSharedAudioAndOpenHost()
    }

    private func importSharedAudioAndOpenHost() {
        let item = extensionContext?.inputItems.first as? NSExtensionItem
        for provider in item?.attachments ?? [] {
            let types = [UTType.audio.identifier, UTType.movie.identifier]
            guard let type = types.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) else { continue }
            provider.loadFileRepresentation(forTypeIdentifier: type) { @Sendable [weak self] url, _ in
                // The provider owns the temporary URL only for the duration of this callback.
                let saved = url.map(Self.saveToInbox) ?? false
                Task { @MainActor [weak self] in
                    if saved {
                        self?.openHostApp()
                    } else {
                        self?.showResult(saved: false)
                    }
                }
            }
            return
        }
        showResult(saved: false)
    }

    private nonisolated static func saveToInbox(_ url: URL) -> Bool {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: CohereCoreMLModelStore.appGroupIdentifier
        ) else { return false }
        let inbox = container.appendingPathComponent("Inbox", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
            let dest = inbox.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            let staging = inbox.appendingPathComponent(".\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.copyItem(at: url, to: staging)
            try FileManager.default.moveItem(at: staging, to: dest)
            return true
        } catch {
            return false
        }
    }

    private func openHostApp() {
        extensionContext?.open(KeyboardLaunchRequest.home.url()) { @Sendable [weak self] opened in
            Task { @MainActor [weak self] in
                if opened {
                    self?.extensionContext?.completeRequest(returningItems: nil)
                } else {
                    self?.showResult(saved: true)
                }
            }
        }
    }

    private func showResult(saved: Bool) {
        let pt = language.resolvedIsPortuguese
        var result = UIContentUnavailableConfiguration.empty()
        result.image = UIImage(systemName: saved ? "checkmark.circle" : "exclamationmark.triangle")
        if saved {
            result.text = pt ? "Arquivo salvo" : "File saved"
            result.secondaryText = pt ? "Abra o Sussurro para transcrever." : "Open Sussurro to transcribe."
        } else {
            result.text = pt ? "Falha na importação" : "Import failed"
            result.secondaryText = pt ? "Tente compartilhar um arquivo de áudio ou vídeo." : "Try sharing an audio or video file."
        }
        var button = UIButton.Configuration.borderedProminent()
        button.title = L10n.close(language)
        result.button = button
        result.buttonProperties.primaryAction = UIAction { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        contentUnavailableConfiguration = result
    }
}

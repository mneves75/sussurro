import AppIntents
import Foundation
import SussurroCore
import UniformTypeIdentifiers

struct ToggleDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Dictation"
    static let description = IntentDescription("Start or stop voice dictation with Sussurro.")
    static let supportedModes: IntentModes = [.background]
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = AppRuntime.shared.coordinator
        if coordinator.phase.isRecording {
            coordinator.stopRecording()
            return .result(dialog: "Stopping dictation…")
        }
        guard !coordinator.isDictationActive, !coordinator.isRemovingCoreML, !coordinator.isRemovingKirinki else {
            return .result(dialog: "Sussurro is busy. Try again in a moment.")
        }
        coordinator.startRecording(handsFree: true)
        if coordinator.isAwaitingMicrophonePermission {
            return .result(dialog: "Allow microphone access on this Mac to start dictation.")
        }
        if coordinator.isPreparingCapture {
            return .result(dialog: "Starting dictation…")
        }
        if coordinator.phase.isRecording {
            return .result(dialog: "Dictation started.")
        }
        if case let .error(message) = coordinator.phase {
            return .result(dialog: "\(message)")
        }
        return .result(dialog: "Couldn’t start dictation. Check Sussurro on this Mac.")
    }
}

struct PasteLastTranscriptIntent: AppIntent {
    static let title: LocalizedStringResource = "Paste Last Transcript"
    static let description = IntentDescription("Paste the most recent Sussurro transcript into the active app.")
    static let supportedModes: IntentModes = [.background]
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = AppRuntime.shared.coordinator
        guard !coordinator.phase.isBusy else {
            return .result(dialog: "Sussurro is busy. Try again in a moment.")
        }
        _ = await coordinator.pasteLastAsync()
        if case let .result(_, outcome) = coordinator.phase {
            return .result(dialog: "\(outcome.studioLabel)")
        }
        return .result(dialog: "No transcript available.")
    }
}

struct TranscribeAudioFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Transcribe Audio File"
    static let description = IntentDescription("Transcribe an audio or video file on this Mac.")
    static let supportedModes: IntentModes = [.background]
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Audio File")
    var file: IntentFile

    @Parameter(title: "Language", default: "pt")
    var languageCode: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let lang = SupportedLanguage(rawValue: languageCode.lowercased()) ?? .pt
        let coordinator = AppRuntime.shared.coordinator

        let fileURL: URL
        var tempURL: URL?
        if let existing = file.fileURL {
            fileURL = existing
        } else {
            let payload = file.data
            guard Int64(payload.count) <= AudioFileDecoder.defaultMaxInputFileBytes else {
                throw AudioDecodeError.fileTooLarge(file.filename, AudioFileDecoder.defaultMaxInputFileBytes)
            }
            let rawExt = URL(fileURLWithPath: file.filename).pathExtension.filter(\.isLetter)
            let ext = rawExt.isEmpty ? "wav" : rawExt
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("sussurro-intent-\(UUID().uuidString).\(ext)")
            try await Self.writeTempFile(data: payload, to: tmp)
            fileURL = tmp
            tempURL = tmp
        }
        defer {
            if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
        }

        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }

        let text = try await coordinator.transcribeFileDirect(url: fileURL, language: lang)
        return .result(value: text)
    }

    @concurrent
    private static func writeTempFile(data: Data, to url: URL) async throws {
        try data.write(to: url, options: .atomic)
        _ = chmod(url.path, 0o600)
    }
}

struct SussurroShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleDictationIntent(),
            phrases: [
                "Toggle dictation in \(.applicationName)",
                "Start dictation with \(.applicationName)",
            ],
            shortTitle: "Toggle Dictation",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: PasteLastTranscriptIntent(),
            phrases: [
                "Paste last transcript in \(.applicationName)",
            ],
            shortTitle: "Paste Last Transcript",
            systemImageName: "doc.on.clipboard"
        )
    }
}

import AppIntents
import Foundation
import SussurroCore
import UniformTypeIdentifiers

struct ToggleDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Dictation"
    static let description = IntentDescription("Start or stop voice dictation with Sussurro.")
    static let supportedModes: IntentModes = [.background]

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = AppRuntime.shared.coordinator
        let wasRecording = coordinator.phase.isRecording
        coordinator.toggleRecording()
        return .result(dialog: IntentDialog(wasRecording ? "Stopped Sussurro dictation." : "Started Sussurro dictation."))
    }
}

struct PasteLastTranscriptIntent: AppIntent {
    static let title: LocalizedStringResource = "Paste Last Transcript"
    static let description = IntentDescription("Paste the most recent Sussurro transcript into the active app.")
    static let supportedModes: IntentModes = [.background]

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let coordinator = AppRuntime.shared.coordinator
        coordinator.pasteLast()
        return .result(value: coordinator.history.first?.finalText ?? "")
    }
}

struct TranscribeAudioFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Transcribe Audio File"
    static let description = IntentDescription("Transcribe an audio or video file locally using Cohere Transcribe 2.0 Nano.")
    static let supportedModes: IntentModes = [.background]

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
            let rawExt = URL(fileURLWithPath: file.filename).pathExtension.filter(\.isLetter)
            let ext = rawExt.isEmpty ? "wav" : rawExt
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("sussurro-intent-\(UUID().uuidString).\(ext)")
            try file.data.write(to: tmp)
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

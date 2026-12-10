import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
enum AudioFilePicker {
    static let allowedTypes: [UTType] = [.audio, .mpeg4Movie, .quickTimeMovie]

    static func pickMediaFile() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = allowedTypes
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func isSupportedMediaFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension
        guard !ext.isEmpty, let utType = UTType(filenameExtension: ext) else {
            return false
        }
        return allowedTypes.contains { utType.conforms(to: $0) }
    }
}

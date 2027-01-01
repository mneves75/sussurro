#if os(macOS)
import Foundation
@testable import SussurroCore
import Testing

struct MacLocalizationTests {
    private var resources: URL {
        URL(filePath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Resources")
    }

    private func strings(_ name: String, _ language: String) throws -> [String: String] {
        let url = resources.appending(path: "\(language).lproj/\(name).strings")
        let data = try Data(contentsOf: url)
        let table = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(table as? [String: String])
    }

    @Test func macTablesKeepTheSameKeysAndPlaceholders() throws {
        let placeholders = /%[.\d]*[a-zA-Z]*[@dfiu]|\$\{applicationName\}/
        for table in ["Localizable", "InfoPlist", "AppShortcuts"] {
            let en = try strings(table, "en")
            let pt = try strings(table, "pt-BR")
            #expect(!en.isEmpty)
            #expect(Set(en.keys) == Set(pt.keys))
            for (key, english) in en {
                let portuguese = try #require(pt[key])
                #expect(!english.isEmpty)
                #expect(!portuguese.isEmpty)
                #expect(english.matches(of: placeholders).map(\.output) == portuguese.matches(of: placeholders).map(\.output),
                        "Check placeholders in \(table) for \(key)")
            }
        }
    }

    @Test func macLiteralLabelsHaveTranslations() throws {
        let sources = resources.deletingLastPathComponent().appending(path: "Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        // Match simple interpolations without guessing their Swift type. The parity test checks the format.
        let interpolation = #/\\\([\w.]+\)/#
        let label = #/(?:String\(localized:|(?:Text|Button|Label|Toggle|Picker|Section|GroupBox|LabeledContent|Menu|TextField|ContentUnavailableView|Window|IntentDescription|accessibilityLabel|accessibilityValue|help|alert|navigationTitle)\()\s*"([^"\\\n]+)"/#
        var used = Set<String>()
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
                .replacing(interpolation, with: "%@")
            for match in source.matches(of: label) where match.1.contains(where: \.isLetter) {
                used.insert(String(match.1))
            }
        }
        #expect(used.contains("Live Studio"))
        #expect(used.contains("Words · %@"))
        let translations = try strings("Localizable", "pt-BR")
        let keys = translations.keys.map { $0.replacingOccurrences(of: "%lld", with: "%@") }
        #expect(used.subtracting(keys).isEmpty)
    }

    @Test func macDictationChoicesAndShortcutsFollowTheInterfaceLanguage() throws {
        let pt = try #require(Bundle(url: resources.appending(path: "pt-BR.lproj")))
        #expect(String(localized: "Portuguese (Brazil)", bundle: pt) == "Português (Brasil)")
        #expect(String(localized: "Clean", bundle: pt) == "Limpa")
        #expect(String(localized: "Punctuation and terms", bundle: pt) == "Pontuação e termos")
        #expect(String(localized: "Live Studio", bundle: pt) == "Estúdio ao vivo")
        #expect(String(localized: "Toggle Dictation", bundle: pt) == "Iniciar ou parar o ditado")
        let file = "Sample – Microphone.m4a"
        let error = AudioDecodeError.fileTooLarge(file, 512 * 1024 * 1024)
        let message = String(localized: error.message, bundle: pt)
        #expect(message == "O arquivo \(file) excede o limite de 512 MB.")
        #expect(CompanionServer.apiErrorMessage(error) == "File \(file) exceeds the 512 MB safety limit.")
        #expect(try strings("InfoPlist", "pt-BR")["NSMicrophoneUsageDescription"]?.contains("microfone") == true)
        let phrases = try strings("AppShortcuts", "pt-BR")
        #expect(phrases.count == 3)
        #expect(phrases.values.allSatisfy { $0.contains("${applicationName}") })
    }
}
#endif

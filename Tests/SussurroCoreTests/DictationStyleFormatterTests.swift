import Foundation
@testable import SussurroCore
import Testing

struct DictationStyleFormatterTests {
    @Test func polishedPtBRAndEnUSCleansFillersSpokenPunctuationAndCapitals() {
        let ptOpts = DictationFormattingOptions(style: .polished, lowercase: false, formatLists: true, spokenPunctuation: true)
        let ptResult = DictationStyleFormatter.format("tipo assim olá marcus vírgula tudo bem ponto de interrogação", options: ptOpts, language: .pt)
        #expect(ptResult == "Olá marcus, tudo bem?")

        let enOpts = DictationFormattingOptions(style: .polished, lowercase: false, formatLists: true, spokenPunctuation: true)
        let enResult = DictationStyleFormatter.format("um i think this works period", options: enOpts, language: .en)
        #expect(enResult == "I think this works.")
    }

    @Test func casualNotesVerbatimLowercaseAndSignature() {
        let casual = DictationStyleFormatter.format(
            "Yeah, i am on my way.",
            options: DictationFormattingOptions(style: .casual),
            language: .en
        )
        #expect(casual == "yeah i am on my way")

        let notes = DictationStyleFormatter.format(
            "primeiro revisar código segundo testar no iphone terceiro enviar build",
            options: DictationFormattingOptions(style: .notes),
            language: .pt
        )
        #expect(notes == "1. Revisar código\n2. Testar no iphone\n3. Enviar build")

        let verbatim = DictationStyleFormatter.format(
            "um primeiro item ponto final",
            options: DictationFormattingOptions(style: .verbatim, signature: "— Sent via Sussurro"),
            language: .pt
        )
        #expect(verbatim == "um primeiro item ponto final\n— Sent via Sussurro")

        let lower = DictationStyleFormatter.format(
            "Olá Mundo",
            options: DictationFormattingOptions(style: .polished, lowercase: true, signature: "-- Sussurro"),
            language: .pt
        )
        #expect(lower == "olá mundo.\n-- Sussurro")
    }

    @Test func listFormatterProtectsProseIdioms() {
        let opts = DictationFormattingOptions(style: .polished, formatLists: true, spokenPunctuation: false)
        let enProse = DictationStyleFormatter.format("That was the first time I tried the second option.", options: opts, language: .en)
        #expect(!enProse.contains("1."))
        let ptProse = DictationStyleFormatter.format("Foi a primeira vez que vi segundo plano.", options: opts, language: .pt)
        #expect(!ptProse.contains("1."))
    }

    @Test func iosKeyboardPreferencesRoundTripAndBundledModelCheck() {
        let suite = "dev.mneves.Sussurro.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var prefs = IOSKeyboardPreferences()
        prefs.presentationMode = .dictationBar
        prefs.theme = .navy
        prefs.uiLanguageCode = "pt-BR"
        prefs.formatting = DictationFormattingOptions(style: .notes, lowercase: false, formatLists: true, spokenPunctuation: true, signature: "Marcus")
        prefs.onboardingCompleted = true
        prefs.save(to: defaults)

        let loaded = IOSKeyboardPreferences.load(from: defaults)
        #expect(loaded == prefs)
        #expect(CohereMetalActor.bundledModelFolder(in: Bundle(for: SussurroTestDummyClass.self)) == nil)
    }
}

private final class SussurroTestDummyClass {}

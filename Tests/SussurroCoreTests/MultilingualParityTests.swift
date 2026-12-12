import Foundation
import SussurroCore
import Testing

struct MultilingualParityTests {
    @Test func all14LanguagesAndAutoMapPromptTokensAndLocales() {
        #expect(SupportedLanguage.allCases.count == 15) // 14 languages + auto
        var seenLanguageTokens = Set<Int32>()

        for language in SupportedLanguage.allCases {
            let cleanPrompt = CohereCoreMLActor.promptTokens(for: language, mode: .clean)
            let verbatimPrompt = CohereCoreMLActor.promptTokens(for: language, mode: .verbatim)
            #expect(cleanPrompt.count == 6)
            #expect(verbatimPrompt.count == 6)
            #expect(cleanPrompt[4] == 222)
            #expect(verbatimPrompt[4] == 221)
            #expect(cleanPrompt[5] == verbatimPrompt[5])
            seenLanguageTokens.insert(cleanPrompt[5])

            let localeID = AppleSpeechActor.localeIdentifier(for: language)
            #expect(!localeID.isEmpty)

            if language == .zh || language == .ja {
                #expect(!language.supportsWordTimestamps)
            } else {
                #expect(language.supportsWordTimestamps)
            }
        }
        #expect(seenLanguageTokens.count == 15)
    }
}

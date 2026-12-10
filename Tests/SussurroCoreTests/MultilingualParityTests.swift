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

    @Test func cohereMetalTranscribesPtBREnUSAndCodeSwitchFixturesAccurately() async throws {
        let status = CohereMetalActor.inspectModelFolder()
        try #require(status.hasRequiredWeights, "Exported Cohere Nano model required at \(status.folderURL.path)")

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixturesDir = repoRoot.appendingPathComponent("ios/SussurroIOSTests/Fixtures", isDirectory: true)

        let actor = CohereMetalActor(folderURL: status.folderURL)

        let ptSamples = try await AudioFileDecoder.decode16kMonoFloat(url: fixturesDir.appendingPathComponent("pt_br_sample.wav"))
        let ptResult = try await actor.transcribe(samples: ptSamples, language: .pt, mode: .clean, timestamps: true, quantization: .int4, encoder: .gpu)
        let ptLower = ptResult.text.lowercased()
        #expect(ptLower.contains("marcus") || ptLower.contains("marcos"))
        #expect(ptLower.contains("sussurro"))
        #expect(ptLower.contains("ditado"))
        #expect(ptLower.contains("iphone"))
        #expect(ptResult.words.count >= 5)

        let enSamples = try await AudioFileDecoder.decode16kMonoFloat(url: fixturesDir.appendingPathComponent("en_us_sample.wav"))
        let enResult = try await actor.transcribe(samples: enSamples, language: .en, mode: .clean, timestamps: true, quantization: .int4, encoder: .gpu)
        let enLower = enResult.text.lowercased()
        #expect(enLower.contains("marcus"))
        #expect(enLower.contains("benchmark"))
        #expect(enResult.words.count >= 5)

        let csSamples = try await AudioFileDecoder.decode16kMonoFloat(url: fixturesDir.appendingPathComponent("code_switch_sample.wav"))
        let csResult = try await actor.transcribe(samples: csSamples, language: .pt, mode: .clean, timestamps: true, quantization: .int4, encoder: .gpu)
        let csLower = csResult.text.lowercased()
        #expect(csLower.contains("benchmark"))
        #expect(csLower.contains("metal"))
        #expect(csLower.contains("swift"))
    }
}

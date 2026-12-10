import Foundation
import SussurroCore
import Testing

struct CohereMetalIntegrationTests {
    @Test func transcribesRealPtBRAudioWithTimestampsIn8BitMode() async throws {
        let status = CohereMetalActor.inspectModelFolder()
        try #require(status.hasRequiredWeights, "Exported Cohere Nano model required at \(status.folderURL.path)")

        let tmpAudio = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-test-ptbr-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: tmpAudio) }

        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = [
            "-v", "Luciana",
            "-o", tmpAudio.path,
            "Olá, testando a transcrição em português com acentuação e pontuação."
        ]
        try say.run()
        say.waitUntilExit()
        #expect(say.terminationStatus == 0)

        let actor = CohereMetalActor()
        // Cold warmUp first so subsequent transcribe measures warm Metal inference
        try await actor.warmUp(quantization: .int8, encoder: .gpu)
        await actor.keepWarm()

        let result = try await actor.transcribeFile(
            url: tmpAudio,
            language: .pt,
            mode: .clean,
            timestamps: true,
            quantization: .int8,
            encoder: .gpu
        )

        let lower = result.text.lowercased()
        #expect(lower.contains("olá"))
        #expect(lower.contains("português"))
        #expect(lower.contains("acentuação"))
        #expect(result.words.count >= 6)
        #expect(result.timing.totalMs < 250.0)
        #expect(result.words.allSatisfy { $0.end >= $0.start })
    }

    @Test func zhAndJaDoNotCrashWhenTimestampsRequested() async throws {
        let status = CohereMetalActor.inspectModelFolder()
        try #require(status.hasRequiredWeights, "Exported Cohere Nano model required at \(status.folderURL.path)")

        let actor = CohereMetalActor()
        let silence = [Float](repeating: 0.001, count: 16_000)

        for lang in [SupportedLanguage.zh, .ja] {
            let res = try await actor.transcribe(
                samples: silence,
                language: lang,
                mode: .clean,
                timestamps: true,
                quantization: .int8,
                encoder: .gpu
            )
            #expect(res.words.isEmpty)
        }
    }
}

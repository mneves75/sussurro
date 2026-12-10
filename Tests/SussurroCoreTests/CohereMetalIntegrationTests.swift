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

    @Test func transcribesStreamingMultiChunkPtBRInInt4WithProgress() async throws {
        let status = CohereMetalActor.inspectModelFolder()
        try #require(status.hasRequiredWeights, "Exported Cohere Nano model required at \(status.folderURL.path)")

        let tmpAudio = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-stream-ptbr-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: tmpAudio) }

        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = [
            "-v", "Luciana",
            "-o", tmpAudio.path,
            "Olá, testando streaming com áudio longo em português."
        ]
        try say.run()
        say.waitUntilExit()
        #expect(say.terminationStatus == 0)

        let shortSamples = try await AudioFileDecoder.decode16kMonoFloat(url: tmpAudio)
        // Build ~35s sample (repeated phrase + 27s pause + repeated phrase) so AudioChunker splits into 2 chunks
        var combined: [Float] = shortSamples
        combined.append(contentsOf: [Float](repeating: 0, count: 16_000 * 28))
        combined.append(contentsOf: shortSamples)

        let actor = CohereMetalActor()
        try await actor.warmUp(quantization: .int4, encoder: .gpu)

        actor Recorder {
            var updates: [TranscriptionProgress] = []
            func append(_ p: TranscriptionProgress) { updates.append(p) }
        }
        let recorder = Recorder()

        let result = try await actor.transcribeStreaming(
            samples: combined,
            sourceName: "long-ptbr.wav",
            language: .pt,
            mode: .clean,
            timestamps: true,
            quantization: .int4,
            encoder: .gpu
        ) { progress in
            Task { await recorder.append(progress) }
        }

        try? await Task.sleep(for: .milliseconds(25))
        let updates = await recorder.updates
        #expect(updates.count >= 2)
        #expect(updates.contains(where: { $0.completedChunks == 2 && $0.totalChunks == 2 }))

        let lower = result.text.lowercased()
        #expect(lower.contains("olá"))
        #expect(lower.contains("português"))
        #expect(result.words.count >= 8)
        // Second spoken utterance starts after the ~28s silent gap and maintains monotonic global offsets
        if let first = result.words.first, let last = result.words.last {
            #expect(first.start < 5.0)
            #expect(last.start > 25.0)
        }
    }
}

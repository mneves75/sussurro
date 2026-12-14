import Foundation
import SussurroCore
import Testing

private actor SharedCohereIntegrationFixture {
    static let shared = SharedCohereIntegrationFixture()
    private var actorInstance: CohereMetalActor?
    private var cachedAudio: [String: (url: URL, samples: [Float])] = [:]

    func actor(for folderURL: URL) -> CohereMetalActor {
        if let existing = actorInstance {
            return existing
        }
        let created = CohereMetalActor(folderURL: folderURL)
        actorInstance = created
        return created
    }

    func synthesizedPtBR(key: String, phrase: String) async throws -> (url: URL, samples: [Float]) {
        if let hit = cachedAudio[key] {
            return hit
        }
        let tmpAudio = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-test-\(key)-\(UUID().uuidString).aiff")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Luciana", "-o", tmpAudio.path, phrase]
        try say.run()
        say.waitUntilExit()
        #expect(say.terminationStatus == 0)
        let samples = try await AudioFileDecoder.decode16kMonoFloat(url: tmpAudio)
        cachedAudio[key] = (tmpAudio, samples)
        return (tmpAudio, samples)
    }
}

@Suite(.serialized)
struct CohereMetalIntegrationTests {
    @Test func transcribesRealPtBRAudioWithTimestampsIn8BitMode() async throws {
        let status = CohereMetalActor.inspectModelFolder()
        try #require(status.hasRequiredWeights, "Exported Cohere Nano model required at \(status.folderURL.path)")

        let (tmpAudio, _) = try await SharedCohereIntegrationFixture.shared.synthesizedPtBR(
            key: "ptbr-timestamps",
            phrase: "Olá, testando a transcrição em português com acentuação e pontuação."
        )
        let actor = await SharedCohereIntegrationFixture.shared.actor(for: status.folderURL)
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

        let actor = await SharedCohereIntegrationFixture.shared.actor(for: status.folderURL)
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

        let (_, shortSamples) = try await SharedCohereIntegrationFixture.shared.synthesizedPtBR(
            key: "ptbr-streaming",
            phrase: "Olá, testando streaming com áudio longo em português."
        )
        // Build ~35s sample (repeated phrase + 27s pause + repeated phrase) so AudioChunker splits into 2 chunks
        var combined: [Float] = shortSamples
        combined.append(contentsOf: [Float](repeating: 0, count: 16_000 * 28))
        combined.append(contentsOf: shortSamples)

        let actor = await SharedCohereIntegrationFixture.shared.actor(for: status.folderURL)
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

    @Test func transcribesBalancedPrecisionAlignsAndRunsBeamSearchOnPtBR() async throws {
        let status = CohereMetalActor.inspectModelFolder()
        try #require(status.hasRequiredWeights, "Exported Cohere Nano model required at \(status.folderURL.path)")

        let (_, samples) = try await SharedCohereIntegrationFixture.shared.synthesizedPtBR(
            key: "ptbr-balanced",
            phrase: "Olá, testando precisão balanceada e busca em feixe."
        )
        let actor = await SharedCohereIntegrationFixture.shared.actor(for: status.folderURL)

        // 1. Balanced precision + timestamps (head is 8-bit in .balanced, so beam search is disabled)
        try await actor.warmUp(quantization: .balanced, encoder: .gpu)
        let balancedInfo = await actor.loadedEngineInfo()
        #expect(balancedInfo?.decoderPrecisionLabel == "BAL")
        #expect(balancedInfo?.supportsBeamSearch == false)
        #expect(!(balancedInfo?.gpuProfile.isEmpty ?? true))

        let balancedResult = try await actor.transcribe(
            samples: samples,
            language: .pt,
            mode: .clean,
            timestamps: true,
            quantization: .balanced,
            encoder: .gpu
        )
        #expect(balancedResult.text.lowercased().contains("olá"))
        #expect(balancedResult.words.count >= 5)

        // 2. Forced alignment directly on the transcript
        let alignedWords = try await actor.align(
            samples: samples,
            text: balancedResult.text,
            language: .pt
        )
        #expect(alignedWords.count >= 5)
        #expect(alignedWords.allSatisfy { $0.end >= $0.start })

        // 3. Micro-beam search with timestamps disabled in int4 mode
        await actor.setBeamSearchEnabled(true)
        let beamResult = try await actor.transcribe(
            samples: samples,
            language: .pt,
            mode: .clean,
            timestamps: false,
            quantization: .int4,
            encoder: .gpu
        )
        #expect(beamResult.text.lowercased().contains("olá"))
        #expect(beamResult.words.isEmpty)
        let int4Info = await actor.loadedEngineInfo()
        #expect(int4Info?.decoderPrecisionLabel == "INT4")
        #expect(int4Info?.supportsBeamSearch == true)
    }

    @Test func cohereMetalTranscribesPtBREnUSAndCodeSwitchFixturesAccurately() async throws {
        let status = CohereMetalActor.inspectModelFolder()
        try #require(status.hasRequiredWeights, "Exported Cohere Nano model required at \(status.folderURL.path)")

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixturesDir = repoRoot.appendingPathComponent("ios/SussurroIOSTests/Fixtures", isDirectory: true)

        let actor = await SharedCohereIntegrationFixture.shared.actor(for: status.folderURL)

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

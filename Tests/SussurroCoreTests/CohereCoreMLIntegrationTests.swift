import Foundation
import SussurroCore
import Synchronization
import Testing

/// End-to-end Core ML v2 integration checks.
/// Explicitly skipped on CI or hosts where the Whisper Notes Core ML bundle is not installed;
/// set `SUSSURRO_COHERE_COREML_DIR` (and optionally `SUSSURRO_COHERE_COREML_ZIP`) to run full device/Mac inference.
@Suite(.serialized)
struct CohereCoreMLIntegrationTests {
    private static var configuredModelDir: String? {
        let value = ProcessInfo.processInfo.environment["SUSSURRO_COHERE_COREML_DIR"] ?? ""
        return value.isEmpty ? nil : value
    }

    private static var configuredZipPath: String? {
        let value = ProcessInfo.processInfo.environment["SUSSURRO_COHERE_COREML_ZIP"] ?? ""
        return value.isEmpty ? nil : value
    }

    private static var hasInferencePrerequisite: Bool {
        configuredModelDir != nil || CohereCoreMLModelStore.installed(requiresMarker: false) != nil
    }

    private static var hasZipPrerequisite: Bool {
        configuredZipPath != nil
    }

    @Test(.enabled(if: Self.hasInferencePrerequisite))
    func transcribesFixturesWithAdaptiveWindowsAndWordTimestamps() async throws {
        let installed = try #require(CohereCoreMLModelStore.installed(requiresMarker: false))

        let ratio = await CohereCoreMLActor.encoderNeuralEngineRatio(encoderURL: installed.encoder)
        print(String(format: "[COREML-E2E] ANE ratio=%.3f", ratio))
        #expect(ratio >= 0.5)

        let actor = CohereCoreMLActor(modelDirectoryURL: installed.directory, requireMarker: false)
        try await actor.warmUp(quantization: .int8, encoder: .neuralEngine)
        let info = await actor.loadedEngineInfo()
        #expect(info?.bundleKind == .coreMLNano)
        #expect(info?.hasWordTimestamps == true)

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixturesDir = repoRoot.appendingPathComponent("ios/SussurroIOSTests/Fixtures", isDirectory: true)

        // 1. PT-BR (clean + verbatim + timestamps)
        let ptSamples = try await AudioFileDecoder.decode16kMonoFloat(
            url: fixturesDir.appendingPathComponent("pt_br_sample.wav")
        )
        let ptClean = try await actor.transcribe(
            samples: ptSamples,
            language: .pt,
            mode: .clean,
            timestamps: true,
            quantization: .int8,
            encoder: .neuralEngine
        )
        print(String(format: "[COREML-E2E] pt_br clean (%.2fs): total=%.1fms enc=%.1fms dec=%.1fms align=%.1fms words=%d text=\"%@\"",
                     ptClean.timing.audioSeconds, ptClean.timing.totalMs, ptClean.timing.encoderMs,
                     ptClean.timing.decoderMs, ptClean.timing.alignMs, ptClean.words.count, ptClean.text))
        let ptLower = ptClean.text.lowercased()
        #expect(ptLower.contains("marcus") || ptLower.contains("marcos"))
        #expect(ptLower.contains("sussurro"))
        #expect(ptLower.contains("ditado"))
        #expect(ptLower.contains("iphone"))
        #expect(ptClean.alignmentError == nil)
        #expect(ptClean.words.count >= 5)
        for w in ptClean.words {
            #expect(w.start >= 0 && w.start <= w.end)
            #expect(w.end <= ptClean.timing.audioSeconds + 0.05)
        }

        let ptVerbatim = try await actor.transcribe(
            samples: ptSamples,
            language: .pt,
            mode: .verbatim,
            timestamps: false,
            quantization: .int8,
            encoder: .neuralEngine
        )
        #expect(!ptVerbatim.text.isEmpty)
        #expect(ptVerbatim.words.isEmpty)

        // 2. EN-US
        let enSamples = try await AudioFileDecoder.decode16kMonoFloat(
            url: fixturesDir.appendingPathComponent("en_us_sample.wav")
        )
        let enRes = try await actor.transcribe(
            samples: enSamples,
            language: .en,
            mode: .clean,
            timestamps: true,
            quantization: .int8,
            encoder: .neuralEngine
        )
        print(String(format: "[COREML-E2E] en_us (%.2fs): total=%.1fms words=%d text=\"%@\"",
                     enRes.timing.audioSeconds, enRes.timing.totalMs, enRes.words.count, enRes.text))
        let enLower = enRes.text.lowercased()
        #expect(enLower.contains("marcus"))
        #expect(enLower.contains("benchmark"))
        #expect(enRes.alignmentError == nil)
        #expect(enRes.words.count >= 5)

        // 3. Code-switch PT/EN
        let csSamples = try await AudioFileDecoder.decode16kMonoFloat(
            url: fixturesDir.appendingPathComponent("code_switch_sample.wav")
        )
        let csRes = try await actor.transcribe(
            samples: csSamples,
            language: .pt,
            mode: .clean,
            timestamps: true,
            quantization: .int8,
            encoder: .neuralEngine
        )
        print(String(format: "[COREML-E2E] code_switch (%.2fs): total=%.1fms words=%d text=\"%@\"",
                     csRes.timing.audioSeconds, csRes.timing.totalMs, csRes.words.count, csRes.text))
        let csLower = csRes.text.lowercased()
        #expect(csLower.contains("benchmark"))
        #expect(csLower.contains("metal"))
        #expect(csLower.contains("swift"))
        #expect(csRes.alignmentError == nil)
        #expect(csRes.words.count >= 5)

        // 4. Standalone forced alignment
        let forced = try await actor.align(samples: ptSamples, text: ptClean.text, language: .pt)
        #expect(forced.count == ptClean.words.count)
        #expect(forced.allSatisfy { $0.start >= 0 && $0.end >= $0.start })

        // 5. Multi-chunk streaming (> 35 s)
        var combined = ptSamples
        combined.append(contentsOf: [Float](repeating: 0, count: 16_000 * 30))
        combined.append(contentsOf: enSamples)

        let updatesLock = Mutex<[TranscriptionProgress]>([])
        let streamed = try await actor.transcribeStreaming(
            samples: combined,
            sourceName: "coreml-stream.wav",
            language: .auto,
            mode: .clean,
            timestamps: true,
            quantization: .int8,
            encoder: .neuralEngine
        ) { progress in
            updatesLock.withLock { $0.append(progress) }
        }
        let updates = updatesLock.withLock { $0 }
        #expect(updates.count >= 2)
        #expect(updates.contains(where: { $0.completedChunks == 2 && $0.totalChunks == 2 }))
        #expect(streamed.words.count >= 10)
        if let first = streamed.words.first, let last = streamed.words.last {
            #expect(first.start < 5.0)
            #expect(last.start > 25.0)
        }
    }

    @Test(.enabled(if: Self.hasZipPrerequisite))
    func installsRealHuggingFaceArchiveViaSwiftInstallerIfProvided() async throws {
        let zipPath = try #require(Self.configuredZipPath)
        try #require(FileManager.default.fileExists(atPath: zipPath))
        let zipURL = URL(fileURLWithPath: zipPath)
        let root = zipURL.deletingLastPathComponent().appendingPathComponent("swift-installer-e2e-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let installedDir = try await CohereCoreMLInstaller.install(
            release: CohereCoreMLModelStore.defaultRelease,
            root: root,
            fetch: { partialURL in
                try? FileManager.default.removeItem(at: partialURL)
                try FileManager.default.copyItem(at: zipURL, to: partialURL)
            }
        )
        let installed = CohereCoreMLModelStore.installed(
            in: installedDir,
            release: CohereCoreMLModelStore.defaultRelease,
            requiresMarker: true
        )
        #expect(installed != nil)
    }
}

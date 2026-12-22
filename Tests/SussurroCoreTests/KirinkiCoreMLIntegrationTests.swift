import Darwin
import Foundation
@testable import SussurroCore
import Testing

/// Head-to-head real-weight empirical benchmark for Kirinki-110M + Edit-14M + OfflineITN
/// versus Cohere Core ML on `en_us_sample.wav`, measuring Mach `TASK_VM_INFO` footprint,
/// latency, RTFx, disfluency cleanup, and router language isolation.
@Suite(.serialized)
struct KirinkiCoreMLIntegrationTests {
    private static var hasKirinki: Bool {
        KirinkiCoreMLModelStore.installed(requiresMarker: false) != nil
    }

    private static var hasCohereCoreML: Bool {
        CohereCoreMLModelStore.installed(requiresMarker: false) != nil
    }

    private static func memorySnapshot() -> (physMB: Double, neuralMB: Double, resMB: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride
        )
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (-1, -1, -1) }
        let mb = 1024.0 * 1024.0
        return (
            Double(info.phys_footprint) / mb,
            Double(info.ledger_tag_neural_nofootprint + info.ledger_tag_neural_nofootprint_compressed) / mb,
            Double(info.resident_size) / mb
        )
    }

    /// Core ML compiles on the first prediction. With the models only loaded, that made the first dictation about 20 times slower.
    @Test(.enabled(if: Self.hasKirinki))
    @MainActor func preparedRouterRunsTheFirstEnglishDictationAtFullSpeed() async throws {
        let installed = try #require(KirinkiCoreMLModelStore.installed(requiresMarker: false))
        let samples = (0..<32_000).map { Float(sin(Double($0) * 0.05)) * 0.2 }
        func firstEncoderPass(prepared: Bool) async throws -> Double {
            let router = SussurroEngineRouter(kirinkiDirectoryURL: installed.directory, requireKirinkiMarker: false)
            if prepared {
                // Exercise the launch path with a multilingual default but Kirinki for English.
                var settings = AppSettings()
                settings.language = .en
                await DictationCoordinator(engine: router, settings: settings).warmUpEngine()
            }
            let result = try await router.transcribe(
                samples: samples, language: .en, mode: .clean, timestamps: false, quantization: .int4, encoder: .neuralEngine
            )
            await router.unload()
            return result.timing.encoderMs
        }
        // The prepared router goes first, so nothing the other one compiled can help it. Both share the machine's load.
        let prepared = try await firstEncoderPass(prepared: true)
        let unprepared = try await firstEncoderPass(prepared: false)
        #expect(prepared * 3 < unprepared, "first pass: \(prepared) ms prepared, \(unprepared) ms unprepared")
        print("[KIRINKI-WARM] first encoder pass \(prepared) ms prepared, \(unprepared) ms unprepared")
    }

    /// The published weights often keep the word a speaker took back, so check the final text and not the labels.
    @Test(.enabled(if: KirinkiCoreMLModelStore.installed(requiresMarker: false)?.hasEditModel == true))
    func spokenCorrectionsEndAsTheReplacementOrAsSpoken() async throws {
        let installed = try #require(KirinkiCoreMLModelStore.installed(requiresMarker: false))
        let editor = KirinkiEditActor(
            modelURL: try #require(installed.editModel), vocabURL: try #require(installed.editVocab), configURL: installed.editConfig
        )
        let cleaned = try await editor.edit("Um, meet me at seven, actually eight thirty on v four point two.").text
        #expect(cleaned == "Meet me at 8:30 on v4.2.")

        func plain(_ text: String) -> String { text.lowercased().filter { $0 != "," && $0 != "?" } }
        var corrected = 0, total = 0
        for (old, new) in [("four point two", "four point three"), ("twenty five", "thirty five"),
                           ("five hundred fifty", "five hundred sixty"), ("two thousand five hundred", "three thousand five hundred")] {
            for cue in [", no,", " wait, no,", ", sorry,", ", I mean,", " scratch that,", ", actually"] {
                for (head, tail) in [("This started in build", "."), ("We need", " people for the event.")] {
                    let spoken = "\(head) \(old)\(cue) \(new)\(tail)"
                    let out = plain(try await editor.edit(spoken).text)
                    let isCorrected = out == plain(OfflineITNFormatter.format("\(head) \(new)\(tail)"))
                    #expect(isCorrected || out == plain(OfflineITNFormatter.format(spoken)), "\"\(spoken)\" became \"\(out)\"")
                    corrected += isCorrected ? 1 : 0
                    total += 1
                }
            }
        }
        #expect(corrected * 2 > total, "only \(corrected) of \(total) corrections were applied")
        print("[KIRINKI-EDIT] \(corrected) of \(total) corrections applied, the rest left as spoken")
        await editor.unload()
    }

    @Test(.enabled(if: Self.hasKirinki))
    func kirinkiTranscribesEnglishCleansDisfluenciesAndMeasuresRAM() async throws {
        let installed = try #require(KirinkiCoreMLModelStore.installed(requiresMarker: false))
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let enWav = repoRoot.appendingPathComponent("ios/SussurroIOSTests/Fixtures/en_us_sample.wav")
        let enSamples = try await AudioFileDecoder.decode16kMonoFloat(url: enWav)

        let before = Self.memorySnapshot()
        let actor = KirinkiCoreMLActor(modelDirectoryURL: installed.directory, requireMarker: false)
        let clock = ContinuousClock()
        let tLoad0 = clock.now
        try await actor.warmUp(quantization: .int4, encoder: .neuralEngine)
        let loadDt = clock.now - tLoad0
        let loadMs = Double(loadDt.components.seconds) * 1000.0 + Double(loadDt.components.attoseconds) / 1e15
        let afterLoad = Self.memorySnapshot()
        #if os(macOS)
        #expect(await actor.status() == .ready(quantization: .int4, encoder: .gpu))
        #endif

        let verbatim = try await actor.transcribe(
            samples: enSamples,
            language: .en,
            mode: .verbatim,
            timestamps: true,
            quantization: .int4,
            encoder: .neuralEngine
        )
        let clean = try await actor.transcribe(
            samples: enSamples,
            language: .en,
            mode: .clean,
            timestamps: true,
            quantization: .int4,
            encoder: .neuralEngine
        )
        let afterInfer = Self.memorySnapshot()

        print(String(
            format: "[KIRINKI-E2E] load=%.1fms mem_before=(phys=%.2f,ane=%.2f) after_load=(phys=%.2f,ane=%.2f) after_infer=(phys=%.2f,ane=%.2f)",
            loadMs, before.physMB, before.neuralMB,
            afterLoad.physMB, afterLoad.neuralMB,
            afterInfer.physMB, afterInfer.neuralMB
        ))
        print(String(
            format: "[KIRINKI-E2E] en_us verbatim (%.2fs): total=%.1fms enc=%.1fms dec=%.1fms rtfx=%.1fx words=%d text=\"%@\"",
            verbatim.timing.audioSeconds, verbatim.timing.totalMs, verbatim.timing.encoderMs,
            verbatim.timing.decoderMs, verbatim.timing.rtfx, verbatim.words.count, verbatim.text
        ))
        print(String(
            format: "[KIRINKI-E2E] en_us clean (%.2fs): total=%.1fms enc=%.1fms dec=%.1fms edit=%.2fms rtfx=%.1fx words=%d text=\"%@\"",
            clean.timing.audioSeconds, clean.timing.totalMs, clean.timing.encoderMs,
            clean.timing.decoderMs, clean.timing.alignMs, clean.timing.rtfx, clean.words.count, clean.text
        ))

        #expect(!verbatim.text.isEmpty)
        #expect(!clean.text.isEmpty)
        #expect(verbatim.words.count >= 5)
        #expect(clean.text.lowercased().contains("marcus") || clean.text.lowercased().contains("marcos"))
        #expect(clean.text.lowercased().contains("benchmark"))

        // Non-English strictly rejected by KirinkiCoreMLActor.
        await #expect(throws: KirinkiCoreMLError.unsupportedLanguage(.pt)) {
            try await actor.transcribe(
                samples: enSamples,
                language: .pt,
                mode: .clean,
                timestamps: false,
                quantization: .int4,
                encoder: .neuralEngine
            )
        }

        await actor.unload()

        // Head-to-head Cohere Core ML comparison when installed.
        if Self.hasCohereCoreML, let cohereInstalled = CohereCoreMLModelStore.installed(requiresMarker: false) {
            let cBefore = Self.memorySnapshot()
            let cohere = CohereCoreMLActor(modelDirectoryURL: cohereInstalled.directory, requireMarker: false)
            let cLoad0 = clock.now
            try await cohere.warmUp(quantization: .int8, encoder: .neuralEngine)
            let cLoadDt = clock.now - cLoad0
            let cLoadMs = Double(cLoadDt.components.seconds) * 1000.0 + Double(cLoadDt.components.attoseconds) / 1e15
            let cRes = try await cohere.transcribe(
                samples: enSamples,
                language: .en,
                mode: .clean,
                timestamps: true,
                quantization: .int8,
                encoder: .neuralEngine
            )
            let cAfter = Self.memorySnapshot()
            print(String(
                format: "[COHERE-VS-KIRINKI] cohere load=%.1fms total=%.1fms rtfx=%.1fx phys_delta=+%.2fMB ane_delta=+%.2fMB text=\"%@\"",
                cLoadMs, cRes.timing.totalMs, cRes.timing.rtfx,
                cAfter.physMB - cBefore.physMB, cAfter.neuralMB - cBefore.neuralMB,
                cRes.text
            ))
            await cohere.unload()
        }
    }
}

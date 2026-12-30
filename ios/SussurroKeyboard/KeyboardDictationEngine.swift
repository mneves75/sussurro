import Foundation
import SussurroCore

/// Coordinates on-device keyboard extension inference routing across:
/// 1. `KirinkiCoreMLActor` (English-only, ~74 MB, ~27 MB peak `phys_footprint`, Edit-14M + ITN)
/// 2. `CohereCoreMLActor` (14 languages, ~519 MB, ANE ratio verified)
/// 3. `AppleSpeechActor` (zero extra extension RAM fallback)
///
/// Tracks independent Jetsam `LoadGuard` circuit breakers for Kirinki and Cohere Core ML.
@MainActor
final class KeyboardDictationEngine {
    let cohereLoadGuard = LoadGuard(modelKey: "cohereCoreML")
    let kirinkiLoadGuard = LoadGuard(modelKey: "kirinkiCoreML")
    private let kirinkiActor = KirinkiCoreMLActor()
    private let coreMLActor = CohereCoreMLActor()
    private let appleSpeechActor = AppleSpeechActor(installedOnly: true)

    private var isTranscribingCoreML = false
    private var releaseCoreMLAfterTranscription = false
    private var isTranscribingKirinki = false
    private var releaseKirinkiAfterTranscription = false
    private var verifiedCoreMLANE: Bool?

    var isCircuitOpen: Bool {
        cohereLoadGuard.isCircuitOpen
    }

    func noteLaunch() {
        cohereLoadGuard.noteLaunch()
        kirinkiLoadGuard.noteLaunch()
    }

    func handleMemoryWarning() {
        if isTranscribingCoreML {
            releaseCoreMLAfterTranscription = true
        } else {
            Task { await coreMLActor.unload() }
        }
        if isTranscribingKirinki {
            releaseKirinkiAfterTranscription = true
        } else {
            Task { await kirinkiActor.unload() }
        }
    }

    func transcribeOnDevice(
        samples: [Float],
        settings: AppSettings,
        headroomBytes: UInt64,
        memoryWarned: Bool,
        memoryWarnedAgo: TimeInterval?,
        allowModelLoad: Bool = true
    ) async throws -> TranscriptionResult {
        let audioSeconds = Double(samples.count) / 16_000.0

        // 1. English-only Kirinki-110M + Edit-14M + ITN (~27.3 MB Jetsam RAM)
        if allowModelLoad, settings.language == .en,
           settings.preferKirinkiForEnglish,
           !kirinkiLoadGuard.isCircuitOpen,
           KirinkiCoreMLModelStore.isKeyboardEligible(),
           KeyboardMemoryBudget.allowsKirinkiTranscription(
               headroomBytes: headroomBytes,
               memoryWarned: memoryWarned,
               memoryWarnedAgo: memoryWarnedAgo,
               audioSeconds: audioSeconds
           ),
           KirinkiCoreMLModelStore.installed() != nil {
            isTranscribingKirinki = true
            kirinkiLoadGuard.beginAttempt()
            do {
                let res = try await kirinkiActor.transcribe(
                    samples: samples,
                    language: .en,
                    mode: settings.transcriptMode,
                    timestamps: false,
                    quantization: .int4,
                    encoder: .neuralEngine
                )
                kirinkiLoadGuard.endAttempt(succeeded: true)
                isTranscribingKirinki = false
                if releaseKirinkiAfterTranscription {
                    releaseKirinkiAfterTranscription = false
                    await kirinkiActor.unload()
                }
                return res
            } catch {
                kirinkiLoadGuard.endAttempt(succeeded: false)
                isTranscribingKirinki = false
                if releaseKirinkiAfterTranscription {
                    releaseKirinkiAfterTranscription = false
                    await kirinkiActor.unload()
                }
                // Fall through to Cohere Core ML / Apple Speech.
            }
        }

        // 2. Multilingual Cohere Transcribe 2.0 Nano Core ML (ANE-only verified)
        if allowModelLoad, !cohereLoadGuard.isCircuitOpen,
           CohereCoreMLActor.hasNeuralEngine,
           CohereCoreMLModelStore.isKeyboardEligible(),
           KeyboardMemoryBudget.allowsCoreMLTranscription(
               headroomBytes: headroomBytes,
               memoryWarned: memoryWarned,
               memoryWarnedAgo: memoryWarnedAgo,
               audioSeconds: audioSeconds
           ),
           let installed = CohereCoreMLModelStore.installed() {
            if verifiedCoreMLANE == nil {
                let ratio = await CohereCoreMLActor.encoderNeuralEngineRatio(encoderURL: installed.encoder)
                verifiedCoreMLANE = ratio >= 0.5
            }
            if verifiedCoreMLANE == true {
                isTranscribingCoreML = true
                cohereLoadGuard.beginAttempt()
                do {
                    let res = try await coreMLActor.transcribe(
                        samples: samples,
                        language: settings.language,
                        mode: settings.transcriptMode,
                        timestamps: false,
                        quantization: .int8,
                        encoder: .neuralEngine
                    )
                    cohereLoadGuard.endAttempt(succeeded: true)
                    isTranscribingCoreML = false
                    if releaseCoreMLAfterTranscription {
                        releaseCoreMLAfterTranscription = false
                        await coreMLActor.unload()
                    }
                    return res
                } catch {
                    cohereLoadGuard.endAttempt(succeeded: false)
                    isTranscribingCoreML = false
                    if releaseCoreMLAfterTranscription {
                        releaseCoreMLAfterTranscription = false
                        await coreMLActor.unload()
                    }
                    // Fall back to on-device Apple Speech if Cohere CoreML fails inside the extension.
                }
            }
        }

        // 3. Zero extra extension RAM fallback: Apple SpeechAnalyzer
        return try await appleSpeechActor.transcribe(
            samples: samples,
            language: settings.language,
            mode: settings.transcriptMode,
            timestamps: false,
            quantization: .int8,
            encoder: .neuralEngine
        )
    }
}

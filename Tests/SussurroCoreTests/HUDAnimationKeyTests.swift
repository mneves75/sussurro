import Foundation
@testable import SussurroCore
import Testing

/// The HUD restarts its spring whenever `hudAnimationKey` changes.
struct HUDAnimationKeyTests {
    private static let start = Date(timeIntervalSince1970: 1_000)

    @Test func previewTextDoesNotRestartTheSpring() {
        let previews: [String?] = [nil, "", "Então", "Então precisa", "Então preciso", "… the report is ready", String(repeating: "a", count: 140)]
        for handsFree in [false, true] {
            let keys = previews.map {
                DictationPhase.recording(handsFree: handsFree, startedAt: Self.start, livePreview: $0).hudAnimationKey
            }
            #expect(keys.allSatisfy { $0 == keys[0] })
        }
    }

    @Test func everyOtherChangeStillAnimates() {
        var random = SplitMix64(seed: 0x4855_44)
        var previewOnly = 0
        for _ in 0..<20_000 {
            let old = Self.phase(&random)
            let new = Self.phase(&random)
            var sameRecording = false
            if case let .recording(oldHands, oldStart, _) = old, case let .recording(newHands, newStart, _) = new {
                sameRecording = oldHands == newHands && oldStart == newStart
            }
            if sameRecording, old != new { previewOnly += 1 }
            #expect((old.hudAnimationKey == new.hudAnimationKey) == (old == new || sameRecording), "\(old) -> \(new)")
        }
        #expect(previewOnly > 100)
    }

    /// Few values per field, so that pairs which differ in one field only come up often.
    private static func phase(_ random: inout SplitMix64) -> DictationPhase {
        let text = ["", "Então", "Então precisa revisar", "ready"][random.nextInt(4)]
        switch random.nextInt(7) {
        case 0: return .idle
        case 1: return .loadingModel
        case 2:
            return .recording(handsFree: random.nextInt(2) == 0,
                              startedAt: start.addingTimeInterval(Double(random.nextInt(2))),
                              livePreview: random.nextInt(5) == 0 ? nil : text)
        case 3:
            return .transcribing(TranscriptionProgress(sourceName: "Microphone", stage: .transcribing, startedAt: start,
                                                       completedChunks: random.nextInt(3), totalChunks: 3, partialText: text))
        case 4: return .polishing
        case 5:
            let timing = TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1,
                                       totalMs: 5, tokenCount: 1)
            let entry = HistoryEntry(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), createdAt: start,
                                     rawText: text, finalText: text, language: .pt, mode: .clean, polishMode: .off,
                                     quantization: .int4, sourceName: "Microphone", words: [], timing: timing)
            return .result(entry, random.nextInt(2) == 0 ? .pasted : .savedToHistory)
        default: return .error(text)
        }
    }
}

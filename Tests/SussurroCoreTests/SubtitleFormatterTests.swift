import Foundation
import SussurroCore
import Testing

struct SubtitleFormatterTests {
    @Test func splitsCuesOnPauseGapAndCharacterLimit() {
        let words: [TimedWord] = [
            TimedWord(text: "Olá", start: 0.00, end: 0.30),
            TimedWord(text: "mundo", start: 0.32, end: 0.70),
            // Gap of 0.90s (> 0.65s default) triggers new cue
            TimedWord(text: "Testando", start: 1.60, end: 2.10),
            TimedWord(text: "legendas", start: 2.12, end: 2.65),
            TimedWord(text: "em", start: 2.66, end: 2.80),
            TimedWord(text: "português.", start: 2.82, end: 3.40),
        ]

        let cues = SubtitleFormatter.buildCues(words: words, maxGapSeconds: 0.65, maxCueDuration: 4.5, maxCharacters: 56)
        #expect(cues.count == 2)
        #expect(cues[0].text == "Olá mundo")
        #expect(cues[1].text == "Testando legendas em português.")

        let srt = SubtitleFormatter.formatSRT(words: words, fallbackText: "")
        #expect(srt.contains("00:00:00,000 --> 00:00:00,700"))
        #expect(srt.contains("2\n00:00:01,600 --> 00:00:03,400"))

        let vtt = SubtitleFormatter.formatVTT(words: words, fallbackText: "")
        #expect(vtt.hasPrefix("WEBVTT\n\n"))
        #expect(vtt.contains("00:00:01.600 --> 00:00:03.400"))
    }

    @Test func splitsLongContinuousSpeechByDurationAndLength() {
        let words = (0..<12).map { i in
            TimedWord(
                text: "palavra\(i)",
                start: Double(i) * 0.6,
                end: Double(i) * 0.6 + 0.5
            )
        }
        let cues = SubtitleFormatter.buildCues(words: words, maxGapSeconds: 2.0, maxCueDuration: 2.5, maxCharacters: 30)
        #expect(cues.count >= 3)
        #expect(cues.allSatisfy { ($0.end - $0.start) <= 3.0 })
    }

    @Test func activeWordBinarySearchMatchesLinearTimeRanges() {
        let words: [TimedWord] = [
            TimedWord(text: "um", start: 0.20, end: 0.40),
            TimedWord(text: "dois", start: 0.45, end: 0.70),
            TimedWord(text: "três", start: 1.10, end: 1.35),
        ]
        #expect(SubtitleFormatter.activeWordIndex(at: 0.05, in: words) == nil)
        #expect(SubtitleFormatter.activeWordIndex(at: 0.25, in: words) == 0)
        #expect(SubtitleFormatter.activeWordIndex(at: 0.55, in: words) == 1)
        #expect(SubtitleFormatter.activeWordIndex(at: 0.90, in: words) == nil)
        #expect(SubtitleFormatter.activeWordIndex(at: 1.20, in: words) == 2)
        #expect(SubtitleFormatter.activeWordIndex(at: 2.00, in: words) == nil)
    }
}

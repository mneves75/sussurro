import Foundation
import Observation
import Synchronization
@testable import SussurroCore
import Testing

@MainActor
struct TranscriptPlaybackTests {
    /// What the iOS transcript highlighted when every word compared its index with the active one.
    private func shippedRule(_ time: Double, _ isPlaying: Bool, _ words: [TimedWord]) -> [Int] {
        guard isPlaying || time > 0 else { return [] }
        return SubtitleFormatter.activeWordIndex(at: time, in: words).map { [$0] } ?? []
    }

    private func lit(_ playback: TranscriptPlayback) -> [Int] {
        playback.flags.indices.filter { playback.flags[$0].isActive }
    }

    private func word(_ start: Double, _ end: Double) -> TimedWord {
        TimedWord(text: "w", start: start, end: end)
    }

    @Test func highlightsAtGapsOverlapsEqualStartsAndEnds() {
        let playback = TranscriptPlayback()
        playback.load([word(0, 0.2), word(0.5, 0.5), word(1, 1.4), word(1.2, 1.3), word(2, 2.3), word(2, 2.2)])
        #expect(lit(playback) == [], "Waiting at zero highlights nothing")
        playback.isPlaying = true
        #expect(lit(playback) == [0])
        // A zero-length word stays lit for 80 ms. The word that started last wins an overlap.
        let expected: [(Double, [Int])] = [
            (0.2, [0]), (0.3, []), (0.5, [1]), (0.58, [1]), (0.59, []), (1.1, [2]),
            (1.25, [3]), (1.35, []), (2.1, [5]), (2.25, []), (9, []), (-1, []), (0.1, [0]),
        ]
        for (time, indices) in expected {
            playback.time = time
            #expect(lit(playback) == indices, "time \(time)")
        }
        playback.isPlaying = false
        #expect(lit(playback) == [0], "A pause keeps the word")
        playback.time = 0
        #expect(lit(playback) == [])
    }

    @Test func matchesTheShippedRuleOnHostileTimings() {
        var rng = SplitMix64(seed: 0x501A7E)
        let odd: [Double] = [.nan, .infinity, -.infinity, -0.0, 0, -3, 1e12, .leastNonzeroMagnitude]
        func value() -> Double {
            rng.nextInt(8) == 0 ? odd[rng.nextInt(odd.count)] : Double(rng.nextInt(60)) / 10
        }
        func transcript() -> [TimedWord] {
            var words = (0..<rng.nextInt(24)).map { _ in
                let start = value()
                return word(start, rng.nextInt(3) == 0 ? value() : start + Double(rng.nextInt(6)) / 10)
            }
            // History is read back as stored, so half of the transcripts keep their random order.
            if rng.nextInt(2) == 0 { words.sort { $0.start < $1.start } }
            return words
        }
        var checked = 0
        var highlighted = 0
        var mismatches = 0
        for _ in 0..<600 {
            let playback = TranscriptPlayback()
            var words = transcript()
            playback.load(words)
            for _ in 0..<200 {
                switch rng.nextInt(20) {
                case 0:
                    words = transcript()
                    playback.load(words)
                case 1, 2, 3:
                    playback.isPlaying.toggle()
                case 4..<12 where !words.isEmpty:
                    let boundary = words[rng.nextInt(words.count)]
                    let edge = [boundary.start, boundary.end, boundary.start + 0.08][rng.nextInt(3)]
                    playback.time = [edge, edge.nextUp, edge.nextDown][rng.nextInt(3)]
                default:
                    playback.time = value()
                }
                let expected = shippedRule(playback.time, playback.isPlaying, words)
                if lit(playback) != expected { mismatches += 1 }
                checked += 1
                highlighted += expected.count
            }
        }
        #expect(mismatches == 0)
        #expect(checked == 120_000)
        #expect(highlighted > 10_000, "The generator must reach highlighted states")
    }

    @Test func aTickInvalidatesOnlyTheWordsThatChange() {
        let playback = TranscriptPlayback()
        let words = (0..<300).map { word(Double($0) * 0.4, Double($0) * 0.4 + 0.3) }
        playback.load(words)
        playback.isPlaying = true
        // A flag that did not change keeps the observers of earlier ticks, so this holds words and not callbacks.
        let changedWords = Mutex<Set<Int>>([])
        let changedList = Mutex(0)
        var total = 0
        var worst = 0
        var previous = lit(playback)
        for tick in 1...600 {
            // Observe the way a view body does, then move the clock as the 50 ms playback task does.
            for (index, flag) in playback.flags.enumerated() {
                withObservationTracking { _ = flag.isActive } onChange: { _ = changedWords.withLock { $0.insert(index) } }
            }
            withObservationTracking { _ = (playback.words, playback.flags) } onChange: { changedList.withLock { $0 += 1 } }
            changedWords.withLock { $0 = [] }
            playback.time = Double(tick) * 0.05
            let now = lit(playback)
            let changed = changedWords.withLock { $0 }
            #expect(changed == Set(now).symmetricDifference(previous), "tick \(tick)")
            previous = now
            total += changed.count
            worst = max(worst, changed.count)
        }
        #expect(worst <= 2)
        // 30 seconds of speech at 2.5 words a second: each of the 75 words turns on and off.
        #expect(total >= 140 && total <= 152)
        #expect(changedList.withLock { $0 } == 0, "A tick must not invalidate the word list")
    }
}

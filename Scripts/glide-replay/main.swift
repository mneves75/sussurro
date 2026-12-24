import CoreGraphics
import Foundation
import Synchronization
import SussurroCore

/// Replays recorded strokes through the shipped promotion rule, word lists and decoder. See replay.py.
struct Recorded {
    let word: String
    let points: [(x: CGFloat, y: CGFloat, ms: Double)]
}

struct Tally {
    var strokes = 0, listed = 0, tapped = 0, empty = 0, first = 0, three = 0, taps = 0, swipedTaps = 0
    var milliseconds: [Double] = []
    var misses: [String: Int] = [:]

    static func + (a: Tally, b: Tally) -> Tally {
        Tally(strokes: a.strokes + b.strokes, listed: a.listed + b.listed, tapped: a.tapped + b.tapped, empty: a.empty + b.empty,
              first: a.first + b.first, three: a.three + b.three, taps: a.taps + b.taps, swipedTaps: a.swipedTaps + b.swipedTaps, milliseconds: a.milliseconds + b.milliseconds,
              misses: a.misses.merging(b.misses, uniquingKeysWith: +))
    }
}

/// Feeds a stroke to the shipped rule the way the key plane does. Returns nil when it stays a tap or ends too far away.
func track(_ stroke: Recorded, keys: [KeyboardKeyModel], metrics: KeyboardMetrics) -> [CGPoint]? {
    let points = stroke.points.map { (at: CGPoint(x: $0.x, y: $0.y), time: $0.ms / 1000) }
    guard let first = SussurroKeyboardLayout.key(at: points[0].at, in: keys), first.character != nil else { return nil }
    let pitch = CGSize(width: keys[0].frame.width + metrics.gap, height: metrics.keyHeight + metrics.rowGap)
    let bounds = CGRect(x: 0, y: 0, width: 440, height: metrics.keyPlaneHeight(rowCount: 4))
    guard bounds.insetBy(dx: -20, dy: -20).contains(points[points.count - 1].at) else { return nil }
    var glide = KeyboardGlideStroke(at: points[0].at, time: points[0].time)
    for point in points.dropFirst() {
        let key = SussurroKeyboardLayout.key(at: point.at, in: keys)
        glide.move(to: point.at, time: point.time, pitch: pitch, isOverAnotherLetter: bounds.contains(point.at) && key?.character != nil && key?.id != first.id)
    }
    return glide.isGlide ? glide.path + [points[points.count - 1].at] : nil
}

func fold(_ word: String) -> String { word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }

@main struct Replay {
    static func main() async throws {
        let arguments = CommandLine.arguments
        let folder = URL(filePath: arguments[1]), split = arguments[3], calibrated = arguments[4] == "calibrated"
        let language: SupportedLanguage = arguments[5] == "pt" ? .pt : .en
        let misses = Int(arguments[6]) ?? 0

        var listed = Set<String>()
        for name in ["Glide-en", "Glide-pt_br"] {
            for line in try String(contentsOf: folder.appending(path: "\(name).txt"), encoding: .utf8).split(separator: "\n") {
                listed.formUnion(line.split(separator: " ").dropFirst().map { fold(String($0)) })
            }
        }
        let vocabulary = await GlideVocabulary.readIndexes(in: Bundle(path: folder.path)!)

        // iPhone 18 Pro Max in portrait.
        let metrics = KeyboardMetrics.resolve(.init(isPad: false, isFloating: false, isLandscape: false, containerWidth: 440, screenMaxDimension: 956))
        let rows = [["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"], ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
                    ["⇧", "z", "x", "c", "v", "b", "n", "m", "⌫"], ["123", "😀", "space", "return"]]
        let keys = SussurroKeyboardLayout.layoutKeys(rows: rows, width: 440, metrics: metrics, showGlobe: false)
        var centers: [Character: CGPoint] = [:]
        for key in keys { if let letter = key.character?.first { centers[letter] = CGPoint(x: key.frame.midX, y: key.frame.midY) } }
        let q = centers["q"]!, column = centers["w"]!.x - q.x, row = centers["a"]!.y - q.y

        var strokes: [Recorded] = []
        for line in try String(contentsOf: URL(filePath: arguments[2]), encoding: .utf8).split(separator: "\n") where line.hasPrefix(split) {
            let fields = line.split(separator: "\t")
            strokes.append(Recorded(word: String(fields[2]), points: fields[3].split(separator: " ").map { point in
                let numbers = point.split(separator: ",").map { Double($0)! }
                // Plain rows take the recorded keyboard for four rows high, like ours. Its tuning users touch ever lower that way,
                // so calibrated rows put their median touch on each row at the key centers.
                let y = calibrated ? (numbers[1] - 0.447) / 0.844 : numbers[1] * 4 / 3 - 0.5
                return (q.x + (numbers[0] - 0.5) * column, q.y + y * row, numbers[2])
            }))
        }

        let recorded = strokes, known = listed, places = centers
        let total = Mutex(Tally())
        let clock = ContinuousClock()
        DispatchQueue.concurrentPerform(iterations: 64) { part in
            var tally = Tally()
            for index in stride(from: part, to: recorded.count, by: 64) {
                let stroke = recorded[index]
                if stroke.word.count == 1 {
                    tally.taps += 1
                    if track(stroke, keys: keys, metrics: metrics) != nil { tally.swipedTaps += 1 }
                    continue
                }
                tally.strokes += 1
                guard known.contains(stroke.word) else { continue }
                tally.listed += 1
                guard let path = track(stroke, keys: keys, metrics: metrics) else { tally.tapped += 1; continue }
                let began = clock.now
                let words = vocabulary.suggestions(path: path, centers: places, language: language).map(fold)
                let elapsed = clock.now - began
                tally.milliseconds.append(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
                if words.isEmpty { tally.empty += 1 }
                if words.first == stroke.word { tally.first += 1 } else { tally.misses["\(stroke.word)→\(words.first ?? "∅")", default: 0] += 1 }
                if words.contains(stroke.word) { tally.three += 1 }
            }
            let finished = tally
            total.withLock { $0 = $0 + finished }
        }
        let result = total.withLock { $0 }
        let share = { (count: Int) in String(format: "%5.1f%%", 100 * Double(count) / Double(result.listed)) }
        let times = result.milliseconds.sorted()
        guard !times.isEmpty else { return print("  no swipes in this split") }
        print("  \(result.listed) of \(result.strokes) strokes have a listed word; "
            + "\(result.swipedTaps) of \(result.taps) one-letter strokes became a swipe")
        print("  not a swipe \(share(result.tapped))  no word \(share(result.empty))  first \(share(result.first))  in three \(share(result.three))"
            + String(format: "  %.2f ms median, %.2f ms p95", times[times.count / 2], times[times.count * 95 / 100]))
        if misses > 0 {
            print("  " + result.misses.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(misses).map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        }
    }
}

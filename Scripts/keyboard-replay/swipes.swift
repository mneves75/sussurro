import CoreGraphics
import Dispatch
import Foundation
import SussurroCore

// Decodes recorded swipes with the shipped decoder and lists. swipes.py builds and runs it.
// usage: swipes <lists folder> <strokes.tsv> <first language: pt|en> <limit> [--timing]

/// Swipes carry no accents, capitals or apostrophes.
private func plain(_ word: String) -> String {
    word.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter(\.isLetter)
}

/// Only a dwell or a small return loop at a doubled letter can promote an otherwise
/// identical spelling. Keep this trial outside the keyboard until timed data exists.
private func timedChoices(_ choices: [String], path: [CGPoint], seconds: [Double], centers: [Character: CGPoint]) -> [String] {
    guard choices.count > 1, path.count == seconds.count, seconds.count >= 3,
          seconds.allSatisfy(\.isFinite), zip(seconds, seconds.dropFirst()).allSatisfy({ $0 < $1 }),
          let q = centers["q"], let w = centers["w"], w.x > q.x else { return choices }
    let pitch = w.x - q.x
    let first = Array(plain(choices[0]))
    for (index, choice) in choices.enumerated().dropFirst() {
        let letters = Array(plain(choice))
        guard letters.count == first.count + 1 else { continue }
        for i in 1..<letters.count where letters[i - 1] == letters[i] {
            var shorter = letters
            shorter.remove(at: i)
            guard shorter == first, let key = centers[letters[i]] else { continue }
            var start: Int?
            var excursion: CGFloat = 0
            for j in path.indices {
                let radius = hypot(path[j].x - key.x, path[j].y - key.y) / pitch
                if radius > 0.42 { start = nil; excursion = 0; continue }
                excursion = max(excursion, radius)
                guard radius <= 0.14 else { continue }
                guard let begin = start else { start = j; excursion = 0; continue }
                let duration = seconds[j] - seconds[begin]
                if duration > 0.35 { start = j; excursion = 0; continue }
                if duration >= 0.12 || (duration >= 0.06 && excursion >= 0.24) {
                    var ordered = choices
                    ordered.insert(ordered.remove(at: index), at: 0)
                    return ordered
                }
            }
        }
    }
    return choices
}

private func verifyTimingTrial() {
    let choices = ["later", "latter", "letter"]
    let centers: [Character: CGPoint] = ["q": .zero, "w": CGPoint(x: 1, y: 0), "t": CGPoint(x: 4, y: 0)]
    func first(_ xs: [CGFloat], _ times: [Double]) -> String? {
        timedChoices(choices, path: xs.map { CGPoint(x: $0, y: 0) }, seconds: times, centers: centers).first
    }
    let pause: [CGFloat] = [3, 4, 4, 5]
    precondition(first(pause, [0, 0.03, 0.16, 0.20]) == "latter")
    precondition(first([3, 4, 4.3, 4, 5], [0, 0.02, 0.05, 0.10, 0.13]) == "latter")
    for times in [[], [0, 0.03, 0.05, 0.10], [0, 0.03, 0.16, 0.12], [0, 0.03, 0.16, .nan]] {
        precondition(first(pause, times) == "later")
    }
    precondition(first([3, 4, 5, 4, 5], [0, 0.02, 0.05, 0.16, 0.2]) == "later")
}

@main struct Swipes {
    static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count > 4, let bundle = Bundle(path: arguments[1]), let limit = Int(arguments[4]) else { exit(64) }
        let timed = arguments.dropFirst(5).contains("--timing")
        if timed { verifyTimingTrial() }
        let first: SupportedLanguage = arguments[3] == "en" ? .en : .pt
        let experiment = ProcessInfo.processInfo.environment["SUSSURRO_GLIDE_GEOMETRY"] == "1"
        let decoder = KeyboardGlideDecoder(languagePolicy: experiment ? .geometry : .fixed)
        print("Language penalty: \(experiment ? "geometry" : "fixed"), first: \(arguments[3])")
        let lexicon = await KeyboardLexicon.load(from: bundle)
        // A swipe can only find a word that a list offers.
        var listed: Set<String> = []
        for name in ["Lexicon-pt_br", "Lexicon-en"] {
            guard let file = bundle.url(forResource: name, withExtension: "txt") else { exit(66) }
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                let key = Array(line.prefix(3))
                if key[1] != "f", key[2] == " " { listed.formUnion(line.dropFirst(3).split(separator: " ").map { plain(String($0)) }) }
            }
        }
        var centers: [Character: CGPoint] = [:]
        var strokes: [(word: String, path: [CGPoint], times: [Double])] = [], unlisted = 0
        for line in try String(contentsOfFile: arguments[2], encoding: .utf8).split(separator: "\n") where strokes.count < limit {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false), isLayout = fields.first == "keys"
            let values = fields.count == 3 ? fields[2].split(separator: " ") : []
            var times: [Double] = []
            let points = values.compactMap { value -> CGPoint? in
                if isLayout, value.dropFirst().first != "=" { return nil }
                let pair = value.dropFirst(isLayout ? 2 : 0).split(separator: ",", omittingEmptySubsequences: false)
                guard pair.count == 2 || (timed && !isLayout && pair.count == 3), let x = Double(pair[0]), let y = Double(pair[1]),
                      x.isFinite, y.isFinite else { return nil }
                if timed, pair.count == 3, let time = Double(pair[2]) { times.append(time) }
                return CGPoint(x: x, y: y)
            }
            guard !points.isEmpty, points.count == values.count, !fields[0].isEmpty, !fields[1].isEmpty else {
                print("Invalid swipe or keyboard layout")
                exit(65)
            }
            if isLayout {
                for (value, point) in zip(values, points) { centers[value.first!] = point }
            } else if listed.contains(plain(String(fields[1]))) {
                strokes.append((String(fields[1]), points, times))
            } else {
                unlisted += 1
            }
        }
        print("\(unlisted) swipes left out, because no list offers their word")
        guard !strokes.isEmpty, !centers.isEmpty else {
            print("Found \(strokes.count) swipes and \(centers.count) key centers")
            exit(65)
        }
        if timed {
            print("Timing controls passed. Complete timestamp sets: \(strokes.filter { $0.times.count == $0.path.count }.count)")
        }
        let layout = centers, recorded = strokes
        let decode: @Sendable (Int) -> [String] = { index in
            let stroke = recorded[index]
            let choices = decoder.words(along: stroke.path, centers: layout, lexicon: lexicon, primary: first)
            return timed ? timedChoices(choices, path: stroke.path, seconds: stroke.times, centers: layout) : choices
        }
        let answers = await withTaskGroup(of: (Int, [String]).self) { group in
            for index in recorded.indices { group.addTask { (index, decode(index)) } }
            var answers: [Int: [String]] = [:]
            for await (index, words) in group { answers[index] = words }
            return answers
        }
        var right = 0, offered = 0, empty = 0
        for (index, stroke) in recorded.enumerated() {
            let words = answers[index] ?? [], place = words.map(plain).firstIndex(of: plain(stroke.word))
            if words.isEmpty { empty += 1 }
            if place == 0 { right += 1 }
            if place != nil { offered += 1 } else { print("miss\t\(stroke.word)\t\(words.joined(separator: " "))") }
        }
        // One at a time, like the keyboard. Processor time hardly depends on what else this Mac does.
        let times = recorded.indices.prefix(300).map { index in
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            _ = decode(index)
            return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
        }.sorted()
        func percent(_ count: Int) -> String { String(format: "%.1f%%", 100 * Double(count) / Double(recorded.count)) }
        print("\(recorded.count) swipes: \(percent(right)) first, \(percent(offered)) in the first three, \(percent(empty)) empty,",
              String(format: "%.1f ms median, %.1f ms p95", times[times.count / 2], times[times.count * 95 / 100]))
    }
}

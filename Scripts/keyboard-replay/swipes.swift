import CoreGraphics
import Dispatch
import Foundation
import SussurroCore

// Decodes recorded swipes with the shipped decoder and lists. swipes.py builds and runs it.
// usage: swipes <lists folder> <strokes.tsv> <first language: pt|en> <limit>

/// Swipes carry no accents, capitals or apostrophes.
private func plain(_ word: String) -> String {
    word.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter(\.isLetter)
}

@main struct Swipes {
    static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count > 4, let bundle = Bundle(path: arguments[1]), let limit = Int(arguments[4]) else { exit(64) }
        let first: SupportedLanguage = arguments[3] == "en" ? .en : .pt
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
        var strokes: [(word: String, path: [CGPoint])] = [], unlisted = 0
        for line in try String(contentsOfFile: arguments[2], encoding: .utf8).split(separator: "\n") where strokes.count < limit {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false), isLayout = fields.first == "keys"
            let values = fields.count == 3 ? fields[2].split(separator: " ") : []
            let points = values.compactMap { value -> CGPoint? in
                if isLayout, value.dropFirst().first != "=" { return nil }
                let pair = value.dropFirst(isLayout ? 2 : 0).split(separator: ",", omittingEmptySubsequences: false)
                guard pair.count == 2, let x = Double(pair[0]), let y = Double(pair[1]),
                      x.isFinite, y.isFinite else { return nil }
                return CGPoint(x: x, y: y)
            }
            guard !points.isEmpty, points.count == values.count, !fields[0].isEmpty, !fields[1].isEmpty else {
                print("Invalid swipe or keyboard layout")
                exit(65)
            }
            if isLayout {
                for (value, point) in zip(values, points) { centers[value.first!] = point }
            } else if listed.contains(plain(String(fields[1]))) {
                strokes.append((String(fields[1]), points))
            } else {
                unlisted += 1
            }
        }
        print("\(unlisted) swipes left out, because no list offers their word")
        guard !strokes.isEmpty, !centers.isEmpty else {
            print("Found \(strokes.count) swipes and \(centers.count) key centers")
            exit(65)
        }
        let layout = centers, recorded = strokes
        let decode: @Sendable (Int) -> [String] = { index in
            KeyboardGlideDecoder().words(along: recorded[index].path, centers: layout, lexicon: lexicon, primary: first)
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

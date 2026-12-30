import SussurroCore
import UIKit

// Types sentences through the shipped keyboard engine with the real iOS spell checker. replay.py builds and runs it.
// usage: replay <lists folder> <sentences.txt> <first language: pt|en> <sentence limit> <modern|old> [strip|unknown]

@MainActor private let checker = UITextChecker()
@MainActor private var loaded: Set<String> = []

private struct SystemSpelling: KeyboardSpellChecking {
    func isWordValid(_ word: String, language: String) -> Bool {
        MainActor.assumeIsolated {
            // The keyboard remembers this answer too.
            let isProbe = word == KeyboardAutocorrectEngine.healthProbeWord
            if isProbe, loaded.contains(language) { return false }
            let valid = checker.rangeOfMisspelledWord(in: word, range: NSRange(location: 0, length: word.utf16.count),
                                                      startingAt: 0, wrap: false, language: language).location == NSNotFound
            if isProbe, !valid { loaded.insert(language) }
            return valid
        }
    }

    func guesses(forWord word: String, language: String) -> [String] {
        MainActor.assumeIsolated {
            checker.guesses(forWordRange: NSRange(location: 0, length: word.utf16.count), in: word, language: language) ?? []
        }
    }

    func completions(forPartialWord word: String, language: String) -> [String] {
        MainActor.assumeIsolated {
            let length = (word as NSString).length
            guard length > 0 else { return [] }
            return checker.completions(forPartialWordRange: NSRange(location: 0, length: length), in: word, language: language) ?? []
        }
    }
}

/// SplitMix64, so every run makes the same slips.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

private struct Outcomes: Encodable {
    var tries = 0, right = 0, offered = 0, wrong = 0
    var examples: [String] = []
}

private struct Report: Encodable {
    var letters = 0, saved = 0
    var medianMS = 0.0, p95MS = 0.0
    var kinds: [String: Outcomes] = [:]
}

private let neighbors: [Character: String] = {
    var keys: [(letter: Character, x: Double, y: Double)] = []
    for (y, (row, offset)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.35), ("zxcvbnm", 0.85)].enumerated() {
        for (x, letter) in row.enumerated() { keys.append((letter, Double(x) + offset, Double(y))) }
    }
    return Dictionary(uniqueKeysWithValues: keys.map { key in
        (key.letter, String(keys.filter { $0.letter != key.letter && hypot($0.x - key.x, $0.y - key.y) <= 1.25 }.map(\.letter)))
    })
}()

/// Half of the slips hit a neighboring key. The others swap, skip or double a letter. The first and last letters stay right.
private func slip(_ word: String, _ random: inout Seeded) -> String {
    var letters = Array(word)
    let i = Int.random(in: 1..<(letters.count - 1), using: &random)
    switch Int.random(in: 0..<10, using: &random) {
    case 0..<5: letters[i] = neighbors[letters[i]]?.randomElement(using: &random) ?? letters[i]
    case 5..<7: letters.swapAt(i, i + 1)
    case 7..<9: letters.remove(at: i)
    default: letters.insert(letters[i], at: i)
    }
    return String(letters)
}

private struct NoSpelling: KeyboardSpellChecking {
    func isWordValid(_ word: String, language: String) -> Bool { word == KeyboardAutocorrectEngine.healthProbeWord }
    func guesses(forWord word: String, language: String) -> [String] { [] }
}

private struct CompletionReport: Encodable {
    let mode: String
    var prefixes = 0, lookup = 0, shaped = 0, eligible = 0, expanded = 0
    var first = 0, offered = 0, eligibleFirst = 0, eligibleOffered = 0
    var letters = 0, saved = 0, correct = 0, changed = 0, mistakes = 0, wrong = 0, untouched = 0
    var joins = 0, splitsOffered = 0, spaceDifferences = 0
    var gains = 0, losses = 0
    var sentences: [[Int]] = []
    var medianMS = 0.0, p95MS = 0.0
}

/// Rotate which mode sees each input first. Target checks and expanded lookup are outside the timer.
@MainActor private func compareCompletions(_ lines: ArraySlice<Substring>, first: SupportedLanguage,
                                          lexicon: KeyboardLexicon, checker: any KeyboardSpellChecking) throws {
    guard lexicon.isReady else { exit(65) }
    let modes = KeyboardAutocorrectEngine.CompletionMode.allCases
    var reports = modes.map { CompletionReport(mode: $0.rawValue) }
    var times = modes.map { _ in [Double]() }
    var engine = KeyboardAutocorrectEngine()
    var turn = 0
    func trial(_ input: String, timed: Bool = false) -> [[KeyboardSuggestion]] {
        var strips = modes.map { _ in [KeyboardSuggestion]() }
        for index in modes.indices {
            let i = (index + turn) % modes.count
            engine.completionMode = modes[i]
            let start = ContinuousClock.now
            let result = engine.suggestions(contextBefore: input, primaryLanguage: first, checker: checker,
                                            learnedWords: [], personalVocabulary: [], replacementRules: [],
                                            lexiconTerms: [], lexicon: lexicon)
            let duration = start.duration(to: .now).components
            if timed { times[i].append(Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15) }
            strips[i] = result
        }
        turn += 1
        let baseline = strips[0].first(where: \.willAutoReplace)?.replacement
        for i in modes.indices where strips[i].first(where: \.willAutoReplace)?.replacement != baseline {
            reports[i].spaceDifferences += 1
        }
        return strips
    }

    var random = Seeded(state: 20_261_229)
    for line in lines {
        let totals = reports.map { ($0.prefixes, $0.first) }
        defer {
            for i in modes.indices {
                let deltas = [reports[i].prefixes - totals[i].0, reports[i].first - totals[i].1]
                reports[i].sentences.append(deltas)
            }
        }
        var before = ""
        let pieces = line.split(separator: " ")
        for (index, piece) in pieces.enumerated() {
            defer { before += piece + " " }
            let word = piece.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
            guard !word.isEmpty else { continue }
            let correct = trial(before + word)
            var saved = modes.map { _ in false }
            for i in modes.indices {
                reports[i].correct += 1
                reports[i].letters += word.count
                if let edit = correct[i].first(where: \.willAutoReplace), edit.replacement != word {
                    reports[i].changed += 1
                }
            }
            let plain = word.folding(options: .diacriticInsensitive, locale: nil)
            for length in 1..<word.count {
                let input = before + plain.prefix(length)
                let strips = trial(input, timed: true)
                let wasFirst = strips[0].first { $0.kind != .keepLiteral && $0.kind != .nextWord }?.replacement == word
                let stages = engine.completionStages(contextBefore: input, primaryLanguage: first, lexicon: lexicon, target: word)
                for i in modes.indices {
                    reports[i].prefixes += 1
                    if stages.lookup { reports[i].lookup += 1 }
                    if stages.shaped { reports[i].shaped += 1 }
                    if stages.eligible { reports[i].eligible += 1 }
                    if stages.expanded { reports[i].expanded += 1 }
                    let choices = strips[i].filter { $0.kind != .keepLiteral && $0.kind != .nextWord }
                    if wasFirst && choices.first?.replacement != word { reports[i].losses += 1 }
                    if choices.first?.replacement == word {
                        if !wasFirst { reports[i].gains += 1 }
                        reports[i].first += 1
                        if stages.eligible { reports[i].eligibleFirst += 1 }
                    }
                    if choices.contains(where: { $0.replacement == word }) {
                        reports[i].offered += 1
                        if stages.eligible { reports[i].eligibleOffered += 1 }
                        if !saved[i] { reports[i].saved += word.count - length; saved[i] = true }
                    }
                }
            }
            guard word.allSatisfy(\.isLetter) else { continue }
            var mistakes: [String] = []
            if plain != word { mistakes.append(plain) }
            if word.count >= 3 { mistakes.append(slip(plain, &random)) }
            for typed in mistakes where typed != word {
                let strips = trial(before + typed)
                for i in modes.indices {
                    reports[i].mistakes += 1
                    let result = strips[i].first(where: \.willAutoReplace)?.replacement ?? typed
                    if result == typed { reports[i].untouched += 1 }
                    else if result != word { reports[i].wrong += 1 }
                }
            }
            if word == piece, index + 1 < pieces.count {
                let next = pieces[index + 1].trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
                guard !next.isEmpty, next.allSatisfy(\.isLetter) else { continue }
                let strips = trial(before + word + next)
                for i in modes.indices {
                    reports[i].joins += 1
                    if strips[i].contains(where: { !$0.willAutoReplace && $0.replacement == word + " " + next }) {
                        reports[i].splitsOffered += 1
                    }
                }
            }
        }
    }
    for i in modes.indices {
        let sorted = times[i].sorted()
        guard !sorted.isEmpty else { exit(65) }
        reports[i].medianMS = sorted[sorted.count / 2]
        reports[i].p95MS = sorted[sorted.count * 95 / 100]
    }
    print(String(decoding: try JSONEncoder().encode(reports), as: UTF8.self))
}

@main struct Replay {
    @MainActor static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count > 5, let bundle = Bundle(path: arguments[1]), let limit = Int(arguments[4]) else { exit(64) }
        let lines = try String(contentsOfFile: arguments[2], encoding: .utf8).split(separator: "\n")
        let first: SupportedLanguage = arguments[3] == "en" ? .en : .pt
        let spelling = SystemSpelling()

        // A moment after the first question iOS swaps its old Portuguese dictionary for the current one, or never does.
        // A missing dictionary accepts every word, so it must reject the probe first. Exit 75 asks for another process.
        func isLoaded(_ code: String) -> Bool { !spelling.isWordValid(KeyboardAutocorrectEngine.healthProbeWord, language: code) }
        if arguments[5] == "none", arguments.contains("completions") {
            try compareCompletions(lines.prefix(limit), first: first, lexicon: await KeyboardLexicon.load(from: bundle),
                                   checker: NoSpelling())
            return
        }
        var isModern = false
        for _ in 0..<20 where !isModern {
            isModern = isLoaded("pt_BR") && spelling.isWordValid("aguentar", language: "pt_BR")
            if !isModern { try await Task.sleep(for: .milliseconds(100)) }
        }
        guard isLoaded("pt_BR"), isLoaded("en_US"), isModern == (arguments[5] == "modern") else { exit(75) }

        if arguments.contains("unknown") {
            let code = first == .en ? "en_US" : "pt_BR"
            for word in lines.map(String.init) where !spelling.isWordValid(word, language: code) {
                let name = word.prefix(1).uppercased() + word.dropFirst()
                print(spelling.isWordValid(name, language: code) ? name : word)
            }
            return
        }

        let lexicon = await KeyboardLexicon.load(from: bundle)
        if arguments.contains("completions") {
            try compareCompletions(lines.prefix(limit), first: first, lexicon: lexicon, checker: spelling)
            guard isLoaded("pt_BR"), spelling.isWordValid("aguentar", language: "pt_BR") == isModern else { exit(75) }
            return
        }
        var engine = KeyboardAutocorrectEngine()
        func strip(_ text: String, _ trace: TouchTrace? = nil) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: text, primaryLanguage: first, checker: spelling, learnedWords: [], personalVocabulary: [],
                               replacementRules: [], lexiconTerms: [], lexicon: lexicon, touchTrace: trace)
        }
        if arguments.contains("strip") {
            for line in lines {
                print(line, "→", strip(String(line)).dropFirst().map { $0.replacement + ($0.willAutoReplace ? "*" : "") }.joined(separator: " | "))
            }
            return
        }

        var centers: [Character: CGPoint] = [:]
        for (y, (row, offset)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.35), ("zxcvbnm", 0.85)].enumerated() {
            for (x, letter) in row.enumerated() {
                centers[letter] = CGPoint(x: Double(x) + offset, y: Double(y))
            }
        }
        if arguments.contains("taps") {
            struct TapStats: Encodable {
                var tries = 0, classicRight = 0, touchRight = 0, classicOffered = 0, touchOffered = 0
                var classicWrong = 0, touchWrong = 0, touchOnlyRight = 0, classicOnlyRight = 0
                var deadCenterNames = 0, deadCenterNameRewrites = 0
                var missEndTries = 0, missEndClassicRight = 0, missEndTouchRight = 0
                var accentTries = 0, accentClassicRight = 0, accentTouchRight = 0
                var examples: [String] = []
            }
            func gaussian(_ r: inout Seeded) -> Double {
                let u1 = max(Double(r.next() >> 11) * (1.0 / 9_007_199_254_740_992.0), 1e-12)
                let u2 = Double(r.next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
                return (-2.0 * log(u1)).squareRoot() * cos(2.0 * Double.pi * u2)
            }
            func nearestLetter(_ p: CGPoint) -> Character {
                centers.min { a, b in
                    let da = pow(p.x - a.value.x, 2) + pow(p.y - a.value.y, 2)
                    let db = pow(p.x - b.value.x, 2) + pow(p.y - b.value.y, 2)
                    return da < db
                }!.key
            }
            var stats = TapStats()
            var rng = Seeded(state: 0x7A25_2026_1234)
            for sentence in lines.prefix(limit) {
                var before = ""
                for piece in sentence.split(separator: " ") {
                    defer { before += piece + " " }
                    let word = String(piece.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?")))
                    guard word.count >= 3, word.count <= 20, word.allSatisfy({ $0 >= "a" && $0 <= "z" }) else { continue }
                    var letters: [Character] = [], points: [CGPoint] = []
                    let sigma = 0.30
                    for ch in word {
                        let c = centers[ch]!
                        let p = CGPoint(x: c.x + sigma * gaussian(&rng), y: c.y + sigma * gaussian(&rng))
                        letters.append(nearestLetter(p))
                        points.append(p)
                    }
                    let typed = String(letters)
                    guard typed != word else { continue }
                    let trace = TouchTrace(letters: letters, points: points, centers: centers)
                    let classic = strip(before + typed)
                    let touch = strip(before + typed, trace)
                    let cr = classic.first(where: \.willAutoReplace)?.replacement ?? typed
                    let tr = touch.first(where: \.willAutoReplace)?.replacement ?? typed
                    stats.tries += 1
                    if cr == word { stats.classicRight += 1 }
                    if tr == word { stats.touchRight += 1 }
                    if cr != typed, cr != word {
                        stats.classicWrong += 1
                        stats.examples.append("classic \(typed)→\(cr) (\(word))")
                    } else if cr == typed, classic.contains(where: { $0.replacement == word }) {
                        stats.classicOffered += 1
                    }
                    if tr != typed, tr != word {
                        stats.touchWrong += 1
                        if stats.examples.count < 40 { stats.examples.append("touch \(typed)→\(tr) (\(word))") }
                    } else if tr == typed, touch.contains(where: { $0.replacement == word }) {
                        stats.touchOffered += 1
                    }
                    if tr == word, cr != word { stats.touchOnlyRight += 1 }
                    if cr == word, tr != word { stats.classicOnlyRight += 1 }
                }
            }
            for sentence in lines.prefix(limit) {
                for piece in sentence.split(separator: " ") {
                    let word = String(piece.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?")))
                    guard word.count >= 3, word.count <= 20 else { continue }
                    // Missing-ending traced coverage (drop last letter, clean taps at remaining key centers).
                    let plain = word.folding(options: .diacriticInsensitive, locale: nil).lowercased()
                    if plain == word, word.count >= 4, word.allSatisfy({ $0 >= "a" && $0 <= "z" }) {
                        let stem = String(word.dropLast())
                        let letters = Array(stem)
                        let trace = TouchTrace(letters: letters, points: letters.map { centers[$0]! }, centers: centers)
                        let cr = strip(stem).first(where: \.willAutoReplace)?.replacement ?? stem
                        let tr = strip(stem, trace).first(where: \.willAutoReplace)?.replacement ?? stem
                        stats.missEndTries += 1
                        if cr == word { stats.missEndClassicRight += 1 }
                        if tr == word { stats.missEndTouchRight += 1 }
                    }
                    // Accented words typed via base-letter traces (σ=0.22 pitch).
                    if plain != word, plain.count == word.count, plain.allSatisfy({ $0 >= "a" && $0 <= "z" }) {
                        var letters: [Character] = [], points: [CGPoint] = []
                        for ch in plain {
                            let c = centers[ch]!
                            let p = CGPoint(x: c.x + 0.22 * gaussian(&rng), y: c.y + 0.22 * gaussian(&rng))
                            letters.append(nearestLetter(p))
                            points.append(p)
                        }
                        let typedA = String(letters)
                        let trace = TouchTrace(letters: letters, points: points, centers: centers)
                        let cr = strip(typedA).first(where: \.willAutoReplace)?.replacement ?? typedA
                        let tr = strip(typedA, trace).first(where: \.willAutoReplace)?.replacement ?? typedA
                        stats.accentTries += 1
                        if cr == word { stats.accentClassicRight += 1 }
                        if tr == word { stats.accentTouchRight += 1 }
                    }
                }
            }
            for name in ["fadil", "jannis", "karima", "zulmira", "taiane"] {
                let letters = Array(name)
                let trace = TouchTrace(letters: letters, points: letters.map { centers[$0]! }, centers: centers)
                stats.deadCenterNames += 1
                let touch = strip(name, trace)
                if touch.contains(where: \.willAutoReplace) { stats.deadCenterNameRewrites += 1 }
            }
            print(String(decoding: try JSONEncoder().encode(stats), as: UTF8.self))
            return
        }

        var report = Report()
        let traced = arguments.contains("typed")
        var times: [Double] = []
        var random: [String: Seeded] = [:]
        /// What Space would do to `typed`, compared with the word the sentence has.
        func attempt(_ kind: String, _ before: String, _ typed: String, _ word: String) {
            let letters = Array(typed.lowercased())
            let points = letters.compactMap { centers[$0] }
            let trace = traced && letters.count == points.count
                ? TouchTrace(letters: letters, points: points, centers: centers) : nil
            let start = ContinuousClock.now
            let choices = strip(before + typed, trace)
            if traced, trace != nil, kind != "correct" {
                times.append(Double(start.duration(to: .now).components.attoseconds) / 1e15)
            }
            let result = choices.first(where: \.willAutoReplace)?.replacement ?? typed
            report.kinds[kind, default: Outcomes()].tries += 1
            if result == word {
                report.kinds[kind]?.right += 1
            } else if result != typed {
                report.kinds[kind]?.wrong += 1
                report.kinds[kind]?.examples.append("\(typed)→\(result) (\(word))")
            } else if choices.contains(where: { $0.replacement == word }) {
                report.kinds[kind]?.offered += 1
            }
        }
        /// A mistyped word. Some slips spell the word itself, or only lack its accent, and do not count.
        func mistype(_ kind: String, _ before: String, _ word: String, _ plain: String, _ change: (inout Seeded) -> String) {
            let typed = change(&random[kind, default: Seeded(state: 20_261_223)])
            if typed != plain, typed != word { attempt(kind, before, typed, word) }
        }

        for sentence in lines.prefix(limit) {
            var before = ""
            for piece in sentence.split(separator: " ") {
                let word = piece.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
                defer { before += piece + " " }
                let isLowercase = word.allSatisfy(\.isLowercase)
                let hasOnlyLetters = word.allSatisfy(\.isLetter)
                guard word.count >= 2, hasOnlyLetters || word.contains("'"), !word.contains("-") else { continue }
                attempt("correct", before, word, word)
                let plain = word.folding(options: .diacriticInsensitive, locale: nil)
                if plain != word { attempt("no accent", before, plain, word) }
                if word.contains("'") { attempt("no apostrophe", before, word.replacing("'", with: ""), word) }
                if !before.isEmpty, word.count >= 3, word.first!.isUppercase, word.dropFirst().allSatisfy(\.isLowercase) {
                    attempt("no capital", before, word.lowercased(), word)
                }
                guard hasOnlyLetters else { continue }
                if isLowercase, word.count >= 3 {
                    mistype(word.count < 5 ? "short slip" : "slip", before, word, plain) { slip(plain, &$0) }
                }
                if isLowercase, word.count >= 5 {
                    let rest = String(plain.dropFirst())
                    mistype("first letter", before, word, plain) { String(neighbors[plain.first!]!.randomElement(using: &$0)!) + rest }
                    mistype("swapped start", before, word, plain) { _ in "\(rest.prefix(1))\(plain.prefix(1))\(rest.dropFirst())" }
                    mistype("no last letter", before, word, plain) { _ in String(plain.dropLast()) }
                }
                if isLowercase, word.count >= 7 { mistype("two slips", before, word, plain) { slip(slip(plain, &$0), &$0) } }

                // How soon does the strip offer the whole word?
                guard word.count >= 4 else { continue }
                report.letters += word.count
                var offered: Int?
                for length in 2..<word.count {
                    let typed = String(plain.prefix(length))
                    let start = ContinuousClock.now
                    let choices = strip(before + typed)
                    if !traced { times.append(Double(start.duration(to: .now).components.attoseconds) / 1e15) }
                    if offered == nil, choices.dropFirst().contains(where: { $0.replacement.lowercased() == word.lowercased() }) { offered = length }
                }
                if let offered { report.saved += word.count - offered }
            }
        }
        guard !times.isEmpty else {
            FileHandle.standardError.write(Data("The sentences need at least one word of four letters.\n".utf8))
            exit(65)
        }
        times.sort()
        report.medianMS = times[times.count / 2]
        report.p95MS = times[times.count * 95 / 100]
        print(String(decoding: try JSONEncoder().encode(report), as: UTF8.self))
    }
}

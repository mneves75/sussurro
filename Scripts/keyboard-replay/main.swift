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
        var engine = KeyboardAutocorrectEngine()
        func strip(_ text: String) -> [KeyboardSuggestion] {
            engine.suggestions(contextBefore: text, primaryLanguage: first, checker: spelling, learnedWords: [], personalVocabulary: [],
                               replacementRules: [], lexiconTerms: [], lexicon: lexicon)
        }
        if arguments.contains("strip") {
            for line in lines {
                print(line, "→", strip(String(line)).dropFirst().map { $0.replacement + ($0.willAutoReplace ? "*" : "") }.joined(separator: " | "))
            }
            return
        }

        var report = Report()
        var random: [String: Seeded] = [:]
        /// What Space would do to `typed`, compared with the word the sentence has.
        func attempt(_ kind: String, _ before: String, _ typed: String, _ word: String) {
            let choices = strip(before + typed)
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

        var times: [Double] = []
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
                    times.append(Double(start.duration(to: .now).components.attoseconds) / 1e15)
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

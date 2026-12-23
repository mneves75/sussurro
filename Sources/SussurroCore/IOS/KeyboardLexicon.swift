import Foundation

/// Brazilian Portuguese and US English words in order of use, for completions and corrections.
public struct KeyboardLexicon: Sendable {
    struct Candidate {
        let word: String
        /// The iOS dictionary that has to know the word, or nil when its spelling is settled.
        let dictionary: SupportedLanguage?
        /// Doublings below the most frequent word. The less likely language counts as rarer.
        let octave: Int
    }

    /// Both lists as seen from the cursor.
    struct Ranking {
        fileprivate let lexicon: KeyboardLexicon
        let first: SupportedLanguage
        /// The words before the cursor leave no doubt about the language.
        let isClear: Bool

        /// Words that extend `typed` or spell it with other accents, likeliest first.
        func completions(for typed: String) -> [Candidate] {
            // An accent finishes the word, so “ta” offers “tá” next to the more common “também”.
            func order(_ candidate: Candidate) -> Int { candidate.octave - (candidate.word.count == typed.count ? 2 : 0) }
            return candidates(for: typed) { $0.completions(for: $1, limit: 8) }.sorted { order($0) < order($1) }
        }

        /// Words at most one slip away from `typed`, including the word itself, in no particular order.
        func neighbors(of typed: String) -> [Candidate] {
            candidates(for: typed) { $0.neighbors(of: $1) }
        }

        /// How common `word` is in the language that uses it more.
        func octave(of word: String) -> Int {
            candidates(for: word) { words, keys in words.match(keys).map { [$0] } ?? [] }.map(\.octave).min() ?? RankedWords.unknown
        }

        func allowsSuggestion(_ word: String) -> Bool { lexicon.allowsSuggestion(word) }

        private func candidates(for typed: String, find: (RankedWords, [UInt8]) -> [RankedWords.Match]) -> [Candidate] {
            guard let keys = TypingDistance.keys(typed), !keys.isEmpty else { return [] }
            // The likelier language comes first, so it also wins ties.
            return KeyboardLexicon.languages(first: first).flatMap { language in
                // How many octaves of frequency the other language gives up.
                let penalty = language == first ? 0 : isClear ? 4 : 2
                return find(lexicon.words(in: language), keys).filter { $0.octave < RankedWords.unknown && allowsSuggestion($0.word) }.map {
                    Candidate(word: $0.word, dictionary: $0.isReviewed ? nil : language, octave: $0.octave + penalty)
                }
            }
        }
    }

    private let portuguese: RankedWords
    private let english: RankedWords

    public init(portuguese: Data, english: Data) {
        self.portuguese = RankedWords(portuguese)
        self.english = RankedWords(english)
    }

    /// Both exclusion lists must be available before any external source can offer a word.
    public var isReady: Bool { !portuguese.hidden.isEmpty && !english.hidden.isEmpty }

    public func allowsSuggestion(_ text: String) -> Bool {
        guard isReady else { return false }
        func hidden(_ word: String) -> Bool {
            portuguese.hidden.contains(word) || english.hidden.contains(word)
        }
        return text.split(whereSeparator: { !$0.isLetter }).allSatisfy { part in
            let word = part.lowercased()
            return !hidden(word) && (!word.hasSuffix("s") || !hidden(String(word.dropLast())))
        }
    }

    /// The keyboard types in two languages. Portuguese goes first unless the user chose English.
    static func languages(first: SupportedLanguage) -> [SupportedLanguage] {
        first == .en ? [.en, .pt] : [.pt, .en]
    }

    /// The last two words outweigh the configured language when they clearly belong to one of the two.
    func ranking(after text: Substring, primary: SupportedLanguage) -> Ranking {
        let words = text.suffix(48).split { !$0.isLetter && $0 != "'" && $0 != "’" }.suffix(2)
        let lead = words.compactMap { TypingDistance.keys($0) }.reduce(0) {
            $0 + english.octave(of: $1, anyAccent: true) - portuguese.octave(of: $1, anyAccent: true)
        }
        let isClear = abs(lead) >= 4
        return Ranking(lexicon: self, first: isClear ? (lead > 0 ? .pt : .en) : Self.languages(first: primary)[0], isClear: isClear)
    }

    /// Whether the list for `language` has this word. It stands in for a dictionary that iOS lacks.
    func lists(_ word: String, in language: SupportedLanguage) -> Bool {
        // “Mother's” and “encontra-se” are listed by their parts.
        let base = language == .en && word.hasSuffix("'s") ? word.dropLast(2) : word[...]
        return base.split(separator: "-").allSatisfy { part in
            TypingDistance.keys(part).flatMap { words(in: language).match($0) } != nil
        }
    }

    /// How the lists write a word: “iPhone” for “iphone”, “sla” for “Sla”, “Apple” for “apple”.
    func spelling(of word: String) -> RankedWords.Match? {
        guard let keys = TypingDistance.keys(word) else { return nil }
        let matches = [portuguese, english].compactMap { $0.match(keys) }.filter { $0.octave < RankedWords.unknown }
        return matches.first(where: \.isReviewed) ?? matches.first { $0.word != $0.word.lowercased() }
    }

    private func words(in language: SupportedLanguage) -> RankedWords { language == .en ? english : portuguese }
}

/// One language. Words stay in the mapped file until one matches.
///
/// A line holds the words that share an unaccented first letter and a frequency octave: `c7 claro coisas`.
/// Octave `n` covers ranks 2ⁿ..<2ⁿ⁺¹, so ranks compare across languages without storing counts.
/// A capital key, as in `Ib iPhone`, marks spellings reviewed by hand. Under octave `f` it holds vulgar words:
/// they stay as typed and are never offered. A capital word under a small key, as in `a9 Apple`, is an ordinary
/// word too, so its capital is only offered.
struct RankedWords: Sendable {
    /// The octave of a word that is not listed or never offered.
    static let unknown = 15

    struct Match {
        let word: String
        let octave: Int
        let isReviewed: Bool
    }

    private struct Line: Sendable {
        let octave: Int
        let isReviewed: Bool
        let words: Data

        func match(_ bytes: UnsafeRawBufferPointer) -> Match {
            Match(word: String(decoding: bytes, as: UTF8.self), octave: octave, isReviewed: isReviewed)
        }
    }
    private let lines: [UInt8: [Line]]
    private(set) var hidden: Set<String> = []

    init(_ data: Data) {
        var lines: [UInt8: [Line]] = [:]
        for line in data.split(separator: UInt8(ascii: "\n")) where line.count > 3 {
            let key = String(decoding: line.prefix(2), as: UTF8.self)
            guard let letter = key.utf8.first, let octave = key.last?.hexDigitValue else { continue }
            let words = line.dropFirst(3)
            if octave == Self.unknown {
                hidden.formUnion(words.split(separator: 32).map { String(decoding: $0, as: UTF8.self).lowercased() })
            }
            lines[letter | 0x20, default: []].append(Line(octave: octave, isReviewed: letter & 0x20 == 0, words: words))
        }
        self.lines = lines.mapValues { $0.sorted { $0.octave < $1.octave } }
    }

    func completions(for typed: [UInt8], limit: Int) -> [Match] {
        var found: [Match] = []
        scan(typed[0]) { bytes, line in
            if Self.length(of: typed, in: bytes, anyAccent: true) != nil { found.append(line.match(bytes)) }
            return found.count < limit
        }
        return found
    }

    func neighbors(of typed: [UInt8]) -> [Match] {
        var found: [Match] = []
        var letters: [UInt8] = []
        scan(typed[0]) { bytes, line in
            // An accented letter takes two bytes, so a listed word can be a little longer.
            if (-1...4).contains(bytes.count - typed.count) {
                Self.decode(bytes, into: &letters)
                if TypingDistance.isOneSlip(typed, letters) { found.append(line.match(bytes)) }
            }
            return true
        }
        // “hte” and “wuando” start with the wrong letter, so look those up directly.
        guard typed.count > 2 else { return found }
        let starts = [[typed[1], typed[0]] + typed[2...]] + TypingDistance.neighbors(of: typed[0]).map { [$0] + typed[1...] }
        return found + (starts.map { match($0, anyAccent: true) } + [plural(typed)]).compactMap { $0 }
    }

    /// iOS rejects many plurals such as “pizzarias” and “iPhones”, so a listed singular vouches for them.
    private func plural(_ typed: [UInt8]) -> Match? {
        let stem = Array(typed.dropLast())
        // “Viagem”, “sinal” and “voz” change their ending. Shorter stems are too often slips, except in “USBs”.
        guard stem.count > 2, typed.last == UInt8(ascii: "s"), let ending = stem.last, !"lmsxz".utf8.contains(ending),
              let singular = match(stem, anyAccent: true), stem.count > 3 || singular.isReviewed else { return nil }
        // It ranks below every listed word, so “frances” is still “francês” and not several times “France”.
        return Match(word: singular.word + "s", octave: max(singular.octave, Self.unknown - 1), isReviewed: singular.isReviewed)
    }

    func octave(of word: [UInt8], anyAccent: Bool) -> Int {
        match(word, anyAccent: anyAccent)?.octave ?? Self.unknown
    }

    func match(_ word: [UInt8], anyAccent: Bool = false) -> Match? {
        guard let first = word.first else { return nil }
        var match: Match?
        scan(first) { bytes, line in
            if Self.length(of: word, in: bytes, anyAccent: anyAccent) == bytes.count { match = line.match(bytes) }
            return match == nil
        }
        return match
    }

    /// Visits the words with this first letter in order of use until `visit` returns false.
    private func scan(_ letter: UInt8, _ visit: (UnsafeRawBufferPointer, Line) -> Bool) {
        for line in lines[TypingDistance.plain(letter)] ?? [] {
            let continues = line.words.withUnsafeBytes { bytes in
                var start = 0
                while start < bytes.count {
                    var end = start
                    while end < bytes.count, bytes[end] != UInt8(ascii: " ") { end += 1 }
                    guard visit(UnsafeRawBufferPointer(rebasing: bytes[start..<end]), line) else { return false }
                    start = end + 1
                }
                return true
            }
            guard continues else { return }
        }
    }

    /// How many bytes of `word` the typed letters cover, or nil. A typed accent must match exactly.
    private static func length(of typed: [UInt8], in word: UnsafeRawBufferPointer, anyAccent: Bool) -> Int? {
        var index = 0
        for key in typed {
            guard let letter = letter(in: word, at: &index),
                  letter == key || (anyAccent && TypingDistance.plain(letter) == key) else { return nil }
        }
        return index
    }

    private static func decode(_ word: UnsafeRawBufferPointer, into letters: inout [UInt8]) {
        letters.removeAll(keepingCapacity: true)
        var index = 0
        while let letter = letter(in: word, at: &index) { letters.append(letter) }
    }

    /// The next lowercase Latin-1 letter. UTF-8 stores À to ÿ as 0xC3 and one more byte.
    private static func letter(in word: UnsafeRawBufferPointer, at index: inout Int) -> UInt8? {
        guard index < word.count else { return nil }
        var letter = word[index]
        index += 1
        if letter == 0xC3, index < word.count {
            letter = word[index] &+ 0x40
            index += 1
        }
        let isCapital = (65...90).contains(letter) || (0xC0...0xDE).contains(letter)
        return isCapital ? letter | 0x20 : letter
    }
}

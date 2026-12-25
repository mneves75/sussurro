import Foundation

/// Brazilian Portuguese and US English words in order of use, for completions and corrections.
public struct KeyboardLexicon: Sendable {
    struct Candidate {
        let word: String
        /// False for a word that nobody vouches for. It only stays as typed.
        let isOffered: Bool
        /// Log2 of the frequency rank: one more means half as common. The less likely language counts as rarer.
        let rank: Float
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
            func order(_ candidate: Candidate) -> Float { candidate.rank - (candidate.word.count == typed.count ? 2 : 0) }
            return candidates(for: typed) { $0.completions(for: $1, limit: 8) }.sorted { order($0) < order($1) }
        }

        /// Words at most one slip away from `typed`, including the word itself, in no particular order.
        func neighbors(of typed: String) -> [Candidate] {
            candidates(for: typed) { $0.neighbors(of: $1) }
        }

        /// The rank of `word` in the language that uses it more.
        func rank(of word: String) -> Float {
            candidates(for: word) { words, keys in words.match(keys).map { [$0] } ?? [] }.map(\.rank).min() ?? RankedWords.unlisted
        }

        func allowsSuggestion(_ word: String) -> Bool { lexicon.allowsSuggestion(word) }

        /// How far the other language is behind, in halvings of use.
        fileprivate func handicap(of language: SupportedLanguage) -> Float { language == first ? 0 : isClear ? 4 : 2 }

        private func candidates(for typed: String, find: (RankedWords, [UInt8]) -> [RankedWords.Match]) -> [Candidate] {
            guard let keys = TypingDistance.keys(typed), !keys.isEmpty else { return [] }
            // The likelier language comes first, so it also wins ties.
            return KeyboardLexicon.languages(first: first).flatMap { language in
                find(lexicon.words(in: language), keys).filter { !$0.isVulgar && allowsSuggestion($0.word) }.map {
                    Candidate(word: $0.word, isOffered: $0.isOffered, rank: $0.rank + handicap(of: language))
                }
            }
        }
    }

    private let portuguese: RankedWords
    private let english: RankedWords

    /// Reads the bundled lists away from the main thread. They stay mapped, and only words that match become strings.
    @concurrent public static func load(from bundle: Bundle) async -> KeyboardLexicon {
        func file(_ name: String) -> Data {
            bundle.url(forResource: name, withExtension: "txt").flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) } ?? Data()
        }
        return KeyboardLexicon(portuguese: file("Lexicon-pt_br"), english: file("Lexicon-en"))
    }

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
            // “Assess” is no plural.
            return !hidden(word) && (!word.hasSuffix("s") || word.hasSuffix("ss") || !hidden(String(word.dropLast())))
        }
    }

    /// Visits every word that may be offered and starts with one of the 26 letters marked in `initials`: its UTF-8
    /// bytes, how far its language is behind and its rank.
    func visitWords(startingWith initials: [Bool], ranking: Ranking, _ visit: (UnsafeRawBufferPointer, Float, () -> Float) -> Void) {
        for language in Self.languages(first: ranking.first) {
            let handicap = ranking.handicap(of: language), words = words(in: language)
            for letter in initials.indices where initials[letter] {
                words.scan(UInt8(letter) + 97, onlyOffered: true) { bytes, line, index in
                    visit(bytes, handicap) { line.rank(of: index) }
                    return true
                }
            }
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
            $0 + english.rank(of: $1, anyAccent: true) - portuguese.rank(of: $1, anyAccent: true)
        }
        let isClear = abs(lead) >= 4
        return Ranking(lexicon: self, first: isClear ? (lead > 0 ? .pt : .en) : Self.languages(first: primary)[0], isClear: isClear)
    }

    /// Whether either list has this word.
    public func contains(_ word: String) -> Bool { lists(word, in: .pt) || lists(word, in: .en) }

    /// Whether the list for `language` has this word. It stands in for a dictionary that iOS lacks.
    func lists(_ word: String, in language: SupportedLanguage) -> Bool {
        // “Mother's” and “encontra-se” are listed by their parts.
        let base = language == .en && word.hasSuffix("'s") ? word.dropLast(2) : word[...]
        return base.split(separator: "-").allSatisfy { part in
            TypingDistance.keys(part).flatMap { words(in: language).match($0) } != nil
        }
    }

    /// How the lists write a word: “iPhone” for “iphone”, “sla” for “Sla”, “Apple” for “apple”.
    /// `isWord` tells whether it is right in lowercase too.
    func spelling(of word: String) -> (match: RankedWords.Match?, isWord: Bool) {
        guard let keys = TypingDistance.keys(word) else { return (nil, false) }
        let matches = [portuguese, english].compactMap { $0.match(keys) }.filter(\.isOffered)
        func isName(_ match: RankedWords.Match) -> Bool { match.word != match.word.lowercased() }
        return (matches.first(where: \.isReviewed) ?? matches.first(where: isName), !matches.allSatisfy(isName))
    }

    private func words(in language: SupportedLanguage) -> RankedWords { language == .en ? english : portuguese }
}

/// One language. Words stay in the mapped file until one matches.
///
/// A line holds the words that share an unaccented first letter and a frequency octave: `c7 claro coisas`.
/// Octave `n` covers ranks 2ⁿ..<2ⁿ⁺¹, so ranks compare across languages without storing counts.
/// A capital key, as in `Ib iPhone`, marks spellings reviewed by hand. iOS knew the others when the list was made.
/// A capital word under a small key, as in `a9 Apple`, may be an ordinary word too.
/// Two kinds stay as typed and are never offered: vulgar words under octave `f`, and words that nobody vouches
/// for, which have a question mark after the key: `kc?kakashi`.
struct RankedWords: Sendable {
    /// The rank of a word that is not listed.
    static let unlisted: Float = 17
    /// The octave that holds the vulgar words.
    private static let vulgar = 15

    struct Match {
        let word: String
        let rank: Float
        let isReviewed: Bool
        let isOffered: Bool
        var isVulgar = false
    }

    struct Line: Sendable {
        let octave: Int
        let isReviewed: Bool
        let isOffered: Bool
        let words: Data
        /// How many words separate two neighbors, which share their first letter.
        fileprivate(set) var spacing: Float = 0

        /// Log2 of the frequency rank. Words keep their order of use inside a line.
        func rank(of index: Int) -> Float { log2(Float(1 << octave) + spacing * Float(index)) }

        fileprivate func match(_ bytes: UnsafeRawBufferPointer, _ index: Int) -> Match {
            let isVulgar = octave == vulgar
            return Match(word: String(decoding: bytes, as: UTF8.self), rank: isVulgar ? unlisted : rank(of: index),
                         isReviewed: isReviewed, isOffered: isOffered, isVulgar: isVulgar)
        }
    }
    private let lines: [UInt8: [Line]]
    private(set) var hidden: Set<String> = []

    init(_ data: Data) {
        var lines: [UInt8: [Line]] = [:]
        for line in data.split(separator: UInt8(ascii: "\n")) where line.count > 3 {
            let key = Array(line.prefix(3)), words = line.dropFirst(3)
            guard let octave = Character(UnicodeScalar(key[1])).hexDigitValue else { continue }
            if octave == Self.vulgar {
                hidden.formUnion(words.split(separator: 32).map { String(decoding: $0, as: UTF8.self).lowercased() })
            }
            lines[key[0] | 0x20, default: []].append(Line(octave: octave, isReviewed: key[0] & 0x20 == 0,
                                                          isOffered: octave != Self.vulgar && key[2] == UInt8(ascii: " "), words: words))
        }
        // The last octave holds all the rarer words, however many there are.
        let counts = lines.mapValues { $0.map { line in line.words.withUnsafeBytes { $0.count { $0 == UInt8(ascii: " ") } } + 1 } }
        let total = lines.reduce(0) { sum, entry in
            sum + zip(entry.value, counts[entry.key] ?? []).reduce(0) { $0 + ($1.0.octave == Self.vulgar ? 0 : $1.1) }
        }
        let last = 1 << (Self.vulgar - 1)
        for (letter, counts) in counts {
            for (index, count) in counts.enumerated() {
                let octave = lines[letter]?[index].octave ?? 0
                lines[letter]?[index].spacing = Float(1 << octave == last ? max(total - last, last) : 1 << octave) / Float(count)
            }
        }
        self.lines = lines.mapValues { $0.sorted { $0.octave < $1.octave } }
    }

    func completions(for typed: [UInt8], limit: Int) -> [Match] {
        var found: [Match] = []
        scan(typed[0], onlyOffered: true) { bytes, line, index in
            if Self.length(of: typed, in: bytes, anyAccent: true) != nil { found.append(line.match(bytes, index)) }
            return found.count < limit
        }
        return found
    }

    func neighbors(of typed: [UInt8]) -> [Match] {
        var found: [Match] = []
        var letters: [UInt8] = []
        scan(typed[0]) { bytes, line, index in
            // An accented letter takes two bytes, so a listed word can be a little longer.
            if (-1...4).contains(bytes.count - typed.count) {
                Self.spell(bytes, into: &letters)
                if TypingDistance.isOneSlip(typed, letters) { found.append(line.match(bytes, index)) }
            }
            return true
        }
        // “hte” and “wuando” start with the wrong letter, so look those up directly.
        guard typed.count > 2 else { return found }
        let starts = [[typed[1], typed[0]] + typed[2...]] + TypingDistance.neighbors(of: typed[0]).map { [$0] + typed[1...] }
        return found + (starts.map { match($0, anyAccent: true) } + [derived(typed)]).compactMap { $0 }
    }

    /// Endings of diminutives and of nouns such as “cacheador”, and what the word they come from has instead.
    private static let endings = [("quinh", ["co", "ca"]), ("guinh", ["go", "ga"]), ("zinh", [""]), ("inh", ["o", "a", "e"]), ("dor", ["r", "do"])]

    /// iOS rejects many plurals and diminutives, such as “iPhones” and “levinho”, so a listed word vouches for them.
    /// They rank below every listed word. “Frances” is still “francês” and not several times “France”.
    private func derived(_ typed: [UInt8]) -> Match? {
        let isPlural = typed.last == UInt8(ascii: "s")
        var stem = Array(isPlural ? typed.dropLast() : typed[...])
        // “Viagem”, “sinal” and “voz” change their ending. Shorter stems are too often slips, except in “USBs”.
        if isPlural, stem.count > 2, let ending = stem.last, !"lmsxz".utf8.contains(ending),
           let word = match(stem, anyAccent: true), stem.count > 3 || word.isReviewed {
            return Match(word: word.word + "s", rank: Self.unlisted, isReviewed: word.isReviewed, isOffered: word.isOffered)
        }
        // “Umidificada” comes from “umidificado”. A and O are at opposite ends of the keyboard, so it is no slip.
        let feminine = isPlural ? "as" : "a", masculine = isPlural ? "os" : "o"
        if stem.count > 4, stem.last == UInt8(ascii: "a"), stem[stem.count - 2] != UInt8(ascii: "a"),
           let word = match(stem.dropLast() + Array(masculine.utf8), anyAccent: true), word.isOffered, word.word.hasSuffix(masculine) {
            return Match(word: word.word.dropLast(masculine.count) + feminine, rank: Self.unlisted, isReviewed: false, isOffered: true)
        }
        // “Café” loses its accent in “cafezinho”, but “coração” keeps both marks in “coraçãozinho”.
        guard typed.allSatisfy({ $0 < 0x80 || [0xE3, 0xE7, 0xF5].contains($0) }) else { return nil }
        if let vowel = stem.last, "aeo".utf8.contains(vowel) { stem.removeLast() }
        for (ending, replacements) in Self.endings where stem.suffix(ending.utf8.count).elementsEqual(ending.utf8) {
            let bases = replacements.map { stem.dropLast(ending.utf8.count) + Array($0.utf8) }
            // “Bom” becomes “bonzinho”, and “poquinho” does not come from “poço”.
            if bases.contains(where: { base in
                base.count > 2 && base.last != UInt8(ascii: "m") && match(base, anyAccent: ending != "quinh")?.isOffered == true
            }) {
                let word = String(String.UnicodeScalarView(typed.map { Unicode.Scalar($0) }))
                return Match(word: word, rank: Self.unlisted, isReviewed: false, isOffered: true)
            }
        }
        return nil
    }

    func rank(of word: [UInt8], anyAccent: Bool) -> Float {
        match(word, anyAccent: anyAccent)?.rank ?? Self.unlisted
    }

    func match(_ word: [UInt8], anyAccent: Bool = false) -> Match? {
        guard let first = word.first else { return nil }
        var match: Match?
        scan(first) { bytes, line, index in
            if Self.length(of: word, in: bytes, anyAccent: anyAccent) == bytes.count { match = line.match(bytes, index) }
            return match == nil
        }
        return match
    }

    /// Visits the words with this first letter in order of use until `visit` returns false.
    @inline(__always)
    func scan(_ letter: UInt8, onlyOffered: Bool = false, _ visit: (UnsafeRawBufferPointer, Line, Int) -> Bool) {
        for line in lines[TypingDistance.plain(letter)] ?? [] where line.isOffered || !onlyOffered {
            let continues = line.words.withUnsafeBytes { bytes in
                var start = 0, index = 0
                while start < bytes.count {
                    var end = start
                    while end < bytes.count, bytes[end] != UInt8(ascii: " ") { end += 1 }
                    guard visit(UnsafeRawBufferPointer(rebasing: bytes[start..<end]), line, index) else { return false }
                    start = end + 1
                    index += 1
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

    static func spell(_ word: UnsafeRawBufferPointer, into letters: inout [UInt8]) {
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

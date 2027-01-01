import CoreGraphics
import Foundation
import os
import Synchronization

/// Brazilian Portuguese and US English words in order of use, for completions and corrections.
public final class KeyboardLexicon: Sendable {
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
        func completions(for typed: String, limit: Int = 8) -> [Candidate] {
            // An accent finishes the word, so “ta” offers “tá” next to the more common “também”.
            let items = candidates(for: typed) { $0.completions(for: $1, limit: limit) }.map {
                (key: $0.rank - ($0.word.count == typed.count ? 2 : 0), candidate: $0)
            }
            return items.sorted { $0.key < $1.key }.map(\.candidate)
        }

        /// The strip only needs a few choices. A less frequent ending still protects a prefix from a swap.
        func hasOneLetterEnding(_ typed: [UInt8]) -> Bool {
            KeyboardLexicon.languages(first: first).contains { language in
                let index = lexicon.words(in: language).beamIndex
                guard let (lo, hi) = index.triePrefixRange(of: typed), lo < hi else { return false }
                return (lo..<hi).contains { i in
                    index.length(i) == typed.count + 1 && index.isOffered(i) && index.hasPrefix(i, of: typed)
                }
            }
        }

        /// Replay inspects the original lookup before bilingual filtering and slot selection.
        func rawCompletions(for typed: String) -> [String] {
            guard let keys = TypingDistance.keys(typed) else { return [] }
            return KeyboardLexicon.languages(first: first).flatMap {
                lexicon.words(in: $0).completions(for: keys, limit: 8).map(\.word)
            }
        }

        func offersOrdinary(_ word: String, in language: SupportedLanguage) -> Bool {
            guard let keys = TypingDistance.keys(word), let m = lexicon.words(in: language).match(keys),
                  m.word == word, m.isOffered, !m.isVulgar else { return false }
            return allowsSuggestion(word)
        }

        /// Words at most one slip away from `typed`, including the word itself, in no particular order.
        func neighbors(of typed: String) -> [Candidate] {
            candidates(for: typed) { words, keys, language in
                words.neighbors(of: keys, allowPortugueseDerivations: language == .pt)
            }
        }

        /// The rank of `word` in the language that uses it more.
        func rank(of word: String) -> Float {
            guard let keys = TypingDistance.keys(word), !keys.isEmpty else { return RankedWords.unlisted }
            var best = Float.infinity
            for language in KeyboardLexicon.languages(first: first) {
                guard let m = lexicon.words(in: language).match(keys), !m.isVulgar, allowsSuggestion(m.word) else { continue }
                let r = m.rank + handicap(of: language)
                if r < best { best = r }
            }
            return best.isInfinite ? RankedWords.unlisted : best
        }

        func allowsSuggestion(_ word: String) -> Bool { lexicon.allowsSuggestion(word) }
        func allowsSystemSuggestion(_ word: String) -> Bool { lexicon.allowsSystemSuggestion(word, in: first) }

        /// How far the other language is behind, in halvings of use.
        func handicap(of language: SupportedLanguage) -> Float { language == first ? 0 : isClear ? 4 : 2 }

        private func candidates(for typed: String, find: (RankedWords, [UInt8], SupportedLanguage) -> [RankedWords.Match]) -> [Candidate] {
            guard let keys = TypingDistance.keys(typed), !keys.isEmpty else { return [] }
            // The likelier language comes first, so it also wins ties.
            var result: [Candidate] = []
            result.reserveCapacity(24)
            for language in KeyboardLexicon.languages(first: first) {
                let handicap = handicap(of: language)
                for m in find(lexicon.words(in: language), keys, language) where !m.isVulgar && allowsSuggestion(m.word) {
                    result.append(Candidate(word: m.word, isOffered: m.isOffered, rank: m.rank + handicap))
                }
            }
            return result
        }

        private func candidates(for typed: String, find: (RankedWords, [UInt8]) -> [RankedWords.Match]) -> [Candidate] {
            candidates(for: typed) { words, keys, _ in find(words, keys) }
        }
    }

    private let portuguese: RankedWords
    private let english: RankedWords
    private let hiddenHashes: [UInt64]

    private enum Load: Sendable {
        case loading(Task<KeyboardLexicon, Never>)
        case ready(KeyboardLexicon)
    }
    private static let sharedLoads = Mutex<[String: Load]>([:])

    /// A warning drops idle results. An active build stays shared until its cache write ends.
    public static func clearSharedLoadCache() {
        sharedLoads.withLock { loads in
            loads = loads.filter { if case .loading = $0.value { true } else { false } }
        }
    }

    @concurrent public static func load(from bundle: Bundle) async -> KeyboardLexicon {
        let key = bundle.bundleURL.path
        let load = sharedLoads.withLock { loads in
            if let existing = loads[key] { return existing }
            let work = Load.loading(Task.detached(priority: .userInitiated) {
                let result = await Self.loadUncached(from: bundle)
                if let save = result.save {
                    // Return the first usable dictionary immediately. The next opening can map the file.
                    Task.detached(priority: .utility) {
                        await save.value
                        _ = sharedLoads.withLock { $0.removeValue(forKey: key) }
                    }
                } else {
                    sharedLoads.withLock { $0[key] = result.lexicon.isReady ? .ready(result.lexicon) : nil }
                }
                return result.lexicon
            })
            loads[key] = work
            return work
        }
        switch load {
        case .loading(let task): return await task.value
        case .ready(let lexicon): return lexicon
        }
    }

    private static func loadUncached(from bundle: Bundle) async -> (lexicon: KeyboardLexicon, save: Task<Void, Never>?) {
        func file(_ name: String) -> Data {
            bundle.url(forResource: name, withExtension: "txt").flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) } ?? Data()
        }
        let portuguese = file("Lexicon-pt_br"), english = file("Lexicon-en")
        #if os(iOS)
        return await indexed(portuguese: portuguese, english: english, at: URL.cachesDirectory.appendingPathComponent("KeyboardIndex"))
        #else
        // The Mac replay shares a cache directory with unrelated command-line programs.
        return (KeyboardLexicon(portuguese: portuguese, english: english), nil)
        #endif
    }

    /// Maps a validated cached index for this build and word lists, or builds once and writes it
    /// asynchronously. Callers can use the built copy even when the cache is unavailable.
    static func indexed(portuguese: Data, english: Data, at file: URL) async -> (lexicon: KeyboardLexicon, save: Task<Void, Never>?) {
        let key = KeyboardIndexFile.key(portuguese: portuguese, english: english)
        if let key, let mapped = KeyboardLexicon(mapping: file, key: key, portuguese: portuguese, english: english) {
            return (mapped, nil)
        }
        let built = await coldLoad(portuguese: portuguese, english: english)
        guard let key, built.isReady else { return (built, nil) }
        return (built, Task.detached(priority: .utility) {
            built.save(to: file, key: key, portuguese: portuguese, english: english)
        })
    }

    @discardableResult
    func save(to file: URL, key: Data, portuguese: Data, english: Data) -> Bool {
        KeyboardIndexFile.write(to: file, key: key) { writer in
            self.portuguese.write(to: &writer, source: portuguese)
            self.english.write(to: &writer, source: english)
        }
    }

    init?(mapping file: URL, key: Data, portuguese: Data, english: Data) {
        guard var reader = KeyboardIndexFile.read(file, key: key),
              let first = RankedWords(&reader, source: portuguese),
              let second = RankedWords(&reader, source: english), reader.isAtEnd else { return nil }
        self.portuguese = first
        self.english = second
        self.hiddenHashes = Self.hashes(first.hidden, second.hidden)
    }

    public convenience init(portuguese: Data, english: Data) {
        self.init(portuguese: RankedWords(portuguese), english: RankedWords(english))
    }

    private init(portuguese: RankedWords, english: RankedWords) {
        self.portuguese = portuguese
        self.english = english
        self.hiddenHashes = Self.hashes(portuguese.hidden, english.hidden)
    }

    /// The temporary pools can overlap on a cold start. Serialize on a constrained extension.
    private static func coldLoad(portuguese: Data, english: Data) async -> KeyboardLexicon {
        #if os(iOS)
        // As in KeyboardLaunchWork, zero means the platform reports no budget.
        let available = os_proc_available_memory()
        if available > 0 && available < 64 * 1_048_576 {
            return KeyboardLexicon(portuguese: portuguese, english: english)
        }
        #endif
        async let pt = RankedWords(portuguese)
        let en = RankedWords(english)
        return await KeyboardLexicon(portuguese: pt, english: en)
    }

    private static func hashes(_ portuguese: Set<String>, _ english: Set<String>) -> [UInt64] {
        var hashes = Set<UInt64>()
        for w in portuguese { hashes.insert(fnv64(w)) }
        for w in english { hashes.insert(fnv64(w)) }
        return hashes.sorted()
    }

    @inline(__always)
    private static func fnv64(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        return h
    }

    /// Spatial beam candidates for touch decoding: offered words only (never vulgar or `?`-marked
    /// words), filtered by `allowsSuggestion`, with each language's rank handicap applied just as
    /// `Ranking` does for classic candidates. Sorted by unigram rank; the decoder scores channel cost.
    func touchBeamCandidates(taps: [CGPoint], token: String, ranking: Ranking, centers: [Character: CGPoint],
                             parameters: TouchBeamParameters) -> (literalSpatial: Double, matches: [TouchBeamMatch]) {
        var literalSpatial = 0.0
        var matches: [TouchBeamMatch] = []
        var seen = Set<String>()
        for language in Self.languages(first: ranking.first) {
            let decoded = TouchBeamDecoder.decode(index: words(in: language).beamIndex, typedLower: token.lowercased(),
                                                  taps: taps, centers: centers, parameters: parameters, limit: 12)
            if matches.isEmpty { literalSpatial = decoded.literalSpatial }
            let handicap = ranking.handicap(of: language)
            for m in decoded.matches where allowsSuggestion(m.word) {
                guard seen.insert(m.word.lowercased()).inserted else { continue }
                matches.append(TouchBeamMatch(word: m.word, rank: m.rank + handicap, spatialCost: m.spatialCost,
                                              changedPeakCost: m.changedPeakCost))
            }
        }
        return (literalSpatial, matches)
    }

    /// Both exclusion lists must be available before any external source can offer a word.
    public var isReady: Bool { !portuguese.hidden.isEmpty && !english.hidden.isEmpty }

    /// Rejects vulgar words and words explicitly marked unoffered (`?`) unless offered in `language`.
    /// User vocabulary and replacement rules still use `allowsSuggestion(_:)`.
    func allowsSystemSuggestion(_ text: String, in language: SupportedLanguage) -> Bool {
        guard allowsSuggestion(text) else { return false }
        let other: SupportedLanguage = language == .en ? .pt : .en
        func allowsSingle(_ part: Substring) -> Bool {
            guard let keys = TypingDistance.keys(part) else { return true }
            if let match = words(in: language).match(keys, anyAccent: false) { return match.isOffered }
            if let match = words(in: other).match(keys, anyAccent: false), !match.isOffered { return false }
            return true
        }
        if !text.isEmpty, text.utf8.allSatisfy({ ($0 >= 97 && $0 <= 122) || ($0 >= 65 && $0 <= 90) }) {
            return allowsSingle(text[...])
        }
        return text.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).allSatisfy(allowsSingle)
    }

    public func allowsSuggestion(_ text: String) -> Bool {
        guard isReady else { return false }
        func hidden(_ word: String) -> Bool {
            // Swift Set<String> compares canonically (NFC/NFD). Only use byte-hash prefilter for pure ASCII keys.
            guard word.utf8.allSatisfy({ $0 < 0x80 }) else {
                return portuguese.hidden.contains(word) || english.hidden.contains(word)
            }
            // Fast 64-bit hash binary search over sorted hashes; exact Set lookup only on a hash hit.
            let h = Self.fnv64(word)
            let arr = hiddenHashes
            var lo = 0, hi = arr.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if arr[mid] < h { lo = mid + 1 } else { hi = mid }
            }
            if lo < arr.count, arr[lo] == h {
                return portuguese.hidden.contains(word) || english.hidden.contains(word)
            }
            return false
        }
        // Fast path for a single ASCII-letter word (the usual candidate from the bundled lists):
        // no `split` array allocation and no Unicode binary-property lookup per character.
        var allAsciiLetters = !text.isEmpty, hasUpper = false, lastByte: UInt8 = 0, secondLastByte: UInt8 = 0
        for b in text.utf8 {
            if b >= 97 && b <= 122 {
                secondLastByte = lastByte; lastByte = b
                continue
            }
            if b >= 65 && b <= 90 {
                hasUpper = true
                secondLastByte = lastByte; lastByte = b
                continue
            }
            allAsciiLetters = false
            break
        }
        if allAsciiLetters {
            let word = hasUpper ? text.lowercased() : text
            if hidden(word) { return false }
            if (lastByte | 0x20) == UInt8(ascii: "s"), !((secondLastByte | 0x20) == UInt8(ascii: "s") && text.count >= 2) {
                return !hidden(String(word.dropLast()))
            }
            return true
        }
        return text.split(whereSeparator: { !$0.isLetter }).allSatisfy { part in
            let word = part.lowercased()
            // “Assess” is no plural.
            return !hidden(word) && (!word.hasSuffix("s") || word.hasSuffix("ss") || !hidden(String(word.dropLast())))
        }
    }

    /// Visits offered words starting with letters in `startOrder` in ascending octave order, allowing
    /// the caller to prune entire lines whose minimum possible score cannot beat its current threshold.
    func visitWords(startOrder: [Int], ranking: Ranking,
                    shouldVisitLine: (Float, Int, Int) -> Bool,
                    _ visit: (UnsafeRawBufferPointer, Float, Int, () -> Float) -> Void) {
        for language in Self.languages(first: ranking.first) {
            let handicap = ranking.handicap(of: language), words = words(in: language)
            words.scanOffered(letters: startOrder, shouldVisitLine: { octave, letter in
                shouldVisitLine(handicap, octave, letter)
            }) { bytes, line, index, letter in
                visit(bytes, handicap, letter) { line.rank(of: index) }
            }
        }
    }

    /// The keyboard types in two languages. Portuguese goes first unless the user chose English.
    static func languages(first: SupportedLanguage) -> [SupportedLanguage] {
        first == .en ? [.en, .pt] : [.pt, .en]
    }

    /// The last two words outweigh the configured language when they clearly belong to one of the two.
    func ranking(after text: Substring, primary: SupportedLanguage) -> Ranking {
        let tail = text.suffix(48)
        var lastTwo: [String] = []
        if tail.utf8.allSatisfy({ $0 < 0x80 }) {
            // Backward byte scan over ASCII suffix for up to two letter/apostrophe runs (no split array).
            let u = tail.utf8
            var idx = u.endIndex
            while idx > u.startIndex, lastTwo.count < 2 {
                // Skip separator bytes first so `idx` strictly decreases on every outer iteration.
                while idx > u.startIndex {
                    let p = u.index(before: idx)
                    let b = u[p]
                    if (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || b == 39 { break }
                    idx = p
                }
                let end = idx
                while idx > u.startIndex {
                    let p = u.index(before: idx)
                    let b = u[p]
                    if !((b >= 97 && b <= 122) || (b >= 65 && b <= 90) || b == 39) { break }
                    idx = p
                }
                if end > idx {
                    // String.UTF8View indices are String.Index positions of `tail`; slice directly via utf8 indices.
                    lastTwo.append(String(decoding: u[idx..<end], as: UTF8.self))
                }
            }
        } else {
            lastTwo = tail.split { !$0.isLetter && $0 != "'" && $0 != "’" }.suffix(2).reversed().map(String.init)
        }
        var lead: Float = 0
        for w in lastTwo {
            if let keys = TypingDistance.keys(w) {
                lead += english.rank(of: keys, anyAccent: true) - portuguese.rank(of: keys, anyAccent: true)
            }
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

    /// Whether the exact spelling (with or without accents) exists in the Portuguese list.
    func portugueseExactExists(_ word: String) -> Bool {
        TypingDistance.keys(word).flatMap { portuguese.match($0, anyAccent: false) } != nil
    }

    /// When a bare spelling is absent from Portuguese but exists only in accented form, returns the
    /// offered accented candidate together with the bare word's English rank (or `.unlisted`).
    func portugueseAccentRestore(for word: String) -> (match: RankedWords.Match, englishRank: Float)? {
        guard let keys = TypingDistance.keys(word), !keys.isEmpty else { return nil }
        guard portuguese.match(keys, anyAccent: false) == nil else { return nil }
        guard let accented = portuguese.match(keys, anyAccent: true),
              accented.isOffered, !accented.isVulgar, allowsSuggestion(accented.word),
              accented.word.lowercased() != word.lowercased() else { return nil }
        let englishRank = english.rank(of: keys, anyAccent: false)
        return (accented, englishRank)
    }

    /// How the lists write a word: “iPhone” for “iphone”, “sla” for “Sla”, “Apple” for “apple”.
    /// `isWord` tells whether it is right in lowercase too.
    func spelling(of word: String) -> (match: RankedWords.Match?, isWord: Bool) {
        guard let keys = TypingDistance.keys(word) else { return (nil, false) }
        let ma = portuguese.match(keys)
        let mb = english.match(keys)
        let a = ma.flatMap { $0.isOffered ? $0 : nil }
        let b = mb.flatMap { $0.isOffered ? $0 : nil }
        func isName(_ m: RankedWords.Match) -> Bool {
            let u = m.word.utf8
            if u.allSatisfy({ $0 < 0x80 }) {
                for byte in u where byte >= 65 && byte <= 90 { return true }
                return false
            }
            return m.word != m.word.lowercased()
        }
        let chosen: RankedWords.Match?
        if let a, a.isReviewed { chosen = a }
        else if let b, b.isReviewed { chosen = b }
        else if let a, isName(a) { chosen = a }
        else if let b, isName(b) { chosen = b }
        else { chosen = nil }
        var isWord = false
        if let a, !isName(a) { isWord = true }
        if let b, !isName(b) { isWord = true }
        return (chosen, isWord)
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
    static let vulgar = 15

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
    let beamIndex: WordBeamIndex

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
        self.beamIndex = WordBeamIndex(lines: self.lines)
    }

    /// A line is saved as five numbers. Its words are a place in `source`, the list it came from.
    fileprivate func write(to file: inout KeyboardIndexFile.Writer, source: Data) {
        var table: [UInt32] = []
        for letter in lines.keys.sorted() {
            for line in lines[letter] ?? [] {
                table += [UInt32(letter), UInt32(line.octave) | (line.isReviewed ? 0x100 : 0) | (line.isOffered ? 0x200 : 0),
                          line.spacing.bitPattern, UInt32(line.words.startIndex - source.startIndex), UInt32(line.words.count)]
            }
        }
        table.withUnsafeBufferPointer { file.append($0) }
        Array(hidden.sorted().joined(separator: "\n").utf8).withUnsafeBufferPointer { file.append($0) }
        beamIndex.write(to: &file)
    }

    fileprivate init?(_ file: inout KeyboardIndexFile.Reader, source: Data) {
        guard let table: IndexColumn<UInt32> = file.column(), table.count % 5 == 0,
              let excluded: IndexColumn<UInt8> = file.column() else { return nil }
        var lines: [UInt8: [Line]] = [:]
        for at in stride(from: 0, to: table.count, by: 5) {
            let shape = table[at + 1], start = Int(table[at + 3]), length = Int(table[at + 4])
            guard table[at] <= UInt8.max, start <= source.count, length <= source.count - start else { return nil }
            let from = source.startIndex + start
            var line = Line(octave: Int(shape & 0xFF), isReviewed: shape & 0x100 != 0, isOffered: shape & 0x200 != 0,
                            words: source[from..<from + length])
            line.spacing = Float(bitPattern: table[at + 2])
            lines[UInt8(table[at]), default: []].append(line)
        }
        guard let beamIndex = WordBeamIndex(&file) else { return nil }
        self.lines = lines
        self.hidden = excluded.withUnsafeBufferPointer { bytes in
            Set(bytes.split(separator: UInt8(ascii: "\n")).map { String(decoding: $0, as: UTF8.self) })
        }
        self.beamIndex = beamIndex
    }

    func completions(for typed: [UInt8], limit: Int) -> [Match] {
        guard limit > 0, !typed.isEmpty else { return [] }
        guard let range = beamIndex.triePrefixRange(of: typed), range.0 < range.1 else { return [] }
        let lo = range.0, hi = range.1
        if hi - lo <= 256 {
            // First `limit` offered matches in exact `scan` visit order (`scanRank`).
            var best: [(order: UInt32, entry: Int)] = []
            for w in lo..<hi where beamIndex.isOffered(w) && beamIndex.hasPrefix(w, of: typed) {
                let sr = beamIndex.scanRankOf(w)
                if best.count < limit || sr < best[best.count - 1].order {
                    var pos = 0
                    while pos < best.count, best[pos].order < sr { pos += 1 }
                    if pos < limit {
                        best.insert((sr, w), at: pos)
                        if best.count > limit { best.removeLast() }
                    }
                }
            }
            return best.map { item in
                let m = beamIndex.matchInfo(item.entry)
                return Match(word: m.word, rank: m.rank, isReviewed: m.isReviewed, isOffered: true)
            }
        }
        // Short common prefix with many matches: linear scan stops after `limit` words.
        var found: [Match] = []
        scan(typed[0], onlyOffered: true) { bytes, line, index in
            if Self.length(of: typed, in: bytes, anyAccent: true) != nil { found.append(line.match(bytes, index)) }
            return found.count < limit
        }
        return found
    }

    func neighbors(of typed: [UInt8], allowPortugueseDerivations: Bool = true) -> [Match] {
        // Exact edit-1 words from the indexed automaton, then wrong-start variants reusing one mutable buffer.
        var result = beamIndex.oneSlipNeighbors(of: typed)
        guard typed.count > 2 else { return result }
        var alt = typed
        alt.swapAt(0, 1)
        if let m = match(alt, anyAccent: true) { result.append(m) }
        alt.swapAt(0, 1)
        for nb in TypingDistance.neighbors(of: typed[0]) {
            alt[0] = nb
            if let m = match(alt, anyAccent: true) { result.append(m) }
        }
        if let d = derived(typed, allowPortuguese: allowPortugueseDerivations) { result.append(d) }
        return result
    }

    /// Endings of diminutives and of nouns such as “cacheador”, and what the word they come from has instead.
    private static let endings = [("quinh", ["co", "ca"]), ("guinh", ["go", "ga"]), ("zinh", [""]), ("inh", ["o", "a", "e"]), ("dor", ["r", "do"])]

    /// iOS rejects many plurals and diminutives, such as “iPhones” and “levinho”, so a listed word vouches for them.
    /// They rank below every listed word. “Frances” is still “francês” and not several times “France”.
    func derived(_ typed: [UInt8], allowPortuguese: Bool = true) -> Match? {
        let isPlural = typed.last == UInt8(ascii: "s")
        var stem = Array(isPlural ? typed.dropLast() : typed[...])
        // “Viagem”, “sinal” and “voz” change their ending. Shorter stems are too often slips, except in “USBs”.
        if isPlural, stem.count > 2, let ending = stem.last, !"lmsxz".utf8.contains(ending),
           let word = match(stem, anyAccent: true), stem.count > 3 || word.isReviewed {
            return Match(word: word.word + "s", rank: Self.unlisted, isReviewed: word.isReviewed, isOffered: word.isOffered)
        }
        guard allowPortuguese else { return nil }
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
        beamIndex.match(word, anyAccent: anyAccent)
    }

    /// Visits offered words across `letters` in ascending octave order so common words tighten the
    /// caller's pruning bound before high-octave rare words are scanned.
    @inline(__always)
    func scanOffered(letters: [Int], shouldVisitLine: (Int, Int) -> Bool,
                     _ visit: (UnsafeRawBufferPointer, Line, Int, Int) -> Void) {
        for octave in 0..<Self.vulgar {
            for letter in letters {
                guard shouldVisitLine(octave, letter),
                      let bucket = lines[UInt8(letter) + 97] else { continue }
                for line in bucket where line.octave == octave && line.isOffered {
                    line.words.withUnsafeBytes { bytes in
                        let total = bytes.count
                        var start = 0, index = 0
                        while start < total {
                            var end = start
                            while end < total, bytes[end] != UInt8(ascii: " ") { end += 1 }
                            visit(UnsafeRawBufferPointer(rebasing: bytes[start..<end]), line, index, letter)
                            start = end + 1
                            index += 1
                        }
                    }
                }
            }
        }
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
    static func letter(in word: UnsafeRawBufferPointer, at index: inout Int) -> UInt8? {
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


/// Sparse counts from independent example phrases. Invalid input disables the experiment.
struct CompletionPairs: Sendable {
    static let shared = CompletionPairs(KeyboardCompletionPairs.data)

    struct Pair: Sendable {
        let language: SupportedLanguage
        let left: String
        let right: String
        let count: Int
    }
    private let rows: [String: [Pair]]
    private let joined: [String: [Pair]]

    init?(_ data: String) {
        var rows: [String: [Pair]] = [:]
        var joined: [String: [Pair]] = [:]
        for line in data.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count == 4, parts[0] == "pt" || parts[0] == "en",
                  parts[1...2].allSatisfy({ $0.allSatisfy(\.isLowercase) && $0.count <= 24 }),
                  let count = Int(parts[3]), (3...255).contains(count) else { return nil }
            let pair = Pair(language: parts[0] == "pt" ? .pt : .en, left: String(parts[1]),
                            right: String(parts[2]), count: count)
            rows[pair.left, default: []].append(pair)
            joined[pair.left + pair.right, default: []].append(pair)
        }
        guard !rows.isEmpty else { return nil }
        self.rows = rows
        self.joined = joined
    }

    func completion(after previous: String, prefix: String, ranking: KeyboardLexicon.Ranking) -> Pair? {
        guard let row = rows[previous] else { return nil }
        let matches = row.filter { $0.right.hasPrefix(prefix) && $0.right != prefix }
        guard let best = matches.max(by: { $0.count < $1.count }),
              matches.filter({ $0.count * 2 > best.count }).count == 1,
              !ranking.isClear || best.language == ranking.first,
              ranking.offersOrdinary(previous, in: best.language) else { return nil }
        return best
    }

    func split(_ token: String, ranking: KeyboardLexicon.Ranking) -> Pair? {
        guard let options = joined[token], options.count == 1, let pair = options.first,
              min(pair.left.count, pair.right.count) >= 2,
              !ranking.isClear || ranking.first == pair.language,
              ranking.offersOrdinary(pair.left, in: pair.language),
              ranking.offersOrdinary(pair.right, in: pair.language) else { return nil }
        return pair
    }
}

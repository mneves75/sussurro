import CoreGraphics
import Foundation

/// Turns the path of a finger into the words it most likely spells.
///
/// Every listed word is compared with the straight line through its keys. A quick pass keeps the closest hundred and a
/// careful one ranks them. People cut corners, overshoot and miss keys, so no single distance rejects a word.
/// The weights were fitted on recorded swipes. `Scripts/keyboard-replay/swipes.py` checks them on other people.
public struct KeyboardGlideDecoder: Sendable {
    typealias Point = SIMD2<Float>

    private static let samples = 32
    private static let poolSize = 100
    /// What each halving of a word's use costs, next to distances of about one key.
    private static let rarity: Float = 0.6
    /// What each halving costs that the word owes to its language alone.
    private static let otherLanguage: Float = 1.2
    /// The user's own words rank like the two thousandth word of a list.
    private static let personalRank: Float = 11

    public enum LanguagePolicy: Sendable {
        case fixed
        /// Replay only until a second, Portuguese cohort confirms the trade-off.
        case geometry
    }

    private let languagePolicy: LanguagePolicy

    public init(languagePolicy: LanguagePolicy = .fixed) {
        self.languagePolicy = languagePolicy
    }

    /// Up to three words, likeliest first. `context` is the text before the cursor, whose language counts.
    public func words(along path: [CGPoint], centers: [Character: CGPoint], lexicon: KeyboardLexicon, after context: String = "",
                      primary: SupportedLanguage, personal: [String] = []) -> [String] {
        guard lexicon.isReady, path.count > 1, let keys = Keys(centers) else { return [] }
        let stroke = path.map(keys.place)
        var search = Search(trace: Self.resample(stroke, Self.samples), keys: keys)
        let ranking = lexicon.ranking(after: context[...], primary: primary)
        lexicon.visitWords(startingWith: search.starts, ranking: ranking) { bytes, handicap, rank in
            search.consider(prior: Self.otherLanguage * handicap, rank: rank,
                            spell: { RankedWords.spell(bytes, into: &$0) }, word: { String(decoding: bytes, as: UTF8.self) })
        }
        for word in personal {
            guard let letters = TypingDistance.keys(word), !letters.contains(UInt8(ascii: " ")) else { continue }
            search.consider(prior: 0, rank: { Self.personalRank }, spell: { $0 += letters }, word: { word })
        }
        let detail = Self.resample(stroke, Self.samples * 2)
        let shape = Self.normalized(search.trace)
        let scored = search.pool.map { candidate in
            let letters = candidate.letters.map { keys.centers[Int($0)] }
            let distance = Self.distance(search.trace, shape, detail, letters)
            return (candidate: candidate, distance: distance)
        }
        let useGeometry = languagePolicy == .geometry && !ranking.isClear
        let best = useGeometry ? scored.lazy.filter { $0.candidate.penalty == 0 }.map(\.distance).min() : nil
        // Change only the final ordering. The quick pass sees exactly the same candidates and costs.
        let ranked = scored.map { candidate, distance in
            var cost = candidate.prior + distance
            if let best, candidate.penalty > 0, best - distance > candidate.penalty {
                cost -= candidate.penalty / 2
            }
            return (word: candidate.word, cost: cost)
        }.sorted { $0.cost < $1.cost }
        var words: [String] = []
        for (word, _) in ranked where words.count < 3 {
            let isRepeated = words.contains { $0.lowercased() == word.lowercased() }
            if !isRepeated, lexicon.allowsSuggestion(word) { words.append(word) }
        }
        return words
    }

    /// How far a stroke is from the straight lines between `letters`.
    private static func distance(_ trace: [Point], _ shapeTrace: [Point], _ detail: [Point], _ letters: [Point]) -> Float {
        let ideal = resample(letters, samples)
        // Corners come early or late, so each point may wait for the other path.
        let band = 5
        var last = [Float](repeating: .infinity, count: samples), row = last
        for i in 0..<samples {
            for j in 0..<samples { row[j] = .infinity }
            for j in max(0, i - band)...min(samples - 1, i + band) {
                var least = i == 0 && j == 0 ? 0 : last[j]
                if j > 0 { least = min(least, last[j - 1], row[j - 1]) }
                row[j] = least + squared(trace[i] - ideal[j])
            }
            swap(&last, &row)
        }
        let warped = last[samples - 1] / Float(samples)
        // The same word drawn too high, too wide or too small keeps its shape.
        let shape = zip(shapeTrace, normalized(ideal)).reduce(0) { $0 + squared($1.0 - $1.1) } / Float(samples)
        var missed: Float = 0
        for letter in letters.dropFirst().dropLast() {
            var closest = Float.infinity
            for point in detail {
                closest = min(closest, squared(point - letter))
                if closest <= missed { break }
            }
            missed = max(missed, closest)
        }
        let start = squared(trace[0] - letters[0]), end = squared(trace[samples - 1] - letters[letters.count - 1])
        return 12 * warped.squareRoot() + 3.5 * shape.squareRoot() + 2.5 * missed.squareRoot() + 5 * start.squareRoot() + 2 * end.squareRoot()
    }

    @inline(__always) private static func squared(_ vector: Point) -> Float { (vector * vector).sum() }

    /// The same path centered and in one size.
    private static func normalized(_ path: [Point]) -> [Point] {
        let center = path.reduce(.zero, +) / Float(path.count)
        let size = (path.reduce(0) { $0 + squared($1 - center) } / Float(path.count)).squareRoot()
        return path.map { ($0 - center) / max(size, 0.25) }
    }

    /// Points at equal distances along a path.
    static func resample(_ path: [Point], _ count: Int) -> [Point] {
        var walk = Walk(length: zip(path, path.dropFirst()).reduce(0) { $0 + squared($1.1 - $1.0).squareRoot() }, count: count)
        return (0..<count).map { walk.point($0, count: path.count) { path[$0] } }
    }

    /// Steps along the corners of a path.
    private struct Walk {
        let step: Float
        private var corner = 1
        private var start: Float = 0

        init(length: Float, count: Int) { step = length / Float(count - 1) }

        @inline(__always) mutating func point(_ index: Int, count: Int, corners: (Int) -> Point) -> Point {
            let target = step * Float(index)
            while true {
                let from = corners(corner - 1), line = corners(corner) - from
                let length = squared(line).squareRoot()
                if target > start + length, corner < count - 1 {
                    start += length
                    corner += 1
                    continue
                }
                return length > 0 ? from + line * min(1, (target - start) / length) : from
            }
        }
    }

    /// The letters of a keyboard, stretched to the proportions of the phone that the weights were fitted on.
    private struct Keys {
        let centers: [Point]
        /// Between every two letters.
        let distances: [Float]
        private let scale: Point

        init?(_ centers: [Character: CGPoint]) {
            guard let q = centers["q"], let w = centers["w"], let a = centers["a"], w.x > q.x, a.y > q.y else { return nil }
            let scale = Point(0.88 / Float(w.x - q.x), 1.137 / Float(a.y - q.y))
            let points = "abcdefghijklmnopqrstuvwxyz".compactMap { centers[$0] }.map { Point(Float($0.x), Float($0.y)) * scale }
            guard points.count == 26 else { return nil }
            self.scale = scale
            self.centers = points
            distances = points.flatMap { from in points.map { squared($0 - from).squareRoot() } }
        }

        func place(_ point: CGPoint) -> Point { Point(Float(point.x), Float(point.y)) * scale }
    }

    /// The quick pass: mean distance at equal lengths along both paths, plus how rare the word is.
    private struct Search {
        struct Candidate {
            let word: String
            let letters: [UInt8]
            let penalty: Float
            let prior: Float
            let score: Float
        }

        let trace: [Point]
        private let keys: Keys
        /// Letters close enough to where the finger landed and lifted.
        let starts: [Bool]
        private let ends: [Bool]
        private(set) var pool: [Candidate] = []
        private var limit: Float = .infinity
        private var spelled: [UInt8] = []

        init(trace: [Point], keys: Keys) {
            self.trace = trace
            self.keys = keys
            starts = keys.centers.map { squared($0 - trace[0]) < 2.2 * 2.2 }
            ends = keys.centers.map { squared($0 - trace[trace.count - 1]) < 2.6 * 2.6 }
            pool.reserveCapacity(poolSize * 2)
            spelled.reserveCapacity(64)
        }

        /// No key has an accent. The finger rests on doubled letters and skips apostrophes and hyphens.
        @inline(__always) mutating func consider(prior: Float, rank: () -> Float, spell: (inout [UInt8]) -> Void, word: () -> String) {
            spelled.removeAll(keepingCapacity: true)
            spell(&spelled)
            var count = 0
            for index in spelled.indices {
                let letter = TypingDistance.plain(spelled[index])
                guard (97...122).contains(letter), count == 0 || spelled[count - 1] != letter - 97 else { continue }
                spelled[count] = letter - 97
                count += 1
            }
            guard count > 1, starts[Int(spelled[0])], ends[Int(spelled[count - 1])] else { return }
            var length: Float = 0
            for i in 1..<count { length += keys.distances[Int(spelled[i - 1]) * 26 + Int(spelled[i])] }
            let penalty = prior
            let prior = penalty + KeyboardGlideDecoder.rarity * rank()
            var walk = Walk(length: length, count: samples), sum: Float = 0
            for i in 0..<samples {
                sum += squared(trace[i] - walk.point(i, count: count) { keys.centers[Int(spelled[$0])] }).squareRoot()
                if i % 8 == 7, prior + sum * 11 / Float(samples) >= limit { return }
            }
            pool.append(Candidate(word: word(), letters: Array(spelled[..<count]), penalty: penalty,
                                  prior: prior, score: prior + sum * 11 / Float(samples)))
            if pool.count == poolSize * 2 { shrink() }
        }

        private mutating func shrink() {
            pool.sort { $0.score < $1.score }
            pool.removeLast(pool.count - poolSize)
            limit = pool[poolSize - 1].score
        }
    }
}

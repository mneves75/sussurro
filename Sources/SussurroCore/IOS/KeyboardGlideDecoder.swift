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
                      primary: SupportedLanguage, personal: [String] = [], passive: [String] = []) -> [String] {
        guard lexicon.isReady, path.count > 1, let keys = Keys(centers) else { return [] }
        let stroke = path.map(keys.place)
        var search = Search(trace: Self.resample(stroke, Self.samples), keys: keys)
        let ranking = lexicon.ranking(after: context[...], primary: primary)
        lexicon.visitWords(startOrder: search.startOrder, ranking: ranking,
                           shouldVisitLine: { handicap, octave, letter in
                               search.canBeatLimit(handicap: handicap, octave: octave, startLetter: letter)
                           }) { bytes, handicap, letter, rank in
            search.considerBytes(bytes, penalty: Self.otherLanguage * handicap, firstHint: letter, rank: rank)
        }
        func consider(_ word: String) {
            guard let letters = TypingDistance.keys(word), !letters.contains(UInt8(ascii: " ")) else { return }
            search.considerPersonal(letters: letters, word: word)
        }
        for word in personal where lexicon.allowsSuggestion(word) { consider(word) }
        for word in passive where lexicon.allowsSystemSuggestion(word, in: primary) { consider(word) }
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
        let ranked: [(word: String, cost: Float, order: Int)] = scored.map { candidate, distance in
            var cost = candidate.prior + distance
            if let best, candidate.penalty > 0, best - distance > candidate.penalty {
                cost -= candidate.penalty / 2
            }
            return (word: candidate.word, cost: cost, order: candidate.order)
        }.sorted { $0.cost != $1.cost ? $0.cost < $1.cost : $0.order < $1.order }
        var words: [String] = []
        for (word, _, _) in ranked where words.count < 3 {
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
        guard path.count > 1, count > 1 else { return Array(repeating: path.first ?? .zero, count: count) }
        var segLengths: [Float] = []
        segLengths.reserveCapacity(path.count - 1)
        var total: Float = 0
        for i in 1..<path.count {
            let len = squared(path[i] - path[i - 1]).squareRoot()
            segLengths.append(len)
            total += len
        }
        let step = total / Float(count - 1)
        var corner = 1
        var segStart: Float = 0
        var from = path[0]
        var line = path[1] - from
        var segLen = segLengths[0]
        var invSegLen: Float = segLen > 0 ? 1 / segLen : 0
        var result: [Point] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            let target = step * Float(i)
            while target > segStart + segLen, corner < path.count - 1 {
                segStart += segLen
                corner += 1
                from = path[corner - 1]
                line = path[corner] - from
                segLen = segLengths[corner - 1]
                invSegLen = segLen > 0 ? 1 / segLen : 0
            }
            result.append(segLen > 0 ? from + line * min(1, (target - segStart) * invSegLen) : from)
        }
        return result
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
    /// Maintains a bounded 100-element max-heap so `limit` tightens immediately on common words.
    private struct Search {
        struct Candidate {
            let word: String
            let letters: [UInt8]
            let penalty: Float
            let prior: Float
            let score: Float
            let order: Int
        }

        private static let scale: Float = 11 / Float(samples)
        private static let invScale: Float = Float(samples) / 11

        let trace: [Point]
        private let keys: Keys
        /// Letters close enough to where the finger landed and lifted.
        let starts: [Bool]
        /// Active starting letters ordered nearest-first so `limit` converges early.
        let startOrder: [Int]
        private let ends: [Bool]
        private let startDist: [Float]
        private let endDist: [Float]
        private let minEndDist: Float
        private(set) var pool: [Candidate] = []
        private var limit: Float = .infinity
        private var nextOrder = 0
        private var spelled: [UInt8] = []

        init(trace: [Point], keys: Keys) {
            self.trace = trace
            self.keys = keys
            let sDist = keys.centers.map { squared($0 - trace[0]).squareRoot() }
            let eDist = keys.centers.map { squared($0 - trace[trace.count - 1]).squareRoot() }
            self.startDist = sDist
            self.endDist = eDist
            self.starts = sDist.map { $0 < 2.2 }
            self.ends = eDist.map { $0 < 2.6 }
            self.startOrder = (0..<26).filter { sDist[$0] < 2.2 }.sorted { sDist[$0] < sDist[$1] }
            self.minEndDist = (0..<26).filter { eDist[$0] < 2.6 }.map { eDist[$0] }.min() ?? 0
            pool.reserveCapacity(poolSize)
            spelled.reserveCapacity(64)
        }

        @inline(__always)
        func canBeatLimit(handicap: Float, octave: Int, startLetter: Int) -> Bool {
            let minPrior = KeyboardGlideDecoder.otherLanguage * handicap + KeyboardGlideDecoder.rarity * Float(octave)
            return minPrior + (startDist[startLetter] + minEndDist) * Self.scale < limit
        }

        /// Fast path for lexicon UTF-8 bytes: checks end key and prior lower bound before decoding.
        @inline(__always)
        mutating func considerBytes(_ bytes: UnsafeRawBufferPointer, penalty: Float, firstHint: Int, rank: () -> Float) {
            let countBytes = bytes.count
            guard countBytes > 1 else { return }
            var tail = countBytes
            var lastIdx = -1
            while tail > 0 {
                let b = bytes[tail - 1]
                if b >= 97 && b <= 122 { lastIdx = Int(b - 97); break }
                if b >= 65 && b <= 90 { lastIdx = Int(b - 65); break }
                if b >= 0x80 && tail >= 2 && bytes[tail - 2] == 0xC3 {
                    let p = TypingDistance.plain((b &+ 0x40) | 0x20)
                    if p >= 97 && p <= 122 { lastIdx = Int(p - 97); break }
                    tail -= 2
                    continue
                }
                tail -= 1
            }
            guard lastIdx >= 0, ends[lastIdx] else { return }
            let prior = penalty + KeyboardGlideDecoder.rarity * rank()
            let endCost = endDist[lastIdx]
            if prior + (startDist[firstHint] + endCost) * Self.scale >= limit { return }

            spelled.removeAll(keepingCapacity: true)
            var pos = 0
            var prev: UInt8 = 255
            while pos < countBytes {
                let b = bytes[pos]
                pos += 1
                if b >= 97 && b <= 122 {
                    let idx = b - 97
                    if idx != prev { spelled.append(idx); prev = idx }
                } else if b >= 65 && b <= 90 {
                    let idx = b - 65
                    if idx != prev { spelled.append(idx); prev = idx }
                } else if b == 0xC3, pos < countBytes {
                    let p = TypingDistance.plain((bytes[pos] &+ 0x40) | 0x20)
                    pos += 1
                    if p >= 97 && p <= 122 {
                        let idx = p - 97
                        if idx != prev { spelled.append(idx); prev = idx }
                    }
                }
            }
            let count = spelled.count
            guard count > 1 else { return }
            let firstIdx = Int(spelled[0])
            guard starts[firstIdx] else { return }
            evaluateSpelled(count: count, penalty: penalty, prior: prior,
                            startCost: startDist[firstIdx], endCost: endDist[Int(spelled[count - 1])]) {
                String(decoding: bytes, as: UTF8.self)
            }
        }

        mutating func considerPersonal(letters: [UInt8], word: String) {
            spelled.removeAll(keepingCapacity: true)
            var prev: UInt8 = 255
            for b in letters {
                let p = TypingDistance.plain(b)
                guard p >= 97 && p <= 122 else { continue }
                let idx = p - 97
                if idx != prev { spelled.append(idx); prev = idx }
            }
            let count = spelled.count
            guard count > 1 else { return }
            let firstIdx = Int(spelled[0]), lastIdx = Int(spelled[count - 1])
            guard starts[firstIdx], ends[lastIdx] else { return }
            let prior = KeyboardGlideDecoder.rarity * KeyboardGlideDecoder.personalRank
            evaluateSpelled(count: count, penalty: 0, prior: prior,
                            startCost: startDist[firstIdx], endCost: endDist[lastIdx]) { word }
        }

        @inline(__always)
        private mutating func evaluateSpelled(count: Int, penalty: Float, prior: Float,
                                              startCost: Float, endCost: Float, word: () -> String) {
            let budget = (limit - prior) * Self.invScale
            var sum = startCost
            if sum + endCost >= budget { return }
            let dists = keys.distances
            let centers = keys.centers
            var length: Float = 0
            for i in 1..<count { length += dists[Int(spelled[i - 1]) * 26 + Int(spelled[i])] }
            let step = length / Float(samples - 1)
            var corner = 1
            var segStart: Float = 0
            var a = Int(spelled[0]), b = Int(spelled[1])
            var from = centers[a]
            var line = centers[b] - from
            var segLen = dists[a * 26 + b]
            var invSegLen: Float = segLen > 0 ? 1 / segLen : 0
            for i in 1..<(samples - 1) {
                let target = step * Float(i)
                while target > segStart + segLen, corner < count - 1 {
                    segStart += segLen
                    corner += 1
                    a = b
                    b = Int(spelled[corner])
                    from = centers[a]
                    line = centers[b] - from
                    segLen = dists[a * 26 + b]
                    invSegLen = segLen > 0 ? 1 / segLen : 0
                }
                let pt = segLen > 0 ? from + line * min(1, (target - segStart) * invSegLen) : from
                sum += squared(trace[i] - pt).squareRoot()
                if sum + endCost >= budget { return }
            }
            sum += endCost
            let score = prior + sum * Self.scale
            if score >= limit { return }
            let order = nextOrder
            nextOrder += 1
            insert(Candidate(word: word(), letters: Array(spelled[..<count]), penalty: penalty,
                             prior: prior, score: score, order: order))
        }

        @inline(__always)
        private static func isWorse(_ a: Candidate, than b: Candidate) -> Bool {
            a.score != b.score ? a.score > b.score : a.order > b.order
        }

        private mutating func insert(_ candidate: Candidate) {
            if pool.count < poolSize {
                pool.append(candidate)
                var i = pool.count - 1
                while i > 0 {
                    let p = (i - 1) >> 1
                    if !Self.isWorse(pool[i], than: pool[p]) { break }
                    pool.swapAt(p, i)
                    i = p
                }
                if pool.count == poolSize { limit = pool[0].score }
                return
            }
            pool[0] = candidate
            var i = 0
            let n = pool.count
            while true {
                let l = i * 2 + 1
                if l >= n { break }
                let r = l + 1
                let worse = (r < n && Self.isWorse(pool[r], than: pool[l])) ? r : l
                if !Self.isWorse(pool[worse], than: pool[i]) { break }
                pool.swapAt(i, worse)
                i = worse
            }
            limit = pool[0].score
        }
    }
}

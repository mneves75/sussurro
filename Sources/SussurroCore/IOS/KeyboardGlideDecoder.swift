import Foundation

/// Finds the listed words that best explain a finger's path over the current keys.
///
/// Every word that starts and ends near the ends of the path gets a cost, and the cheapest ones win. No distance rules a word
/// out, because real fingers cut corners and miss keys. `Scripts/glide-replay` measures the result on recorded strokes.
public struct KeyboardGlideDecoder: Sendable {
    /// Fitted by maximum likelihood on the tuning users of How We Swipe. Distances are squared and in keys.
    private enum Cost {
        static let across: CGFloat = 1.2
        static let down: CGFloat = 13.3
        static let start: CGFloat = 5.5
        static let end: CGFloat = 2.65
        static let octave: CGFloat = 0.51
        /// The less likely language counts as rarer, as in `KeyboardLexicon`.
        static let otherLanguage: CGFloat = 2 * octave
        /// A word this far behind the best one is not worth offering.
        static let hopeless: CGFloat = 8
    }
    /// How many keys around each end of the path may be the first or last letter.
    private static let nearby = 5

    private let portuguese: [String: Data]
    private let english: [String: Data]
    private let lexicon: KeyboardLexicon

    /// Each line of a list holds the words with one first and last letter: `ho 5 hello 9 hero`. A lone hexadecimal digit starts
    /// the words of that frequency octave.
    public init(portuguese: Data, english: Data, lexicon: KeyboardLexicon) {
        func buckets(_ list: Data) -> [String: Data] {
            var buckets: [String: Data] = [:]
            for line in list.split(separator: UInt8(ascii: "\n")) where line.count > 3 {
                buckets[String(decoding: line.prefix(2), as: UTF8.self)] = line.dropFirst(3)
            }
            return buckets
        }
        self.portuguese = buckets(portuguese)
        self.english = buckets(english)
        self.lexicon = lexicon
    }

    /// Up to three words, likeliest first, in their listed spelling.
    public func suggestions(path: [CGPoint], centers: [Character: CGPoint], language: SupportedLanguage) -> [String] {
        var traced = PathSamples(), ideal = PathSamples()
        guard lexicon.isReady, let grid = KeyGrid(centers), traced.resample(path.map(grid.nearestLetterArea)),
              let start = traced.points.first, let end = traced.points.last else { return [] }
        let lists = language == .en ? [english, portuguese] : [portuguese, english]
        let ends = grid.nearest(to: end, count: Self.nearby)
        var matches: [(cost: CGFloat, word: String)] = []
        var best = CGFloat.infinity
        var keys: [CGPoint] = []
        for first in grid.nearest(to: start, count: Self.nearby) {
            for last in ends {
                for (index, list) in lists.enumerated() {
                    guard let bucket = list[String([first.letter, last.letter])] else { continue }
                    let base = Cost.start * first.distance + Cost.end * last.distance + (index == 0 ? 0 : Cost.otherLanguage)
                    Self.scan(bucket) { bytes, octave in
                        let least = base + Cost.octave * CGFloat(octave)
                        // Only rarer words follow, so none of them can come close either.
                        guard least < best + Cost.hopeless else { return false }
                        guard grid.path(of: bytes, into: &keys), ideal.resample(keys) else { return true }
                        // Keys in one row can produce the same path (olá / olha). Rounding lets the list order decide.
                        let cost = ((least + Self.distance(traced.points, ideal.points)) * 10_000).rounded() / 10_000
                        guard cost < best + Cost.hopeless else { return true }
                        let word = String(decoding: bytes, as: UTF8.self)
                        guard lexicon.allowsSuggestion(word) else { return true }
                        best = min(best, cost)
                        matches.append((cost, word))
                        return true
                    }
                }
            }
        }
        var found: [String] = []
        for match in matches.sorted(by: { $0.cost < $1.cost }) where found.count < 3 && !found.contains(match.word) {
            found.append(match.word)
        }
        return found
    }

    /// Visits the words of a bucket, likeliest first, until `visit` returns false.
    private static func scan(_ bucket: Data, _ visit: (UnsafeRawBufferPointer, Int) -> Bool) {
        bucket.withUnsafeBytes { bytes in
            var octave = 0
            var start = 0
            while start < bytes.count {
                var end = start
                while end < bytes.count, bytes[end] != UInt8(ascii: " ") { end += 1 }
                if end - start == 1 {
                    octave = Character(UnicodeScalar(bytes[start])).hexDigitValue ?? octave
                } else if !visit(UnsafeRawBufferPointer(rebasing: bytes[start..<end]), octave) {
                    return
                }
                start = end + 1
            }
        }
    }

    /// The mean squared distance between two paths. A stroke strays along a row far more than across rows.
    private static func distance(_ trace: [CGPoint], _ ideal: [CGPoint]) -> CGFloat {
        var across: CGFloat = 0
        var down: CGFloat = 0
        for index in trace.indices {
            let x = trace[index].x - ideal[index].x
            let y = trace[index].y - ideal[index].y
            across += x * x
            down += y * y
        }
        return (Cost.across * across + Cost.down * down) / CGFloat(trace.count)
    }
}

/// Points at equal distances along a path, independent of typing speed. The buffers serve every word of one decode.
private struct PathSamples {
    private(set) var points = [CGPoint](repeating: .zero, count: 32)
    private var vertices: [CGPoint] = []
    private var distances: [CGFloat] = []

    /// Returns false when the path does not move.
    mutating func resample(_ path: [CGPoint]) -> Bool {
        guard var previous = path.first else { return false }
        vertices.removeAll(keepingCapacity: true)
        distances.removeAll(keepingCapacity: true)
        vertices.append(previous)
        distances.append(0)
        var total: CGFloat = 0
        for point in path.dropFirst() {
            let step = hypot(point.x - previous.x, point.y - previous.y)
            guard step.isFinite else { return false }
            // Ignore stationary jitter and repeated letters.
            if step < 0.08 { continue }
            total += step
            vertices.append(point)
            distances.append(total)
            previous = point
        }
        guard total > 0 else { return false }
        var next = 1
        for index in points.indices {
            let target = total * CGFloat(index) / CGFloat(points.count - 1)
            while next + 1 < distances.count, distances[next] < target { next += 1 }
            let fraction = (target - distances[next - 1]) / (distances[next] - distances[next - 1])
            let (a, b) = (vertices[next - 1], vertices[next])
            points[index] = CGPoint(x: a.x + fraction * (b.x - a.x), y: a.y + fraction * (b.y - a.y))
        }
        return true
    }
}

/// Key positions in units of one column and one row, so a wide iPad key and a narrow floating one cost the same.
private struct KeyGrid {
    private let origin: CGPoint
    private let column: CGFloat
    private let row: CGFloat
    private var keys: [CGPoint?]

    init?(_ centers: [Character: CGPoint]) {
        guard let q = centers["q"], let w = centers["w"], let a = centers["a"], w.x > q.x, a.y > q.y else { return nil }
        (origin, column, row) = (q, w.x - q.x, a.y - q.y)
        keys = Array(repeating: nil, count: 26)
        for (letter, center) in centers {
            guard let ascii = letter.asciiValue, (97...122).contains(ascii) else { continue }
            keys[Int(ascii) - 97] = position(center)
        }
    }

    func position(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - origin.x) / column, y: (point.y - origin.y) / row)
    }

    /// Below, above and beside the letters there is nothing to choose, so a path there runs along their edge.
    func nearestLetterArea(_ point: CGPoint) -> CGPoint {
        let position = position(point)
        return CGPoint(x: min(max(position.x, -0.5), 9.5), y: min(max(position.y, -0.5), 2.5))
    }

    /// The closest letters and their squared distances.
    func nearest(to point: CGPoint, count: Int) -> [(letter: Character, distance: CGFloat)] {
        let letters = keys.indices.compactMap { index in
            keys[index].map { key in
                (letter: Character(UnicodeScalar(UInt8(index + 97))),
                 distance: (key.x - point.x) * (key.x - point.x) + (key.y - point.y) * (key.y - point.y))
            }
        }
        return Array(letters.sorted { $0.distance < $1.distance }.prefix(count))
    }

    /// Collects the keys a listed word passes. Returns false when one is missing from this layout.
    func path(of word: UnsafeRawBufferPointer, into points: inout [CGPoint]) -> Bool {
        points.removeAll(keepingCapacity: true)
        var index = 0
        while let letter = RankedWords.letter(in: word, at: &index) {
            let plain = TypingDistance.plain(letter)
            guard (97...122).contains(plain), let key = keys[Int(plain) - 97] else { return false }
            points.append(key)
        }
        return true
    }
}

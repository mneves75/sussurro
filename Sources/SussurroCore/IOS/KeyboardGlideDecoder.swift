import Foundation

/// Matches a finger trace to words using the current keyboard's key positions.
public struct KeyboardGlideDecoder: Sendable {
    public init() {}

    /// Candidates are in preference order. Return their original spelling, including accents.
    public func suggestions(path: [CGPoint], centers: [Character: CGPoint], candidates: [String]) -> [String] {
        var ignored: [String: Int]?
        return rank(path: path, centers: centers, candidates: candidates, rejections: &ignored)
    }

    /// Diagnostics only: counts each candidate's first failing guard without changing the ranking.
    public func rejections(path: [CGPoint], centers: [Character: CGPoint], candidates: [String]) -> [String: Int] {
        var counts: [String: Int]? = [:]
        _ = rank(path: path, centers: centers, candidates: candidates, rejections: &counts)
        return counts ?? [:]
    }

    private func rank(path: [CGPoint], centers: [Character: CGPoint], candidates: [String],
                      rejections: inout [String: Int]?) -> [String] {
        guard (3...1024).contains(path.count), !candidates.isEmpty,
              let q = centers["q"], let w = centers["w"] else { rejections?["input", default: 0] += 1; return [] }
        let pitch = hypot(w.x - q.x, w.y - q.y)
        guard pitch.isFinite, pitch > 0, let trace = Trace(path, pitch: pitch) else {
            rejections?["traceLength", default: 0] += 1
            return []
        }

        var matches: [(word: String, score: CGFloat)] = []
        var seen = Set<String>()
        for word in candidates {
            guard word.utf8.count <= 64 else { continue }
            let spelling = word.lowercased()
            let keys = spelling.utf8.allSatisfy { $0 < 128 }
                ? spelling
                : spelling.folding(options: .diacriticInsensitive, locale: nil)
            guard let first = keys.first, let last = keys.last,
                  let start = centers[first], let end = centers[last] else { continue }
            guard trace.accepts(start, end, pitch: pitch) else { rejections?["endpoint", default: 0] += 1; continue }
            guard seen.insert(spelling).inserted else { continue }
            let points = keys.compactMap { centers[$0] }
            guard points.count == keys.count, let ideal = Trace(points, pitch: pitch) else { continue }
            guard let score = trace.score(against: ideal, pitch: pitch, reject: { rejections?[$0, default: 0] += 1 })
            else { continue }
            // Collinear keys can produce identical paths (olá / olha). Quantize tiny
            // floating-point differences so the stable sort honors dictionary order.
            matches.append((word, (score * 10_000).rounded()))
        }
        rejections?["scored", default: 0] += matches.count
        return matches.sorted { $0.score < $1.score }.prefix(3).map(\.word)
    }

    /// Equal distances along the path make sampling independent of typing speed.
    private struct Trace {
        let samples: [CGPoint]
        let length: CGFloat

        init?(_ points: [CGPoint], pitch: CGFloat) {
            guard var previous = points.first else { return nil }
            var vertices = [previous]
            var distances: [CGFloat] = [0]
            var total: CGFloat = 0
            for point in points.dropFirst() {
                let step = hypot(point.x - previous.x, point.y - previous.y)
                guard step.isFinite else { return nil }
                // Ignore stationary jitter and consecutive repeated letters.
                if step < pitch * 0.08 { continue }
                total += step
                vertices.append(point)
                distances.append(total)
                previous = point
            }
            guard total.isFinite, (1.25...80).contains(total / pitch) else { return nil }
            length = total
            let intervals = 31
            var next = 1
            var samples = [vertices[0]]
            for index in 1..<intervals {
                let target = total * (CGFloat(index) / CGFloat(intervals))
                while distances[next] < target { next += 1 }
                let start = distances[next - 1]
                let fraction = (target - start) / (distances[next] - start)
                let a = vertices[next - 1]
                let b = vertices[next]
                samples.append(CGPoint(x: a.x + fraction * (b.x - a.x), y: a.y + fraction * (b.y - a.y)))
            }
            samples.append(previous)
            self.samples = samples
        }

        func accepts(_ start: CGPoint, _ end: CGPoint, pitch: CGFloat) -> Bool {
            let first = samples[0]
            let last = samples[samples.count - 1]
            return hypot(first.x - start.x, first.y - start.y) <= pitch * 0.95
                && hypot(last.x - end.x, last.y - end.y) <= pitch * 0.95
        }

        func score(against ideal: Trace, pitch: CGFloat, reject: (String) -> Void) -> CGFloat? {
            let ratio = length / ideal.length
            guard (0.55...1.6).contains(ratio) else { reject("ratio"); return nil }
            var error: CGFloat = 0
            for (a, b) in zip(samples, ideal.samples) {
                let dx = (a.x - b.x) / pitch
                let dy = (a.y - b.y) / pitch
                let squared = dx * dx + dy * dy
                guard squared <= 4 else { reject("samplePeak"); return nil }
                error += squared
            }
            let meanSquared = error / CGFloat(samples.count)
            guard meanSquared < 0.64 else { reject("meanSquared"); return nil }
            return meanSquared + 0.25 * abs(1 - ratio)
        }
    }
}

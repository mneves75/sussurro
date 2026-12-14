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

        let endpointMaxDistSq = (pitch * 0.95) * (pitch * 0.95)
        let invPitchSq = 1.0 / (pitch * pitch)
        var matches: [(word: String, score: CGFloat)] = []
        var seen = Set<String>()
        seen.reserveCapacity(min(candidates.count, 512))

        var points: [CGPoint] = []
        points.reserveCapacity(64)
        var scratchVertices: [CGPoint] = []
        scratchVertices.reserveCapacity(64)
        var scratchDistances: [CGFloat] = []
        scratchDistances.reserveCapacity(64)
        var idealSamples = [CGPoint](repeating: .zero, count: 32)

        for word in candidates {
            guard word.utf8.count <= 64 else { continue }
            let spelling = word.lowercased()
            let keys = spelling.utf8.allSatisfy { $0 < 128 }
                ? spelling
                : spelling.folding(options: .diacriticInsensitive, locale: nil)
            guard let first = keys.first, let last = keys.last,
                  let start = centers[first], let end = centers[last] else { continue }
            guard trace.accepts(start, end, maxDistSq: endpointMaxDistSq) else {
                rejections?["endpoint", default: 0] += 1
                continue
            }
            guard seen.insert(spelling).inserted else { continue }

            points.removeAll(keepingCapacity: true)
            var validPoints = true
            for ch in keys {
                guard let pt = centers[ch] else { validPoints = false; break }
                points.append(pt)
            }
            guard validPoints,
                  let idealLength = Trace.resample(
                      points,
                      pitch: pitch,
                      vertices: &scratchVertices,
                      distances: &scratchDistances,
                      samples: &idealSamples
                  ) else { continue }
            guard let score = trace.score(
                againstSamples: idealSamples,
                idealLength: idealLength,
                invPitchSq: invPitchSq,
                reject: { rejections?[$0, default: 0] += 1 }
            ) else { continue }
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
            var vertices: [CGPoint] = []
            var distances: [CGFloat] = []
            var resampled = [CGPoint](repeating: .zero, count: 32)
            guard let total = Self.resample(
                points,
                pitch: pitch,
                vertices: &vertices,
                distances: &distances,
                samples: &resampled
            ) else { return nil }
            self.length = total
            self.samples = resampled
        }

        static func resample(
            _ points: [CGPoint],
            pitch: CGFloat,
            vertices: inout [CGPoint],
            distances: inout [CGFloat],
            samples: inout [CGPoint]
        ) -> CGFloat? {
            guard var previous = points.first else { return nil }
            vertices.removeAll(keepingCapacity: true)
            distances.removeAll(keepingCapacity: true)
            vertices.append(previous)
            distances.append(0)
            let jitterLimit = pitch * 0.08
            var total: CGFloat = 0
            for point in points.dropFirst() {
                let step = hypot(point.x - previous.x, point.y - previous.y)
                guard step.isFinite else { return nil }
                // Ignore stationary jitter and consecutive repeated letters.
                if step < jitterLimit { continue }
                total += step
                vertices.append(point)
                distances.append(total)
                previous = point
            }
            guard total.isFinite, (1.25...80).contains(total / pitch) else { return nil }

            let intervals = 31
            var next = 1
            samples[0] = vertices[0]
            for index in 1..<intervals {
                let target = total * (CGFloat(index) / CGFloat(intervals))
                while next + 1 < distances.count, distances[next] < target { next += 1 }
                let start = distances[next - 1]
                let fraction = (target - start) / (distances[next] - start)
                let a = vertices[next - 1]
                let b = vertices[next]
                samples[index] = CGPoint(x: a.x + fraction * (b.x - a.x), y: a.y + fraction * (b.y - a.y))
            }
            samples[intervals] = previous
            return total
        }

        @inline(__always)
        func accepts(_ start: CGPoint, _ end: CGPoint, maxDistSq: CGFloat) -> Bool {
            let first = samples[0]
            let last = samples[31]
            let dx0 = first.x - start.x
            let dy0 = first.y - start.y
            guard dx0 * dx0 + dy0 * dy0 <= maxDistSq else { return false }
            let dx1 = last.x - end.x
            let dy1 = last.y - end.y
            return dx1 * dx1 + dy1 * dy1 <= maxDistSq
        }

        func score(
            againstSamples idealSamples: [CGPoint],
            idealLength: CGFloat,
            invPitchSq: CGFloat,
            reject: (String) -> Void
        ) -> CGFloat? {
            let ratio = length / idealLength
            guard (0.55...1.6).contains(ratio) else { reject("ratio"); return nil }
            var error: CGFloat = 0
            let maxMeanSquaredError: CGFloat = 0.64 * 32.0
            for i in 0..<32 {
                let a = samples[i]
                let b = idealSamples[i]
                let dx = a.x - b.x
                let dy = a.y - b.y
                let squared = (dx * dx + dy * dy) * invPitchSq
                guard squared <= 4 else { reject("samplePeak"); return nil }
                error += squared
                guard error < maxMeanSquaredError else { reject("meanSquared"); return nil }
            }
            let meanSquared = error / 32.0
            return meanSquared + 0.25 * abs(1 - ratio)
        }
    }
}

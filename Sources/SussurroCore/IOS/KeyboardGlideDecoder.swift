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
    private static let quickScale: Float = 11.0 / 32.0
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
        let trace = Self.resample(stroke, Self.samples)
        let ranking = lexicon.ranking(after: context[...], primary: primary)

        var search = FastSearch(trace: trace, keys: keys)
        let langs = KeyboardLexicon.languages(first: ranking.first)
        for (langSlot, language) in langs.enumerated() {
            let penalty = Self.otherLanguage * ranking.handicap(of: language)
            let index = lexicon.beamIndex(for: language)
            search.scanIndexed(index: index, langSlot: UInt8(langSlot), penalty: penalty)
        }
        for (pIdx, word) in personal.enumerated() {
            guard let letters = TypingDistance.keys(word), !letters.contains(UInt8(ascii: " ")) else { continue }
            search.considerPersonal(letters: letters, personalIndex: pIdx)
        }

        let detail = Self.resample(stroke, Self.samples * 2)
        let shape = Self.normalized(trace)
        var scratch = FineScratch()
        let detailChunks = detail.count / 4 // 16 SIMD4 chunks covering 64 points
        var detailX4 = [SIMD4<Float>](repeating: .zero, count: detailChunks)
        var detailY4 = [SIMD4<Float>](repeating: .zero, count: detailChunks)
        for c in 0..<detailChunks {
            let b = c * 4
            detailX4[c] = SIMD4(detail[b].x, detail[b + 1].x, detail[b + 2].x, detail[b + 3].x)
            detailY4[c] = SIMD4(detail[b].y, detail[b + 1].y, detail[b + 2].y, detail[b + 3].y)
        }
        var shapeX = [Float](repeating: 0, count: Self.samples)
        var shapeY = [Float](repeating: 0, count: Self.samples)
        var traceX = [Float](repeating: 0, count: Self.samples)
        var traceY = [Float](repeating: 0, count: Self.samples)
        for i in 0..<Self.samples {
            shapeX[i] = shape[i].x; shapeY[i] = shape[i].y
            traceX[i] = trace[i].x; traceY[i] = trace[i].y
        }

        let indexes = langs.map { lexicon.beamIndex(for: $0) }
        var scored: [(candidate: FastSearch.Candidate, distance: Float)] = []
        scored.reserveCapacity(search.heap.count)
        // Cache fine geometric distance by (langSlot, pathIndex) so homographs sharing one collapsed path
        // (e.g. "voce" and "você") compute banded DTW only once.
        var cachedDist: [UInt64: Float] = [:]
        cachedDist.reserveCapacity(search.heap.count)

        for cand in search.heap {
            let dist: Float
            if cand.langSlot < 2 {
                let cacheKey = (UInt64(cand.langSlot) << 32) | UInt64(cand.pathIndex)
                if let hit = cachedDist[cacheKey] {
                    dist = hit
                } else {
                    let idx = indexes[Int(cand.langSlot)]
                    let d = idx.withGlideBuffers { _, pOff, pBytes, _, _, _, _ in
                        let ps = Int(pOff[Int(cand.pathIndex)])
                        let pe = Int(pOff[Int(cand.pathIndex) + 1])
                        return Self.distanceFast(
                            traceX: traceX, traceY: traceY, shapeX: shapeX, shapeY: shapeY,
                            detailX4: detailX4, detailY4: detailY4,
                            letters: pBytes.baseAddress! + ps, letterCount: pe - ps,
                            keys: keys, scratch: &scratch
                        )
                    }
                    cachedDist[cacheKey] = d
                    dist = d
                }
            } else {
                let pLetters = search.personalPaths[Int(cand.pathIndex)]
                dist = pLetters.withUnsafeBufferPointer { buf in
                    Self.distanceFast(
                        traceX: traceX, traceY: traceY, shapeX: shapeX, shapeY: shapeY,
                        detailX4: detailX4, detailY4: detailY4,
                        letters: buf.baseAddress!, letterCount: buf.count,
                        keys: keys, scratch: &scratch
                    )
                }
            }
            scored.append((cand, dist))
        }

        let useGeometry = languagePolicy == .geometry && !ranking.isClear
        var bestPrimaryDist: Float?
        if useGeometry {
            for item in scored where item.candidate.penalty == 0 {
                if bestPrimaryDist == nil || item.distance < bestPrimaryDist! {
                    bestPrimaryDist = item.distance
                }
            }
        }

        var ranked: [(index: Int, cost: Float)] = []
        ranked.reserveCapacity(scored.count)
        for (i, item) in scored.enumerated() {
            var cost = item.candidate.prior + item.distance
            if let best = bestPrimaryDist, item.candidate.penalty > 0, best - item.distance > item.candidate.penalty {
                cost -= item.candidate.penalty * 0.5
            }
            ranked.append((i, cost))
        }
        ranked.sort { $0.cost < $1.cost }

        var words: [String] = []
        words.reserveCapacity(3)
        for entry in ranked where words.count < 3 {
            let cand = scored[entry.index].candidate
            let word = cand.langSlot < 2
                ? indexes[Int(cand.langSlot)].exactString(Int(cand.wordIndex))
                : personal[Int(cand.wordIndex)]
            let lower = KeyboardAutocorrectEngine.fastLower(word)
            let isRepeated = words.contains { KeyboardAutocorrectEngine.fastLower($0) == lower }
            if !isRepeated, lexicon.allowsSuggestion(word) { words.append(word) }
        }
        return words
    }

    private struct FineScratch {
        var idealX = [Float](repeating: 0, count: 32)
        var idealY = [Float](repeating: 0, count: 32)
        var dtwLast = [Float](repeating: 0, count: 32)
        var dtwRow = [Float](repeating: 0, count: 32)
        var segLens = [Float](repeating: 0, count: 64)
        var letterX = [Float](repeating: 0, count: 64)
        var letterY = [Float](repeating: 0, count: 64)
    }

    /// Allocation-free fine scorer matching the exact banded DTW + normalized shape + missed interior + endpoints formula.
    private static func distanceFast(
        traceX: [Float], traceY: [Float],
        shapeX: [Float], shapeY: [Float],
        detailX4: [SIMD4<Float>], detailY4: [SIMD4<Float>],
        letters: UnsafePointer<UInt8>, letterCount: Int,
        keys: Keys,
        scratch: inout FineScratch
    ) -> Float {
        let n = letterCount
        let nSeg = n - 1
        if scratch.letterX.count < n {
            scratch.letterX = [Float](repeating: 0, count: n)
            scratch.letterY = [Float](repeating: 0, count: n)
            scratch.segLens = [Float](repeating: 0, count: n)
        }
        var totalLen: Float = 0
        for i in 0..<n {
            let p = keys.centers[Int(letters[i])]
            scratch.letterX[i] = p.x
            scratch.letterY[i] = p.y
        }
        for i in 0..<nSeg {
            let d = keys.pairGeom[Int(letters[i]) * 26 + Int(letters[i + 1])].x
            scratch.segLens[i] = d
            totalLen += d
        }

        // Resample the ideal polyline into 32 points using precomputed unit vectors (zero sqrt, zero division).
        let step = totalLen * (1.0 / Float(samples - 1))
        var seg = 0
        var segStart: Float = 0
        var g = keys.pairGeom[Int(letters[0]) * 26 + Int(letters[1])]
        var segLen = g.x
        var ax = scratch.letterX[0], ay = scratch.letterY[0]
        var ux = g.y, uy = g.z

        var meanX: Float = 0, meanY: Float = 0
        for i in 0..<samples {
            let target = step * Float(i)
            while target > segStart + segLen, seg + 1 < nSeg {
                segStart += segLen
                seg += 1
                g = keys.pairGeom[Int(letters[seg]) * 26 + Int(letters[seg + 1])]
                segLen = g.x
                ax = scratch.letterX[seg]
                ay = scratch.letterY[seg]
                ux = g.y
                uy = g.z
            }
            let along = min(segLen, max(0, target - segStart))
            let px = ax + ux * along
            let py = ay + uy * along
            scratch.idealX[i] = px
            scratch.idealY[i] = py
            meanX += px
            meanY += py
        }

        // Banded DTW (band = 5) over 32x32 without per-call heap allocations.
        let band = 5
        for j in 0..<samples { scratch.dtwLast[j] = .infinity }
        for i in 0..<samples {
            let lo = max(0, i - band)
            let hi = min(samples - 1, i + band)
            if lo > 0 { scratch.dtwRow[lo - 1] = .infinity }
            if hi + 1 < samples { scratch.dtwRow[hi + 1] = .infinity }
            let tx = traceX[i], ty = traceY[i]
            for j in lo...hi {
                var least: Float = (i == 0 && j == 0) ? 0 : scratch.dtwLast[j]
                if j > 0 {
                    let a = scratch.dtwLast[j - 1]
                    let b = scratch.dtwRow[j - 1]
                    if a < least { least = a }
                    if b < least { least = b }
                }
                let dx = tx - scratch.idealX[j]
                let dy = ty - scratch.idealY[j]
                scratch.dtwRow[j] = least + dx * dx + dy * dy
            }
            swap(&scratch.dtwLast, &scratch.dtwRow)
        }
        let warped = scratch.dtwLast[samples - 1] * (1.0 / Float(samples))

        // Normalized shape distance (zero allocation).
        let invSamples: Float = 1.0 / Float(samples)
        let cxMean = meanX * invSamples
        let cyMean = meanY * invSamples
        var varSum: Float = 0
        for i in 0..<samples {
            let dx = scratch.idealX[i] - cxMean
            let dy = scratch.idealY[i] - cyMean
            varSum += dx * dx + dy * dy
        }
        let invSize = 1.0 / max((varSum * invSamples).squareRoot(), 0.25)
        var shapeSum: Float = 0
        for i in 0..<samples {
            let nx = (scratch.idealX[i] - cxMean) * invSize
            let ny = (scratch.idealY[i] - cyMean) * invSize
            let dx = shapeX[i] - nx
            let dy = shapeY[i] - ny
            shapeSum += dx * dx + dy * dy
        }
        let shapeDist = shapeSum * invSamples

        // Worst missed interior letter using 4-wide NEON over 16 SIMD4 chunks (64 detail samples).
        var missed: Float = 0
        if n > 2 {
            let dChunks = detailX4.count
            for li in 1..<(n - 1) {
                let lx = SIMD4<Float>(repeating: scratch.letterX[li])
                let ly = SIMD4<Float>(repeating: scratch.letterY[li])
                var best4 = SIMD4<Float>(repeating: .infinity)
                var ci = 0
                while ci < dChunks {
                    let dx = detailX4[ci] - lx
                    let dy = detailY4[ci] - ly
                    let d2 = dx * dx + dy * dy
                    best4 = pointwiseMin(best4, d2)
                    if best4.min() <= missed { break }
                    ci += 1
                }
                let closest = best4.min()
                if closest > missed { missed = closest }
            }
        }

        let sdx = traceX[0] - scratch.letterX[0], sdy = traceY[0] - scratch.letterY[0]
        let edx = traceX[samples - 1] - scratch.letterX[n - 1], edy = traceY[samples - 1] - scratch.letterY[n - 1]
        let startSq = sdx * sdx + sdy * sdy
        let endSq = edx * edx + edy * edy
        return 12 * warped.squareRoot() + 3.5 * shapeDist.squareRoot() + 2.5 * missed.squareRoot() + 5 * startSq.squareRoot() + 2 * endSq.squareRoot()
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
        guard path.count >= 2, count >= 2 else { return path }
        let nSeg = path.count - 1
        var segLens = [Float](repeating: 0, count: nSeg)
        var totalLen: Float = 0
        for i in 0..<nSeg {
            let len = squared(path[i + 1] - path[i]).squareRoot()
            segLens[i] = len
            totalLen += len
        }
        let step = totalLen / Float(count - 1)
        var out = [Point](repeating: .zero, count: count)
        var seg = 0
        var start: Float = 0
        for i in 0..<count {
            let target = step * Float(i)
            while target > start + segLens[seg], seg + 1 < nSeg {
                start += segLens[seg]
                seg += 1
            }
            let len = segLens[seg]
            let from = path[seg]
            out[i] = len > 0 ? from + (path[seg + 1] - from) * min(1, (target - start) / len) : from
        }
        return out
    }

    /// The letters of a keyboard, stretched to the proportions of the phone that the weights were fitted on.
    private struct Keys {
        let centers: [Point]
        /// Packed `(dist, unitX, unitY, 0)` per `(i, j)` directed pair (10.8 KB, L1-resident):
        /// one 128-bit load supplies segment length and direction without float divisions.
        let pairGeom: [SIMD4<Float>]
        private let scale: Point

        init?(_ centers: [Character: CGPoint]) {
            guard let q = centers["q"], let w = centers["w"], let a = centers["a"], w.x > q.x, a.y > q.y else { return nil }
            let scale = Point(0.88 / Float(w.x - q.x), 1.137 / Float(a.y - q.y))
            var points: [Point] = []
            points.reserveCapacity(26)
            for ch in "abcdefghijklmnopqrstuvwxyz" {
                guard let c = centers[ch] else { return nil }
                points.append(Point(Float(c.x), Float(c.y)) * scale)
            }
            self.scale = scale
            self.centers = points
            var pg = [SIMD4<Float>](repeating: .zero, count: 676)
            for i in 0..<26 {
                let pi = points[i]
                for j in 0..<26 {
                    let diff = points[j] - pi
                    let d = (diff.x * diff.x + diff.y * diff.y).squareRoot()
                    if d > 0 {
                        let inv = 1.0 / d
                        pg[i * 26 + j] = SIMD4(d, diff.x * inv, diff.y * inv, 0)
                    }
                }
            }
            self.pairGeom = pg
        }

        func place(_ point: CGPoint) -> Point { Point(Float(point.x), Float(point.y)) * scale }
    }

    /// Indexed SIMD quick pass with an exact top-100 max-heap, rank-sorted `(first, last)` bucket pruning,
    /// sequential `minRank` scanning, and fast in-segment 4-wide NEON FMA evaluation.
    private struct FastSearch {
        struct Candidate {
            var langSlot: UInt8   // 0, 1 for lexicon languages; 2 for personal words
            var pathIndex: UInt32
            var wordIndex: UInt32
            var penalty: Float
            var prior: Float
            var score: Float
        }

        private let keys: Keys
        private let traceX4: [SIMD4<Float>] // 8 chunks covering 32 samples
        private let traceY4: [SIMD4<Float>]
        private let startDists: [Float]     // 26 distances from trace[0]
        private let endDists: [Float]       // 26 distances from trace[31]
        private let activeBuckets: [(bucket: Int, floor: Float, endDist: Float)]
        private(set) var heap: [Candidate] = []
        private(set) var personalPaths: [[UInt8]] = []
        private var limit: Float = .infinity

        init(trace: [Point], keys: Keys) {
            self.keys = keys
            var tx4: [SIMD4<Float>] = []
            var ty4: [SIMD4<Float>] = []
            tx4.reserveCapacity(8)
            ty4.reserveCapacity(8)
            for chunk in 0..<8 {
                let b = chunk * 4
                tx4.append(SIMD4(trace[b].x, trace[b + 1].x, trace[b + 2].x, trace[b + 3].x))
                ty4.append(SIMD4(trace[b].y, trace[b + 1].y, trace[b + 2].y, trace[b + 3].y))
            }
            self.traceX4 = tx4
            self.traceY4 = ty4

            var sDist = [Float](repeating: 0, count: 26)
            var eDist = [Float](repeating: 0, count: 26)
            var validStarts: [Int] = []
            var validEnds: [Int] = []
            let t0 = trace[0], tLast = trace[samples - 1]
            for c in 0..<26 {
                let d0Sq = squared(keys.centers[c] - t0)
                let dLSq = squared(keys.centers[c] - tLast)
                sDist[c] = d0Sq.squareRoot()
                eDist[c] = dLSq.squareRoot()
                if d0Sq < 2.2 * 2.2 { validStarts.append(c) }
                if dLSq < 2.6 * 2.6 { validEnds.append(c) }
            }
            self.startDists = sDist
            self.endDists = eDist

            // Visit geometrically closest (start, end) buckets first so `limit` converges almost immediately.
            var buckets: [(bucket: Int, floor: Float, endDist: Float)] = []
            buckets.reserveCapacity(validStarts.count * validEnds.count)
            for s in validStarts {
                for e in validEnds {
                    buckets.append((s * 26 + e, (sDist[s] + eDist[e]) * KeyboardGlideDecoder.quickScale, eDist[e]))
                }
            }
            buckets.sort { $0.floor < $1.floor }
            self.activeBuckets = buckets
            self.heap.reserveCapacity(KeyboardGlideDecoder.poolSize)
        }

        @inline(__always)
        private mutating func pushHeap(_ cand: Candidate) {
            let maxK = KeyboardGlideDecoder.poolSize
            if heap.count < maxK {
                heap.append(cand)
                var idx = heap.count - 1
                while idx > 0 {
                    let parent = (idx - 1) >> 1
                    if heap[parent].score < heap[idx].score {
                        heap.swapAt(parent, idx)
                        idx = parent
                    } else {
                        break
                    }
                }
                if heap.count == maxK {
                    limit = heap[0].score
                }
                return
            }
            guard cand.score < heap[0].score else { return }
            heap[0] = cand
            var idx = 0
            while true {
                let left = (idx << 1) + 1
                if left >= maxK { break }
                var largest = left
                let right = left + 1
                if right < maxK, heap[right].score > heap[left].score { largest = right }
                if heap[largest].score > heap[idx].score {
                    heap.swapAt(idx, largest)
                    idx = largest
                } else {
                    break
                }
            }
            limit = heap[0].score
        }

        /// Exact 32-sample Euclidean path distance using precomputed segment base offsets (`bx + ux * target`),
        /// fast 4-wide NEON in-segment chunks (zero branch/clamp when a chunk stays inside one segment),
        /// and exact early-exit checks at chunks 1, 2, 3, 4, and 5.
        @inline(__always)
        private static func quickDistance(
            letters: UnsafePointer<UInt8>,
            count: Int,
            centers: UnsafePointer<Point>,
            pairGeom: UnsafePointer<SIMD4<Float>>,
            tx4: UnsafePointer<SIMD4<Float>>,
            ty4: UnsafePointer<SIMD4<Float>>,
            budget: Float,
            endDist: Float
        ) -> Float? {
            let nSeg = count - 1
            if nSeg == 1 {
                let c0 = Int(letters[0]), c1 = Int(letters[1])
                let g = pairGeom[c0 * 26 + c1]
                let step = g.x * (1.0 / 31.0)
                let p0 = centers[c0]
                let ax4 = SIMD4<Float>(repeating: p0.x), ay4 = SIMD4<Float>(repeating: p0.y)
                let dxStep = SIMD4<Float>(repeating: g.y * step), dyStep = SIMD4<Float>(repeating: g.z * step)
                let baseIdx = SIMD4<Float>(0, 1, 2, 3)
                var sum4 = SIMD4<Float>.zero
                for chunk in 0..<8 {
                    let idx4 = baseIdx + SIMD4<Float>(repeating: Float(chunk * 4))
                    let dx = tx4[chunk] - (ax4 + dxStep * idx4)
                    let dy = ty4[chunk] - (ay4 + dyStep * idx4)
                    sum4 += (dx * dx + dy * dy).squareRoot()
                }
                return sum4.sum() * KeyboardGlideDecoder.quickScale
            }

            var totalLen: Float = 0
            var prev = Int(letters[0])
            var i = 1
            while i < count {
                let cur = Int(letters[i])
                totalLen += pairGeom[prev * 26 + cur].x
                prev = cur
                i += 1
            }
            let step = totalLen * (1.0 / 31.0)
            let step3 = step * 3.0
            let step4 = step * 4.0
            let step0123 = SIMD4<Float>(0, step, step * 2.0, step3)

            var seg = 0
            var segStart: Float = 0
            var c0 = Int(letters[0]), c1 = Int(letters[1])
            var g = pairGeom[c0 * 26 + c1]
            var segEnd = g.x
            var p0 = centers[c0]
            var ux = g.y, uy = g.z
            var bx = p0.x, by = p0.y // segStart == 0

            var sum4 = SIMD4<Float>.zero
            var target: Float = 0

            for chunk in 0..<8 {
                let px: SIMD4<Float>
                let py: SIMD4<Float>
                if target + step3 <= segEnd {
                    let t4 = SIMD4<Float>(repeating: target) + step0123
                    px = SIMD4<Float>(repeating: bx) + SIMD4<Float>(repeating: ux) * t4
                    py = SIMD4<Float>(repeating: by) + SIMD4<Float>(repeating: uy) * t4
                    target += step4
                } else {
                    @inline(__always) func advanceAndEval(_ t: Float) -> (Float, Float) {
                        while t > segEnd, seg + 1 < nSeg {
                            segStart = segEnd
                            seg += 1
                            c0 = Int(letters[seg]); c1 = Int(letters[seg + 1])
                            g = pairGeom[c0 * 26 + c1]
                            segEnd = segStart + g.x
                            p0 = centers[c0]
                            ux = g.y; uy = g.z
                            bx = p0.x - ux * segStart
                            by = p0.y - uy * segStart
                        }
                        let ct = t <= segEnd ? t : segEnd
                        return (bx + ux * ct, by + uy * ct)
                    }
                    let r0 = advanceAndEval(target); target += step
                    let r1 = advanceAndEval(target); target += step
                    let r2 = advanceAndEval(target); target += step
                    let r3 = advanceAndEval(target); target += step
                    px = SIMD4(r0.0, r1.0, r2.0, r3.0)
                    py = SIMD4(r0.1, r1.1, r2.1, r3.1)
                }
                let dx = tx4[chunk] - px
                let dy = ty4[chunk] - py
                sum4 += (dx * dx + dy * dy).squareRoot()

                if chunk >= 1 && chunk <= 5 {
                    if sum4.sum() + endDist >= budget {
                        return nil
                    }
                }
            }
            return sum4.sum() * KeyboardGlideDecoder.quickScale
        }

        mutating func scanIndexed(index: WordBeamIndex, langSlot: UInt8, penalty: Float) {
            let rarity = KeyboardGlideDecoder.rarity
            let invScale = 1.0 / KeyboardGlideDecoder.quickScale
            let buckets = activeBuckets
            keys.centers.withUnsafeBufferPointer { cenB in
                keys.pairGeom.withUnsafeBufferPointer { pgB in
                    traceX4.withUnsafeBufferPointer { txB in
                        traceY4.withUnsafeBufferPointer { tyB in
                            guard let centers = cenB.baseAddress, let pg = pgB.baseAddress,
                                  let tx4 = txB.baseAddress, let ty4 = tyB.baseAddress else { return }
                            index.withGlideBuffers { bOffB, pOffB, pBytesB, pMinRB, pwOffB, wIdxB, rBufB in
                                guard let bOff = bOffB.baseAddress, let pOff = pOffB.baseAddress,
                                      let pBytes = pBytesB.baseAddress, let minRanks = pMinRB.baseAddress,
                                      let pwOff = pwOffB.baseAddress, let wIdx = wIdxB.baseAddress,
                                      let ranks = rBufB.baseAddress else { return }

                                for entry in buckets {
                                    let pLo = Int(bOff[entry.bucket])
                                    let pHi = Int(bOff[entry.bucket + 1])
                                    guard pLo < pHi else { continue }
                                    let bFloor = entry.floor
                                    let endDist = entry.endDist
                                    var p = pLo
                                    while p < pHi {
                                        let minPrior = penalty + rarity * minRanks[p]
                                        // Paths inside every bucket are sorted by minRank ascending: once this fails, all remaining paths fail.
                                        if minPrior + bFloor >= limit { break }

                                        let budget = limit.isFinite ? (limit - minPrior) * invScale : Float.infinity
                                        let ps = Int(pOff[p])
                                        let pLen = Int(pOff[p + 1]) - ps
                                        if let geom = Self.quickDistance(
                                            letters: pBytes + ps, count: pLen,
                                            centers: centers, pairGeom: pg,
                                            tx4: tx4, ty4: ty4,
                                            budget: budget, endDist: endDist
                                        ) {
                                            let wLo = Int(pwOff[p])
                                            let wHi = Int(pwOff[p + 1])
                                            var wi = wLo
                                            while wi < wHi {
                                                let wordIdx = wIdx[wi]
                                                let wordPrior = penalty + rarity * ranks[Int(wordIdx)]
                                                let score = wordPrior + geom
                                                if score >= limit { break }
                                                pushHeap(Candidate(
                                                    langSlot: langSlot,
                                                    pathIndex: UInt32(p),
                                                    wordIndex: wordIdx,
                                                    penalty: penalty,
                                                    prior: wordPrior,
                                                    score: score
                                                ))
                                                wi += 1
                                            }
                                        }
                                        p += 1
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        mutating func considerPersonal(letters: [UInt8], personalIndex: Int) {
            var collapsed: [UInt8] = []
            collapsed.reserveCapacity(letters.count)
            for raw in letters {
                let plain = TypingDistance.plain(raw)
                guard plain >= 97 && plain <= 122 else { continue }
                let code = plain - 97
                if collapsed.last != code { collapsed.append(code) }
            }
            guard collapsed.count > 1 else { return }
            let first = Int(collapsed[0]), last = Int(collapsed[collapsed.count - 1])
            guard startDists[first] < 2.2, endDists[last] < 2.6 else { return }
            let prior = KeyboardGlideDecoder.rarity * KeyboardGlideDecoder.personalRank
            let floor = (startDists[first] + endDists[last]) * KeyboardGlideDecoder.quickScale
            guard prior + floor < limit else { return }
            let budget = limit.isFinite ? (limit - prior) / KeyboardGlideDecoder.quickScale : Float.infinity

            let geom: Float? = collapsed.withUnsafeBufferPointer { lB in
                keys.centers.withUnsafeBufferPointer { cenB in
                    keys.pairGeom.withUnsafeBufferPointer { pgB in
                        traceX4.withUnsafeBufferPointer { txB in
                            traceY4.withUnsafeBufferPointer { tyB in
                                Self.quickDistance(
                                    letters: lB.baseAddress!, count: lB.count,
                                    centers: cenB.baseAddress!, pairGeom: pgB.baseAddress!,
                                    tx4: txB.baseAddress!, ty4: tyB.baseAddress!,
                                    budget: budget, endDist: endDists[last]
                                )
                            }
                        }
                    }
                }
            }
            guard let geom, prior + geom < limit else { return }
            let pIdx = UInt32(personalPaths.count)
            personalPaths.append(collapsed)
            pushHeap(Candidate(
                langSlot: 2,
                pathIndex: pIdx,
                wordIndex: UInt32(personalIndex),
                penalty: 0,
                prior: prior,
                score: prior + geom
            ))
        }
    }
}

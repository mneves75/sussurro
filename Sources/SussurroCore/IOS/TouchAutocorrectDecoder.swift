import CoreGraphics
import Foundation
import Synchronization

/// Letter key geometry in key-pitch units. Touch coordinates are normalized with the same
/// origin and pitch so a decode sees one immutable layout snapshot.
public struct TouchGeometry: Sendable, Equatable {
    /// Base ASCII letter (`a`...`z`) to its key center in pitch units.
    public let centers: [Character: CGPoint]
    /// Reference point in view points corresponding to `(0, 0)` in pitch units.
    public let origin: CGPoint
    /// Horizontal key pitch and vertical row pitch in view points.
    public let pitch: CGSize

    public init(centers: [Character: CGPoint], origin: CGPoint, pitch: CGSize) {
        self.centers = centers
        self.origin = origin
        self.pitch = pitch
    }

    public var isUsable: Bool {
        pitch.width > 0 && pitch.height > 0 && centers.count >= 26
    }

    public func pitchPoint(_ viewPoint: CGPoint) -> CGPoint {
        guard pitch.width > 0, pitch.height > 0 else { return viewPoint }
        return CGPoint(x: (viewPoint.x - origin.x) / pitch.width, y: (viewPoint.y - origin.y) / pitch.height)
    }
}

/// Where each letter of the word being typed was tapped. Self-validating: it hands out
/// coordinates only while the recorded letters still spell the token being asked about, so
/// pasting, cursor jumps, hardware keyboards, glides and suggestion taps fall back to the
/// classic path instead of each needing its own reset hook.
public struct TouchTrace: Sendable, Equatable {
    public let letters: [Character]
    public let points: [CGPoint]
    public let centers: [Character: CGPoint]

    public init(letters: [Character], points: [CGPoint], centers: [Character: CGPoint]) {
        self.letters = letters
        self.points = points
        self.centers = centers
    }

    public init(letters: [Character], viewPoints: [CGPoint], geometry: TouchGeometry) {
        self.init(letters: letters, points: viewPoints.map(geometry.pitchPoint), centers: geometry.centers)
    }

    public func points(for token: String) -> [CGPoint]? {
        let lower = KeyboardAutocorrectEngine.fastLower(token)
        guard !lower.isEmpty, lower.utf8.count == letters.count, letters.count == points.count,
              lower.utf8.allSatisfy({ $0 >= UInt8(ascii: "a") && $0 <= UInt8(ascii: "z") }),
              letters.elementsEqual(lower) else { return nil }
        return points
    }
}

/// Tunables for spatial beam decoding. On iPhone QWERTY there are no primary-plane accent keys,
/// so diacritic cost stays light (0.25) to avoid penalizing Brazilian Portuguese words.
struct TouchBeamParameters: Sendable, Equatable {
    var sigmaX = 0.29
    var sigmaY = 0.26
    var accentCost = 0.25
    var deletionCost = 7.0
    var insertionCost = 7.0
    var transpositionCost = 5.0
    var beamWidth = 32
    var maxBranchLetters = 6
    var maxEdits = 1
    var maxTapCost = 9.0
    var unknownLiteralLM = 15.0
    var lmWeight = 1.0
    var autoMargin = 2.6
    var maxMeanTapCost = 1.25
    var maxChangedTapCost = 2.6

    static let `default` = TouchBeamParameters()
}

struct TouchBeamMatch: Sendable {
    let word: String
    let rank: Float
    let spatialCost: Double
    /// Highest relative tap cost on a changed base letter; `.infinity` when lengths differ.
    let changedPeakCost: Double
}

/// One language's words in a compact, `IndexColumn`-backed store (heap-built or zero-copy `mmap`):
/// - Contiguous Latin-1 code and UTF-8 pools sorted by base-letter sequence.
/// - Base-hashed open-addressing table for O(1) exact and accent-insensitive `match`.
/// - Flat packed trie over `plain` codes for O(len) prefix completions, 1-slip neighbors,
///   and trie-native spatial touch beam decoding without binary searches.
/// - Lazy compact generation-stamped hash table for `oneSlipNeighbors` (~40 KB vs ~1.1 MB).
struct WordBeamIndex: Sendable {
    private let utf8Pool: IndexColumn<UInt8>
    private let count: Int
    private let codes: IndexColumn<UInt8>
    private let offsets: IndexColumn<UInt32>
    private let wordLoc: IndexColumn<UInt32>
    private let ranks: IndexColumn<Float>
    private let flags: IndexColumn<UInt8>
    private let scanRank: IndexColumn<UInt32>
    private let buckets: IndexColumn<UInt32>
    private let bucketMask: Int

    // Packed flat trie over `plain` codes.
    private let nodeFirstEdge: IndexColumn<UInt32>
    private let edges: IndexColumn<UInt32>
    private let nodeDepth: IndexColumn<UInt8>
    private let nodeTerm: IndexColumn<UInt32>
    private let nodeSubRange: IndexColumn<UInt64>
    private let visitedBox: VisitedBox

    /// Lazily allocated compact generation-stamped hash table + DFS stack for `oneSlipNeighbors`.
    /// Uses ~40 KB on first query instead of eagerly allocating `nodeCount * 3` (~1.1 MB) per language.
    private final class VisitedBox: Sendable {
        struct State {
            var keys: [UInt32] = []
            var gens: [UInt16] = []
            var stack: [UInt32] = []
            var gen: UInt16 = 0
            var used: Int = 0
        }

        let lock = Mutex(State())
    }

    private static let sortByteTable: [UInt8] = (0..<256).map { value -> UInt8 in
        let byte = UInt8(value)
        return byte == 0 ? 0 : TypingDistance.plain(byte)
    }

    private static let baseCodeTable: [UInt8] = (0..<256).map { value -> UInt8 in
        let plain = TypingDistance.plain(UInt8(value))
        guard plain >= UInt8(ascii: "a"), plain <= UInt8(ascii: "z") else { return 0 }
        return plain - UInt8(ascii: "a") + 1
    }

    private static let accentTable: [Bool] = (0..<256).map { value -> Bool in
        let byte = UInt8(value)
        let plain = TypingDistance.plain(byte)
        return plain >= UInt8(ascii: "a") && plain <= UInt8(ascii: "z") && byte != plain
    }

    private static let plainTable: [UInt8] = (0..<256).map { TypingDistance.plain(UInt8($0)) }

    static func baseCode(_ latin1: UInt8) -> Int { Int(baseCodeTable[Int(latin1)]) }
    static func isAccent(_ latin1: UInt8) -> Bool { accentTable[Int(latin1)] }

    private struct FinalParts {
        var codes: IndexColumn<UInt8>
        var offsets: IndexColumn<UInt32>
        var utf8Pool: IndexColumn<UInt8>
        var wordLoc: IndexColumn<UInt32>
        var ranks: IndexColumn<Float>
        var flags: IndexColumn<UInt8>
        var scanRank: IndexColumn<UInt32>
    }

    private struct TrieParts {
        var firstEdge: IndexColumn<UInt32>
        var edges: IndexColumn<UInt32>
        var depth: IndexColumn<UInt8>
        var term: IndexColumn<UInt32>
        var sub: IndexColumn<UInt64>
    }

    init(lines: [UInt8: [RankedWords.Line]]) {
        let parts = Self.buildPools(lines: lines)
        self.utf8Pool = parts.utf8Pool
        self.count = parts.codes.isEmpty ? 0 : parts.offsets.count - 1
        self.codes = parts.codes
        self.offsets = parts.offsets
        self.wordLoc = parts.wordLoc
        self.ranks = parts.ranks
        self.flags = parts.flags
        self.scanRank = parts.scanRank

        let n = self.count
        var bucketCount = 16
        while bucketCount < n * 2 { bucketCount <<= 1 }
        let mask = bucketCount - 1
        let bucketPtr = UnsafeMutablePointer<UInt32>.allocate(capacity: bucketCount)
        bucketPtr.initialize(repeating: 0, count: bucketCount)
        Self.plainTable.withUnsafeBufferPointer { plB in
            parts.offsets.withUnsafeBufferPointer { oB in
                parts.codes.withUnsafeBufferPointer { cB in
                    guard let plP = plB.baseAddress, let op = oB.baseAddress, let cp = cB.baseAddress else { return }
                    for i in 0..<n {
                        let s = Int(op[i]), e = Int(op[i + 1])
                        var h: UInt64 = 0xcbf29ce484222325
                        for k in s..<e {
                            h ^= UInt64(plP[Int(cp[k])])
                            h = h &* 0x100000001b3
                        }
                        var place = Int(h & UInt64(mask))
                        while bucketPtr[place] != 0 {
                            let existing = Int(bucketPtr[place] - 1)
                            let es = Int(op[existing]), ee = Int(op[existing + 1])
                            if ee - es == e - s {
                                var equal = true
                                var k = 0
                                while k < (e - s) {
                                    if cp[es + k] != cp[s + k] { equal = false; break }
                                    k += 1
                                }
                                if equal { break }
                            }
                            place = (place + 1) & mask
                        }
                        if bucketPtr[place] == 0 { bucketPtr[place] = UInt32(i + 1) }
                    }
                }
            }
        }
        self.buckets = IndexColumn(taking: bucketPtr, count: bucketCount)
        self.bucketMask = mask

        let t = Self.buildTrie(codes: parts.codes, offsets: parts.offsets, count: n)
        self.nodeFirstEdge = t.firstEdge
        self.edges = t.edges
        self.nodeDepth = t.depth
        self.nodeTerm = t.term
        self.nodeSubRange = t.sub
        self.visitedBox = VisitedBox()
    }

    init?(_ file: inout KeyboardIndexFile.Reader) {
        guard let utf8Pool: IndexColumn<UInt8> = file.column(),
              let codes: IndexColumn<UInt8> = file.column(),
              let offsets: IndexColumn<UInt32> = file.column(),
              let wordLoc: IndexColumn<UInt32> = file.column(),
              let ranks: IndexColumn<Float> = file.column(),
              let flags: IndexColumn<UInt8> = file.column(),
              let scanRank: IndexColumn<UInt32> = file.column(),
              let buckets: IndexColumn<UInt32> = file.column(),
              let nodeFirstEdge: IndexColumn<UInt32> = file.column(),
              let edges: IndexColumn<UInt32> = file.column(),
              let nodeDepth: IndexColumn<UInt8> = file.column(),
              let nodeTerm: IndexColumn<UInt32> = file.column(),
              let nodeSubRange: IndexColumn<UInt64> = file.column() else { return nil }
        let n = wordLoc.count
        let nodeCount = nodeDepth.count
        guard offsets.count == n + 1,
              ranks.count == n, flags.count == n, scanRank.count == n,
              buckets.count >= 16, (buckets.count & (buckets.count - 1)) == 0,
              nodeCount >= 1,
              nodeFirstEdge.count == nodeCount + 1,
              nodeTerm.count == nodeCount,
              nodeSubRange.count == nodeCount,
              offsets[0] == 0,
              offsets[n] == UInt32(codes.count),
              nodeFirstEdge[0] == 0,
              nodeFirstEdge[nodeCount] == UInt32(edges.count) else { return nil }
        let utf8Count = utf8Pool.count
        let validInternal = offsets.withUnsafeBufferPointer { oB in
            wordLoc.withUnsafeBufferPointer { wlB in
                buckets.withUnsafeBufferPointer { bB in
                    nodeFirstEdge.withUnsafeBufferPointer { nfeB in
                        edges.withUnsafeBufferPointer { eB in
                            nodeTerm.withUnsafeBufferPointer { ntB in
                                nodeSubRange.withUnsafeBufferPointer { nsB -> Bool in
                                    guard let op = oB.baseAddress, let wlp = wlB.baseAddress,
                                          let bp = bB.baseAddress, let nfe = nfeB.baseAddress,
                                          let ep = eB.baseAddress, let ntp = ntB.baseAddress,
                                          let nsp = nsB.baseAddress else { return false }
                                    for i in 0..<n {
                                        if op[i] >= op[i + 1] { return false }
                                        let loc = wlp[i]
                                        let off = Int(loc >> 8), len = Int(loc & 0xFF)
                                        if off > utf8Count || len > utf8Count - off { return false }
                                    }
                                    let maxBucket = UInt32(n)
                                    for i in 0..<bB.count where bp[i] > maxBucket { return false }
                                    for i in 0..<nodeCount {
                                        if nfe[i] > nfe[i + 1] { return false }
                                        let pt = ntp[i]
                                        let cnt = Int(pt >> 24), start = Int(pt & 0xFF_FFFF)
                                        if start > n || cnt > n - start { return false }
                                        let sr = nsp[i]
                                        let lo = Int(UInt32(truncatingIfNeeded: sr))
                                        let hi = Int(UInt32(truncatingIfNeeded: sr >> 32))
                                        if lo > hi || hi > n { return false }
                                    }
                                    for i in 0..<eB.count where Int(ep[i] & 0xFF_FFFF) >= nodeCount { return false }
                                    return true
                                }
                            }
                        }
                    }
                }
            }
        }
        guard validInternal else { return nil }
        self.utf8Pool = utf8Pool
        self.count = n
        self.codes = codes
        self.offsets = offsets
        self.wordLoc = wordLoc
        self.ranks = ranks
        self.flags = flags
        self.scanRank = scanRank
        self.buckets = buckets
        self.bucketMask = buckets.count - 1
        self.nodeFirstEdge = nodeFirstEdge
        self.edges = edges
        self.nodeDepth = nodeDepth
        self.nodeTerm = nodeTerm
        self.nodeSubRange = nodeSubRange
        self.visitedBox = VisitedBox()
    }

    func write(to file: inout KeyboardIndexFile.Writer) {
        utf8Pool.withUnsafeBufferPointer { file.append($0) }
        codes.withUnsafeBufferPointer { file.append($0) }
        offsets.withUnsafeBufferPointer { file.append($0) }
        wordLoc.withUnsafeBufferPointer { file.append($0) }
        ranks.withUnsafeBufferPointer { file.append($0) }
        flags.withUnsafeBufferPointer { file.append($0) }
        scanRank.withUnsafeBufferPointer { file.append($0) }
        buckets.withUnsafeBufferPointer { file.append($0) }
        nodeFirstEdge.withUnsafeBufferPointer { file.append($0) }
        edges.withUnsafeBufferPointer { file.append($0) }
        nodeDepth.withUnsafeBufferPointer { file.append($0) }
        nodeTerm.withUnsafeBufferPointer { file.append($0) }
        nodeSubRange.withUnsafeBufferPointer { file.append($0) }
    }

    /// Closure-free pointer heapsort on UInt64 (fast even in unoptimized debug builds).
    private static func heapSift(_ p: UnsafeMutablePointer<UInt64>, _ root0: Int, _ end: Int) {
        var root = root0
        while true {
            var child = 2 * root + 1
            if child >= end { return }
            if child + 1 < end, p[child] < p[child + 1] { child += 1 }
            if p[root] < p[child] {
                let tmp = p[root]; p[root] = p[child]; p[child] = tmp
                root = child
            } else {
                return
            }
        }
    }

    private static func heapSortInts(_ p: UnsafeMutablePointer<UInt64>, _ count: Int) {
        guard count > 1 else { return }
        var start = (count - 2) / 2
        while start >= 0 {
            heapSift(p, start, count)
            if start == 0 { break }
            start -= 1
        }
        var end = count - 1
        while end > 0 {
            let tmp = p[0]; p[0] = p[end]; p[end] = tmp
            end -= 1
            heapSift(p, 0, end + 1)
        }
    }

    /// Local staging buffers go out of scope on return, keeping only compact final `IndexColumn`s.
    private static func buildPools(lines: [UInt8: [RankedWords.Line]]) -> FinalParts {
        let capCodes = max(1024, lines.values.reduce(0) { $0 + $1.reduce(0) { $0 + $1.words.count } })
        let capWords = max(4096, lines.values.reduce(0) { $0 + $1.reduce(0) { $0 + ($1.words.count + 1) / 2 + 2 } })

        let codeRaw = UnsafeMutablePointer<UInt8>.allocate(capacity: capCodes)
        defer { codeRaw.deallocate() }
        let u8Raw = UnsafeMutablePointer<UInt8>.allocate(capacity: capCodes * 2 + 16)
        defer { u8Raw.deallocate() }
        let spanRaw = UnsafeMutablePointer<UInt32>.allocate(capacity: capWords)
        defer { spanRaw.deallocate() }
        let uLocRaw = UnsafeMutablePointer<UInt32>.allocate(capacity: capWords)
        defer { uLocRaw.deallocate() }
        let rankRaw = UnsafeMutablePointer<Float>.allocate(capacity: capWords)
        defer { rankRaw.deallocate() }
        let flagRaw = UnsafeMutablePointer<UInt8>.allocate(capacity: capWords)
        defer { flagRaw.deallocate() }
        let scanRaw = UnsafeMutablePointer<UInt32>.allocate(capacity: capWords)
        defer { scanRaw.deallocate() }
        let curRaw = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024)
        defer { curRaw.deallocate() }

        var codeCount = 0, u8Count = 0, m = 0
        let sortedKeys = lines.keys.sorted()

        for key in sortedKeys {
            var scanPosition: UInt32 = 0
            for line in lines[key] ?? [] {
                var lineIndex = 0
                let octave = line.octave, spacing = line.spacing
                let isRev = line.isReviewed, isOff = line.isOffered
                line.words.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                    guard let rawBase = buffer.baseAddress else { return }
                    let bp = rawBase.assumingMemoryBound(to: UInt8.self)
                    let bCount = buffer.count
                    var pos = 0
                    while pos < bCount {
                        while pos < bCount, bp[pos] == 32 { pos += 1 }
                        if pos >= bCount { break }
                        let uStart = pos
                        var sc = 0
                        while pos < bCount, bp[pos] != 32 {
                            var b = bp[pos]
                            pos += 1
                            if b == 0xC3, pos < bCount {
                                b = bp[pos] &+ 0x40
                                pos += 1
                            }
                            if (b >= 65 && b <= 90) || (b >= 0xC0 && b <= 0xDE) { b |= 0x20 }
                            if sc < 250 { curRaw[sc] = b; sc += 1 }
                        }
                        let uLen = pos - uStart
                        let idxInLine = lineIndex
                        lineIndex += 1
                        scanPosition &+= 1
                        if sc > 0, uLen > 0, codeCount + sc < capCodes, m < capWords {
                            memcpy(codeRaw + codeCount, curRaw, sc)
                            let cs = codeCount
                            codeCount += sc
                            memcpy(u8Raw + u8Count, bp + uStart, uLen)
                            spanRaw[m] = (UInt32(cs) << 8) | UInt32(sc)
                            uLocRaw[m] = (UInt32(u8Count) << 8) | UInt32(uLen)
                            u8Count += uLen
                            let isVulgar = octave == RankedWords.vulgar
                            rankRaw[m] = isVulgar ? RankedWords.unlisted
                                : log2(Float(1 << octave) + spacing * Float(idxInLine))
                            flagRaw[m] = (isRev ? 1 : 0) | (isVulgar ? 2 : 0) | (isOff ? 4 : 0)
                            scanRaw[m] = scanPosition - 1
                            m += 1
                        }
                        pos += 1
                    }
                }
            }
        }

        // Pack 8-letter primary key (5 bits per base code + 1) plus index into one UInt64 for integer sort.
        let packed = UnsafeMutablePointer<UInt64>.allocate(capacity: max(m, 1))
        defer { packed.deallocate() }
        sortByteTable.withUnsafeBufferPointer { sbB in
            guard let sbP = sbB.baseAddress else { return }
            for i in 0..<m {
                let cs = Int(spanRaw[i] >> 8), len = Int(spanRaw[i] & 0xFF)
                var key: UInt64 = 0
                let lim = min(8, len)
                for k in 0..<lim {
                    let plainB = sbP[Int(codeRaw[cs + k])]
                    let c5 = plainB >= 97 && plainB <= 122 ? UInt64(plainB - 96) : UInt64(0)
                    key |= c5 << UInt64(59 - 5 * k)
                }
                packed[i] = key | UInt64(i & 0xFF_FFFF)
            }
        }
        heapSortInts(packed, m)

        let orderRaw = UnsafeMutablePointer<Int>.allocate(capacity: max(m, 1))
        defer { orderRaw.deallocate() }
        for i in 0..<m { orderRaw[i] = Int(packed[i] & 0xFF_FFFF) }

        plainTable.withUnsafeBufferPointer { plB in
            let plP = plB.baseAddress!
            var i = 0
            while i < m {
                var j = i + 1
                let pk = packed[i] >> 24
                while j < m, packed[j] >> 24 == pk { j += 1 }
                if j - i > 1 {
                    var k = i + 1
                    while k < j {
                        let v = orderRaw[k]
                        var p = k - 1
                        while p >= i {
                            let w = orderRaw[p]
                            let sw = Int(spanRaw[w] >> 8), lw = Int(spanRaw[w] & 0xFF)
                            let sv = Int(spanRaw[v] >> 8), lv = Int(spanRaw[v] & 0xFF)
                            let minL = min(lw, lv)
                            var t = 0
                            var less = false, done = false
                            while t < minL {
                                let a = plP[Int(codeRaw[sw + t])], b = plP[Int(codeRaw[sv + t])]
                                if a != b { less = a < b; done = true; break }
                                t += 1
                            }
                            if !done {
                                if lw != lv { less = lw < lv; done = true }
                                else {
                                    t = 0
                                    while t < lv {
                                        let a = codeRaw[sw + t], b = codeRaw[sv + t]
                                        if a != b { less = a < b; done = true; break }
                                        t += 1
                                    }
                                    if !done { less = w > v }
                                }
                            }
                            if !less { break }
                            orderRaw[p + 1] = w
                            p -= 1
                        }
                        orderRaw[p + 1] = v
                        k += 1
                    }
                }
                i = j
            }
        }

        let finalCodes = UnsafeMutablePointer<UInt8>.allocate(capacity: max(codeCount, 1))
        let finalU8 = UnsafeMutablePointer<UInt8>.allocate(capacity: max(u8Count, 1))
        let fOff = UnsafeMutablePointer<UInt32>.allocate(capacity: m + 1)
        let fLoc = UnsafeMutablePointer<UInt32>.allocate(capacity: max(m, 1))
        let fRank = UnsafeMutablePointer<Float>.allocate(capacity: max(m, 1))
        let fFlags = UnsafeMutablePointer<UInt8>.allocate(capacity: max(m, 1))
        let fScan = UnsafeMutablePointer<UInt32>.allocate(capacity: max(m, 1))
        var cWrite = 0, uWrite = 0
        for i in 0..<m {
            let w = orderRaw[i]
            let cs = Int(spanRaw[w] >> 8), len = Int(spanRaw[w] & 0xFF)
            fOff[i] = UInt32(cWrite)
            if len > 0 { memcpy(finalCodes + cWrite, codeRaw + cs, len) }
            cWrite += len
            let uOff = Int(uLocRaw[w] >> 8), uLen = Int(uLocRaw[w] & 0xFF)
            fLoc[i] = (UInt32(uWrite) << 8) | UInt32(uLen)
            if uLen > 0 { memcpy(finalU8 + uWrite, u8Raw + uOff, uLen) }
            uWrite += uLen
            fRank[i] = rankRaw[w]
            fFlags[i] = flagRaw[w]
            fScan[i] = scanRaw[w]
        }
        fOff[m] = UInt32(cWrite)
        return FinalParts(
            codes: IndexColumn(taking: finalCodes, count: cWrite),
            offsets: IndexColumn(taking: fOff, count: m + 1),
            utf8Pool: IndexColumn(taking: finalU8, count: uWrite),
            wordLoc: IndexColumn(taking: fLoc, count: m),
            ranks: IndexColumn(taking: fRank, count: m),
            flags: IndexColumn(taking: fFlags, count: m),
            scanRank: IndexColumn(taking: fScan, count: m)
        )
    }

    private static func buildTrie(codes: IndexColumn<UInt8>, offsets: IndexColumn<UInt32>, count: Int) -> TrieParts {
        let curSB = UnsafeMutablePointer<UInt8>.allocate(capacity: 512)
        defer { curSB.deallocate() }
        let prevSB = UnsafeMutablePointer<UInt8>.allocate(capacity: 512)
        defer { prevSB.deallocate() }

        // Exact node-count pass avoids a 3x over-allocation (~16 MB peak RAM saved on first launch).
        var exactNodes = 1
        sortByteTable.withUnsafeBufferPointer { sbB in
            codes.withUnsafeBufferPointer { cpB in
                offsets.withUnsafeBufferPointer { opB in
                    guard let sbT = sbB.baseAddress, let cp = cpB.baseAddress, let op = opB.baseAddress else { return }
                    var prevLen = 0
                    for i in 0..<count {
                        let s = Int(op[i]), e = Int(op[i + 1])
                        let len = e - s
                        guard len > 0, len < 512 else { continue }
                        for k in 0..<len { curSB[k] = sbT[Int(cp[s + k])] }
                        var lcp = 0
                        let minL = min(prevLen, len)
                        while lcp < minL, prevSB[lcp] == curSB[lcp] { lcp += 1 }
                        exactNodes += len - lcp
                        memcpy(prevSB, curSB, len)
                        prevLen = len
                    }
                }
            }
        }
        let capNodes = max(exactNodes, 1)

        let tmpHead = UnsafeMutablePointer<Int32>.allocate(capacity: capNodes)
        defer { tmpHead.deallocate() }
        let tmpNext = UnsafeMutablePointer<Int32>.allocate(capacity: capNodes)
        defer { tmpNext.deallocate() }
        let tmpChild = UnsafeMutablePointer<Int32>.allocate(capacity: capNodes)
        defer { tmpChild.deallocate() }
        let tmpChar = UnsafeMutablePointer<UInt8>.allocate(capacity: capNodes)
        defer { tmpChar.deallocate() }
        let tSubLo = UnsafeMutablePointer<UInt32>.allocate(capacity: capNodes)
        defer { tSubLo.deallocate() }
        let tSubHi = UnsafeMutablePointer<UInt32>.allocate(capacity: capNodes)
        defer { tSubHi.deallocate() }
        let depthPtr = UnsafeMutablePointer<UInt8>.allocate(capacity: capNodes)
        let lastNodeArr = UnsafeMutablePointer<Int32>.allocate(capacity: max(count, 1))
        defer { lastNodeArr.deallocate() }
        let pathBuf = UnsafeMutablePointer<Int32>.allocate(capacity: 512)
        defer { pathBuf.deallocate() }

        var edgeCount = 0, nodeCount = 1, prevLen = 0
        tmpHead[0] = -1
        tSubLo[0] = 0
        tSubHi[0] = 0
        depthPtr[0] = 0
        pathBuf[0] = 0

        sortByteTable.withUnsafeBufferPointer { sbB in
            codes.withUnsafeBufferPointer { cpB in
                offsets.withUnsafeBufferPointer { opB in
                    guard let sbT = sbB.baseAddress, let cp = cpB.baseAddress, let op = opB.baseAddress else { return }
                    for i in 0..<count {
                        let s = Int(op[i]), e = Int(op[i + 1])
                        let len = e - s
                        guard len > 0, len < 512 else { lastNodeArr[i] = -1; continue }
                        for k in 0..<len { curSB[k] = sbT[Int(cp[s + k])] }
                        var lcp = 0
                        let minL = min(prevLen, len)
                        while lcp < minL, prevSB[lcp] == curSB[lcp] { lcp += 1 }
                        for d in lcp..<len {
                            let parent = Int(pathBuf[d])
                            let newNode = nodeCount
                            tSubLo[newNode] = UInt32(i)
                            tSubHi[newNode] = UInt32(i + 1)
                            depthPtr[newNode] = UInt8(d + 1)
                            let edgeIdx = edgeCount
                            edgeCount += 1
                            tmpNext[edgeIdx] = tmpHead[parent]
                            tmpChild[edgeIdx] = Int32(newNode)
                            tmpChar[edgeIdx] = curSB[d]
                            tmpHead[parent] = Int32(edgeIdx)
                            tmpHead[newNode] = -1
                            pathBuf[d + 1] = Int32(newNode)
                            nodeCount += 1
                        }
                        for p in 0..<(len + 1) { tSubHi[Int(pathBuf[p])] = UInt32(i + 1) }
                        memcpy(prevSB, curSB, len)
                        prevLen = len
                        lastNodeArr[i] = pathBuf[len]
                    }
                }
            }
        }
        precondition(nodeCount < (1 << 21), "trie node count packing overflow")

        let firstEdgePtr = UnsafeMutablePointer<UInt32>.allocate(capacity: nodeCount + 1)
        let packedEdges = UnsafeMutablePointer<UInt32>.allocate(capacity: max(edgeCount, 1))
        let subPtr = UnsafeMutablePointer<UInt64>.allocate(capacity: nodeCount)
        var eWrite = 0
        for u in 0..<nodeCount {
            firstEdgePtr[u] = UInt32(eWrite)
            subPtr[u] = UInt64(tSubLo[u]) | (UInt64(tSubHi[u]) << 32)
            var e = tmpHead[u]
            while e != -1 {
                let idx = Int(e)
                packedEdges[eWrite] = (UInt32(tmpChar[idx]) << 24) | UInt32(bitPattern: tmpChild[idx]) & 0xFF_FFFF
                eWrite += 1
                e = tmpNext[idx]
            }
        }
        firstEdgePtr[nodeCount] = UInt32(eWrite)

        // Terminal blocks: words sharing exact plain sequence are contiguous in codes and share lastNodeArr.
        let termPtr = UnsafeMutablePointer<UInt32>.allocate(capacity: nodeCount)
        termPtr.initialize(repeating: 0, count: nodeCount)
        var i = 0
        while i < count {
            let node = Int(lastNodeArr[i])
            if node < 0 { i += 1; continue }
            var j = i + 1
            while j < count, lastNodeArr[j] == Int32(node) { j += 1 }
            let groupCount = j - i
            precondition(groupCount <= 255, "too many spellings on one plain sequence")
            termPtr[node] = (UInt32(groupCount) << 24) | UInt32(i)
            i = j
        }

        return TrieParts(
            firstEdge: IndexColumn(taking: firstEdgePtr, count: nodeCount + 1),
            edges: IndexColumn(taking: packedEdges, count: edgeCount),
            depth: IndexColumn(taking: depthPtr, count: nodeCount),
            term: IndexColumn(taking: termPtr, count: nodeCount),
            sub: IndexColumn(taking: subPtr, count: nodeCount)
        )
    }

    @inline(__always) func length(_ i: Int) -> Int { Int(offsets[i + 1] - offsets[i]) }

    @inline(__always) func child(of node: Int, byte: Int) -> Int {
        let eStart = Int(nodeFirstEdge[node]), eEnd = Int(nodeFirstEdge[node + 1])
        for e in eStart..<eEnd {
            let edge = edges[e]
            if Int(edge >> 24) == byte { return Int(edge & 0xFF_FFFF) }
        }
        return -1
    }

    @inline(__always) func forEachEdge(of node: Int, _ body: (Int, Int) -> Void) {
        let eStart = Int(nodeFirstEdge[node]), eEnd = Int(nodeFirstEdge[node + 1])
        edges.withUnsafeBufferPointer { eb in
            guard let ep = eb.baseAddress else { return }
            for e in eStart..<eEnd {
                let edge = ep[e]
                body(Int(edge >> 24), Int(edge & 0xFF_FFFF))
            }
        }
    }

    @inline(__always) func terminalRange(of node: Int) -> Range<Int> {
        let pt = nodeTerm[node]
        let cnt = Int(pt >> 24)
        guard cnt > 0 else { return 0..<0 }
        let start = Int(pt & 0xFF_FFFF)
        return start..<(start + cnt)
    }

    func exactString(_ i: Int) -> String {
        let packed = wordLoc[i]
        let off = Int(packed >> 8), len = Int(packed & 0xFF)
        return utf8Pool.withUnsafeBufferPointer { buf -> String in
            guard let base = buf.baseAddress else { return "" }
            return String(decoding: UnsafeBufferPointer(start: base + off, count: len), as: UTF8.self)
        }
    }

    func withCodes<R>(_ i: Int, _ body: (UnsafeBufferPointer<UInt8>) -> R) -> R {
        let s = Int(offsets[i]), e = Int(offsets[i + 1])
        return codes.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return body(UnsafeBufferPointer(start: nil, count: 0)) }
            return body(UnsafeBufferPointer(start: base + s, count: e - s))
        }
    }

    func isOffered(_ i: Int) -> Bool { flags[i] & 4 != 0 }
    func rank(_ i: Int) -> Float { ranks[i] }
    func scanRankOf(_ i: Int) -> UInt32 { scanRank[i] }
    var wordCount: Int { count }

    func matchInfo(_ i: Int) -> (word: String, rank: Float, isReviewed: Bool, isOffered: Bool, isVulgar: Bool) {
        let f = flags[i]
        return (exactString(i), ranks[i], f & 1 != 0, f & 4 != 0, f & 2 != 0)
    }

    private func makeMatch(_ i: Int) -> RankedWords.Match {
        let f = flags[i]
        return RankedWords.Match(word: exactString(i), rank: ranks[i], isReviewed: f & 1 != 0,
                                 isOffered: f & 4 != 0, isVulgar: f & 2 != 0)
    }

    func hasPrefix(_ w: Int, of query: [UInt8]) -> Bool {
        let s = Int(offsets[w]), e = Int(offsets[w + 1])
        let wCount = e - s
        guard wCount >= query.count else { return false }
        return codes.withUnsafeBufferPointer { cb in
            guard let cp = cb.baseAddress else { return false }
            for k in 0..<query.count {
                let wb = cp[s + k], qb = query[k]
                if wb != qb, TypingDistance.plain(wb) != qb { return false }
            }
            return true
        }
    }

    func triePrefixRange(of typed: [UInt8]) -> (Int, Int)? {
        var node = 0
        let found = nodeFirstEdge.withUnsafeBufferPointer { nfeB in
            edges.withUnsafeBufferPointer { eB -> Bool in
                guard let nfe = nfeB.baseAddress, let ep = eB.baseAddress else { return false }
                for b in typed {
                    let target = Int(TypingDistance.plain(b))
                    let eStart = Int(nfe[node]), eEnd = Int(nfe[node + 1])
                    var next = -1
                    for e in eStart..<eEnd where Int(ep[e] >> 24) == target {
                        next = Int(ep[e] & 0xFF_FFFF)
                        break
                    }
                    if next < 0 { return false }
                    node = next
                }
                return true
            }
        }
        guard found else { return nil }
        let r = nodeSubRange[node]
        return (Int(UInt32(truncatingIfNeeded: r)), Int(UInt32(truncatingIfNeeded: r >> 32)))
    }

    func match(_ query: [UInt8], anyAccent: Bool) -> RankedWords.Match? {
        guard !query.isEmpty, !buckets.isEmpty else { return nil }
        var h: UInt64 = 0xcbf29ce484222325
        for b in query {
            h ^= UInt64(TypingDistance.plain(b))
            h = h &* 0x100000001b3
        }
        var slot = Int(h & UInt64(bucketMask))
        let queryCount = query.count
        var bestEntry = -1
        var bestScanRank = UInt32.max
        codes.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            offsets.withUnsafeBufferPointer { ob in
                buckets.withUnsafeBufferPointer { bb in
                    scanRank.withUnsafeBufferPointer { srb in
                        guard let op = ob.baseAddress, let bp = bb.baseAddress, let srp = srb.baseAddress else { return }
                        var probes = 0
                        while probes < buckets.count {
                            let slotEntry = bp[slot]
                            if slotEntry == 0 { break }
                            probes += 1
                            let entry = Int(slotEntry - 1)
                            let s = Int(op[entry]), e = Int(op[entry + 1])
                            guard e - s == queryCount else {
                                slot = (slot + 1) & bucketMask
                                continue
                            }
                            var ok = true
                            if anyAccent {
                                for k in 0..<queryCount {
                                    let wb = base[s + k], qb = query[k]
                                    if wb != qb, TypingDistance.plain(wb) != qb { ok = false; break }
                                }
                                if ok {
                                    let sr = srp[entry]
                                    if sr < bestScanRank { bestScanRank = sr; bestEntry = entry }
                                }
                            } else {
                                for k in 0..<queryCount where base[s + k] != query[k] { ok = false; break }
                                if ok { bestEntry = entry; break }
                            }
                            slot = (slot + 1) & bucketMask
                        }
                    }
                }
            }
        }
        return bestEntry >= 0 ? makeMatch(bestEntry) : nil
    }

    @inline(__always)
    private static func insertVisited(_ key: UInt32, state: inout VisitedBox.State) -> Bool {
        if state.used * 2 >= state.keys.count {
            let newCap = max(4_096, state.keys.count * 2)
            var newKeys = [UInt32](repeating: 0, count: newCap)
            var newGens = [UInt16](repeating: 0, count: newCap)
            let newMask = newCap - 1
            let gen = state.gen
            for i in state.keys.indices where state.gens[i] == gen {
                let k = state.keys[i]
                var idx = Int((k &* 2_654_435_761) >> 16) & newMask
                while newGens[idx] == gen { idx = (idx + 1) & newMask }
                newKeys[idx] = k
                newGens[idx] = gen
            }
            state.keys = newKeys
            state.gens = newGens
        }
        let mask = state.keys.count - 1
        let gen = state.gen
        var idx = Int((key &* 2_654_435_761) >> 16) & mask
        while state.gens[idx] == gen {
            if state.keys[idx] == key { return false }
            idx = (idx + 1) & mask
        }
        state.keys[idx] = key
        state.gens[idx] = gen
        state.used += 1
        return true
    }

    @inline(__always)
    private static func pushSlot(_ node: Int, _ pos: Int, _ slot: Int,
                                 state: inout VisitedBox.State,
                                 stackCount: inout Int, extra: inout [UInt32]) {
        let visitKey = (UInt32(node) << 2) | UInt32(slot)
        guard insertVisited(visitKey, state: &state) else { return }
        let k = (UInt32(node) << 10) | (UInt32(pos) << 2) | UInt32(slot)
        if stackCount < state.stack.count {
            state.stack[stackCount] = k
            stackCount += 1
        } else {
            extra.append(k)
        }
    }

    func oneSlipNeighbors(of typed: [UInt8]) -> [RankedWords.Match] {
        guard !typed.isEmpty, typed.count <= 200, count > 0 else { return [] }
        let plainTyped = typed.map(TypingDistance.plain)
        let n = plainTyped.count
        let matchedIndices: [Int] = plainTyped.withUnsafeBufferPointer { tptr -> [Int] in
            guard let tp = tptr.baseAddress else { return [] }
            return codes.withUnsafeBufferPointer { cbuf -> [Int] in
                guard let cp = cbuf.baseAddress else { return [] }
                return offsets.withUnsafeBufferPointer { obuf -> [Int] in
                    guard let op = obuf.baseAddress else { return [] }
                    return nodeFirstEdge.withUnsafeBufferPointer { nfeB -> [Int] in
                        guard let nfe = nfeB.baseAddress else { return [] }
                        return edges.withUnsafeBufferPointer { edgeB -> [Int] in
                            guard let edgeP = edgeB.baseAddress else { return [] }
                            return nodeTerm.withUnsafeBufferPointer { ntB -> [Int] in
                                guard let termP = ntB.baseAddress else { return [] }
                                return nodeDepth.withUnsafeBufferPointer { ndB -> [Int] in
                                    guard let nDepthP = ndB.baseAddress else { return [] }
                                    return visitedBox.lock.withLock { state -> [Int] in
                                        if state.keys.isEmpty {
                                            state.keys = [UInt32](repeating: 0, count: 4_096)
                                            state.gens = [UInt16](repeating: 0, count: 4_096)
                                            state.stack = [UInt32](repeating: 0, count: 4_096)
                                        }
                                        state.gen &+= 1
                                        if state.gen == 0 {
                                            state.gens = [UInt16](repeating: 0, count: state.gens.count)
                                            state.gen = 1
                                        }
                                        state.used = 0
                                        var stackCount = 0
                                        var extra: [UInt32] = []
                                        var mArr: [Int] = []
                                        mArr.reserveCapacity(64)

                                        @inline(__always)
                                        func emitNode(_ node: Int, _ depth: Int) {
                                            let pt = termP[node]
                                            let cnt = Int(pt >> 24)
                                            guard cnt > 0 else { return }
                                            var w = Int(pt & 0xFF_FFFF)
                                            let end = w + cnt
                                            while w < end {
                                                let ws = Int(op[w]), we = Int(op[w + 1])
                                                if we - ws == depth, we > ws,
                                                   TypingDistance.isOneSlipRaw(tp, n, cp.advanced(by: ws), we - ws) {
                                                    if !mArr.contains(w) { mArr.append(w) }
                                                }
                                                w += 1
                                            }
                                        }

                                        var curNode = 0
                                        var depth = 0
                                        while depth < n {
                                            let t = Int(tp[depth])
                                            let eStart = Int(nfe[curNode]), eEnd = Int(nfe[curNode + 1])
                                            if depth > 0 {
                                                Self.pushSlot(curNode, depth + 1, 0, state: &state, stackCount: &stackCount, extra: &extra)
                                                if depth < n + 1 {
                                                    for e in eStart..<eEnd {
                                                        let edge = edgeP[e]
                                                        let child = Int(edge & 0xFF_FFFF)
                                                        if Int(edge >> 24) != t {
                                                            Self.pushSlot(child, depth + 1, 1, state: &state, stackCount: &stackCount, extra: &extra)
                                                        }
                                                        Self.pushSlot(child, depth, 2, state: &state, stackCount: &stackCount, extra: &extra)
                                                    }
                                                }
                                                if depth + 1 < n {
                                                    let tNext = Int(tp[depth + 1])
                                                    for e1 in eStart..<eEnd where Int(edgeP[e1] >> 24) == tNext {
                                                        let child1 = Int(edgeP[e1] & 0xFF_FFFF)
                                                        let c1S = Int(nfe[child1]), c1E = Int(nfe[child1 + 1])
                                                        for e2 in c1S..<c1E where Int(edgeP[e2] >> 24) == t {
                                                            Self.pushSlot(Int(edgeP[e2] & 0xFF_FFFF), depth + 2, 1, state: &state, stackCount: &stackCount, extra: &extra)
                                                        }
                                                    }
                                                }
                                            }
                                            var nextNode = -1
                                            for e in eStart..<eEnd where Int(edgeP[e] >> 24) == t {
                                                nextNode = Int(edgeP[e] & 0xFF_FFFF)
                                                break
                                            }
                                            if nextNode < 0 { break }
                                            curNode = nextNode
                                            depth += 1
                                        }

                                        if depth == n {
                                            emitNode(curNode, n)
                                            let eStart = Int(nfe[curNode]), eEnd = Int(nfe[curNode + 1])
                                            for e in eStart..<eEnd {
                                                Self.pushSlot(Int(edgeP[e] & 0xFF_FFFF), n, 2, state: &state, stackCount: &stackCount, extra: &extra)
                                            }
                                        }

                                        while stackCount > 0 || !extra.isEmpty {
                                            let k: UInt32
                                            if !extra.isEmpty { k = extra.removeLast() } else { stackCount -= 1; k = state.stack[stackCount] }
                                            let pos = Int((k >> 2) & 0xFF)
                                            let slot = Int(k & 3)
                                            let node = Int(k >> 10)
                                            if pos == n {
                                                emitNode(node, Int(nDepthP[node]))
                                            } else {
                                                let t = Int(tp[pos])
                                                let eStart = Int(nfe[node]), eEnd = Int(nfe[node + 1])
                                                for e in eStart..<eEnd where Int(edgeP[e] >> 24) == t {
                                                    Self.pushSlot(Int(edgeP[e] & 0xFF_FFFF), pos + 1, slot, state: &state, stackCount: &stackCount, extra: &extra)
                                                }
                                            }
                                        }
                                        return mArr
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        let sortedIndices = matchedIndices.sorted { scanRank[$0] < scanRank[$1] }
        return sortedIndices.map(makeMatch)
    }
}

enum TouchBeamDecoder {
    private struct State {
        var node: Int32
        var edits: Int8
        var cost: Float
    }

    @inline(__always) static func priorNats(_ rank: Float) -> Double { Double(rank) * 0.6931471805599453 }

    /// Inserts into a sorted ascending layer capped at `limit`, deduplicating identical `(node, edits)`.
    private static func pushBounded(_ layer: inout [State], _ s: State, limit: Int) {
        for i in layer.indices where layer[i].node == s.node && layer[i].edits == s.edits {
            if s.cost >= layer[i].cost { return }
            layer.remove(at: i)
            break
        }
        if layer.count >= limit, layer.last.map({ s.cost >= $0.cost }) == true { return }
        var lo = 0, hi = layer.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if layer[mid].cost < s.cost { lo = mid + 1 } else { hi = mid }
        }
        layer.insert(s, at: lo)
        if layer.count > limit { layer.removeLast() }
    }

    static func decode(index: WordBeamIndex, typedLower: String, taps: [CGPoint], centers: [Character: CGPoint],
                       parameters: TouchBeamParameters = .default, limit: Int = 10) -> (literalSpatial: Double, matches: [TouchBeamMatch]) {
        let n = taps.count
        guard n >= 2, n <= 32, index.wordCount > 0, let typedCodes = TypingDistance.keys(typedLower),
              typedCodes.count == n else { return (0, []) }
        let sx = parameters.sigmaX, sy = parameters.sigmaY
        guard sx > 0, sy > 0 else { return (0, []) }

        // Flat contiguous `[n * 27]` spatial cost table (zero nested array allocations).
        var baseRel = [Double](repeating: .infinity, count: n * 27)
        var letterChoices = [[(code: Int, cost: Double)]](repeating: [], count: n)
        var centerX = [Double](repeating: .nan, count: 27)
        var centerY = [Double](repeating: .nan, count: 27)
        for code in 1...26 {
            let letter = Character(UnicodeScalar(UInt8(ascii: "a") + UInt8(code - 1)))
            if let c = centers[letter] { centerX[code] = Double(c.x); centerY[code] = Double(c.y) }
        }
        for i in 0..<n {
            let tx = Double(taps[i].x), ty = Double(taps[i].y)
            let rowOff = i * 27
            var best = Double.infinity
            for code in 1...26 {
                let cx = centerX[code]
                guard !cx.isNaN else { continue }
                let dx = (tx - cx) / sx
                let dy = (ty - centerY[code]) / sy
                let cost = 0.5 * (dx * dx + dy * dy)
                baseRel[rowOff + code] = cost
                if cost < best { best = cost }
            }
            guard best.isFinite else { return (0, []) }
            var choices: [(Int, Double)] = []
            choices.reserveCapacity(parameters.maxBranchLetters + 2)
            for code in 1...26 {
                let raw = baseRel[rowOff + code]
                guard raw.isFinite else { continue }
                let rel = raw - best
                baseRel[rowOff + code] = rel
                if rel <= parameters.maxTapCost {
                    choices.append((code, rel))
                }
            }
            choices.sort { $0.1 < $1.1 }
            if choices.count > parameters.maxBranchLetters {
                choices.removeLast(choices.count - parameters.maxBranchLetters)
            }
            guard !choices.isEmpty else { return (0, []) }
            letterChoices[i] = choices
        }

        var literalSpatial = 0.0
        for i in 0..<n {
            literalSpatial += baseRel[i * 27 + WordBeamIndex.baseCode(typedCodes[i])]
        }

        var extraTapCosts = [Double](repeating: parameters.insertionCost, count: n)
        for tap in 0..<n {
            guard let key = letterChoices[tap].first?.code else { continue }
            if (tap > 0 && letterChoices[tap - 1].first?.code == key)
                || (tap + 1 < n && letterChoices[tap + 1].first?.code == key) {
                extraTapCosts[tap] = parameters.insertionCost
            } else {
                let gap = letterChoices[tap].first(where: { $0.code != key })?.cost ?? parameters.maxTapCost
                extraTapCosts[tap] = parameters.insertionCost + min(4, gap)
            }
        }

        // Tap-indexed trie beam search: every transition advances `tap` by +1 or +2 (zero binary searches).
        var layers = [[State]](repeating: [], count: n + 1)
        layers[0] = [State(node: 0, edits: 0, cost: 0)]
        for tap in 0..<n {
            let layer = layers[tap]
            let choices = letterChoices[tap]
            for s in layer {
                let node = Int(s.node)
                let base = Double(s.cost)
                // 1. Direct spatial letter match/substitution.
                for choice in choices {
                    let next = index.child(of: node, byte: choice.code + 96)
                    if next >= 0 {
                        pushBounded(&layers[tap + 1],
                                    State(node: Int32(next), edits: s.edits, cost: Float(base + choice.cost)),
                                    limit: parameters.beamWidth)
                    }
                }
                guard Int(s.edits) < parameters.maxEdits else { continue }
                let e = s.edits + 1
                // 2. Extra tap (typed has an extra letter): stay at same trie node, advance tap.
                pushBounded(&layers[tap + 1],
                            State(node: s.node, edits: e, cost: Float(base + extraTapCosts[tap])),
                            limit: parameters.beamWidth)
                // 3. Skipped letter (word has an extra letter before this tap): walk real trie children, then match tap.
                index.forEachEdge(of: node) { _, skippedChild in
                    for choice in choices.prefix(3) {
                        let next = index.child(of: skippedChild, byte: choice.code + 96)
                        if next >= 0 {
                            pushBounded(&layers[tap + 1],
                                        State(node: Int32(next), edits: e,
                                              cost: Float(base + parameters.deletionCost + choice.cost)),
                                        limit: parameters.beamWidth)
                        }
                    }
                }
                // 4. Adjacent transposition (swap tap and tap + 1).
                if tap + 1 < n {
                    for aChoice in letterChoices[tap + 1].prefix(2) {
                        let mid = index.child(of: node, byte: aChoice.code + 96)
                        guard mid >= 0 else { continue }
                        for bChoice in choices.prefix(2) where bChoice.code != aChoice.code {
                            let next = index.child(of: mid, byte: bChoice.code + 96)
                            if next >= 0 {
                                pushBounded(&layers[tap + 2],
                                            State(node: Int32(next), edits: e,
                                                  cost: Float(base + aChoice.cost + bChoice.cost + parameters.transpositionCost)),
                                            limit: parameters.beamWidth)
                            }
                        }
                    }
                }
            }
        }

        var found: [(index: Int, approx: Double)] = []
        var sameLength: [(index: Int, approx: Double)] = []
        func record(_ list: inout [(index: Int, approx: Double)], _ word: Int, _ cost: Double, cap: Int) {
            for pos in list.indices where list[pos].index == word {
                if cost < list[pos].approx { list[pos].approx = cost }
                return
            }
            list.append((word, cost))
            if list.count > cap {
                list.sort { $0.approx < $1.approx }
                list.removeLast(list.count - cap)
            }
        }

        for s in layers[n] {
            let node = Int(s.node)
            let cost = Double(s.cost)
            for w in index.terminalRange(of: node) where index.isOffered(w) {
                if s.edits == 0 { record(&sameLength, w, cost, cap: 48) }
                record(&found, w, cost, cap: 48)
            }
            // Also allow one missing final letter when edit budget remains.
            if Int(s.edits) < parameters.maxEdits {
                let tailCost = cost + parameters.deletionCost
                index.forEachEdge(of: node) { _, child in
                    for w in index.terminalRange(of: child) where index.isOffered(w) {
                        record(&found, w, tailCost, cap: 48)
                    }
                }
            }
        }

        var pool: [Int] = []
        var seen = Set<Int>()
        for entry in (found + sameLength).sorted(by: { $0.approx < $1.approx }) where pool.count < 32 {
            if seen.insert(entry.index).inserted { pool.append(entry.index) }
        }
        guard !pool.isEmpty else { return (literalSpatial, []) }

        @inline(__always)
        func letterRel(tap: Int, byte: UInt8) -> Double {
            baseRel[tap * 27 + WordBeamIndex.baseCode(byte)] + (WordBeamIndex.isAccent(byte) ? parameters.accentCost : 0)
        }

        var dpPrevPrev = [Double](repeating: 0, count: 40)
        var dpPrev = [Double](repeating: 0, count: 40)
        var dpRow = [Double](repeating: 0, count: 40)

        func exactCost(_ wordIndex: Int) -> Double {
            index.withCodes(wordIndex) { slice in
                let m = slice.count
                let width = m + 1
                if dpPrev.count < width {
                    dpPrevPrev = [Double](repeating: 0, count: width)
                    dpPrev = [Double](repeating: 0, count: width)
                    dpRow = [Double](repeating: 0, count: width)
                }
                for j in 0..<width { dpPrev[j] = Double(j) * parameters.deletionCost }
                for i in 1...n {
                    dpRow[0] = Double(i) * parameters.insertionCost
                    let tapIdx = i - 1
                    for j in 1...m {
                        let byte = slice[j - 1]
                        let sub = dpPrev[j - 1] + letterRel(tap: tapIdx, byte: byte)
                        let del = dpPrev[j] + parameters.insertionCost
                        let ins = dpRow[j - 1] + parameters.deletionCost
                        var best = min(sub, del, ins)
                        if i > 1, j > 1 {
                            let prevByte = slice[j - 2]
                            let swap = dpPrevPrev[j - 2]
                                + letterRel(tap: tapIdx, byte: prevByte)
                                + letterRel(tap: tapIdx - 1, byte: byte)
                                + parameters.transpositionCost
                            best = min(best, swap)
                        }
                        dpRow[j] = best
                    }
                    swap(&dpPrevPrev, &dpPrev)
                    swap(&dpPrev, &dpRow)
                }
                return dpPrev[m]
            }
        }

        var scored: [TouchBeamMatch] = []
        scored.reserveCapacity(pool.count)
        for w in pool {
            let cost = exactCost(w)
            let peak: Double = index.withCodes(w) { slice in
                guard slice.count == n else { return .infinity }
                var maxPeak = 0.0
                for k in 0..<n {
                    let byte = slice[k]
                    let code = WordBeamIndex.baseCode(byte)
                    let typedBase = Int(typedCodes[k]) - Int(UInt8(ascii: "a")) + 1
                    if code != typedBase {
                        maxPeak = max(maxPeak, baseRel[k * 27 + code] + (WordBeamIndex.isAccent(byte) ? parameters.accentCost : 0))
                    }
                }
                return maxPeak
            }
            let word = index.exactString(w)
            if word.lowercased() == typedLower { continue }
            scored.append(TouchBeamMatch(word: word, rank: index.rank(w), spatialCost: cost, changedPeakCost: peak))
        }
        scored.sort { $0.spatialCost < $1.spatialCost }
        return (literalSpatial, Array(scored.prefix(limit)))
    }
}

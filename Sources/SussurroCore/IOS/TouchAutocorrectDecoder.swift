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

/// Tunables for spatial beam decoding. Coarse touch-channel parameters follow the noisy-channel
/// model validated in Hex's MIT `TypingDecoder` and touch-beam measurements; acceptance gates are
/// checked on held-out noisy taps with the real system spelling checker.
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
    var autoMargin = 3.0
    var maxMeanTapCost = 1.2
    var maxChangedTapCost = 2.5

    static let `default` = TouchBeamParameters()
}

struct TouchBeamMatch: Sendable {
    let word: String
    let rank: Float
    let spatialCost: Double
    /// Highest relative tap cost on a changed base letter; `.infinity` when lengths differ.
    let changedPeakCost: Double
}

/// One language's words in a single compact, value-type store:
/// - Contiguous Latin-1 code and UTF-8 arrays sorted by base-letter sequence for binary-search
///   prefix narrowing (`narrow`) without per-word allocations or tries.
/// - One base-hashed open-addressing bucket table for O(1) exact and accent-insensitive `match`.
/// - `scanRank` preserves the original line/octave scan order for exact tie-breaking.
/// - Every array is an `IndexColumn`, built here or mapped from the file an earlier launch saved.
struct WordBeamIndex: Sendable {
    private let utf8Pool: IndexColumn<UInt8>       // sorted exact UTF-8 spellings concatenated (preserves iPhone casing)
    private let count: Int
    private let codes: IndexColumn<UInt8>          // sorted exact Latin-1 lowercase codes concatenated
    private let offsets: IndexColumn<UInt32>       // count + 1 offsets into `codes`
    private let wordLoc: IndexColumn<UInt32>       // (utf8OffsetInSource << 8) | utf8ByteLength (< 2^24, < 256)
    private let ranks: IndexColumn<Float>          // log2 octave rank (unlisted for vulgar octave)
    private let flags: IndexColumn<UInt8>          // bit0 reviewed, bit1 vulgar, bit2 offered
    private let scanRank: IndexColumn<UInt32>      // position in original scan order within its plain-initial bucket
    private let buckets: IndexColumn<UInt32>       // base-hashed open-addressing slots (entry + 1; 0 = empty)
    private let bucketMask: Int

    // Packed flat trie over `plain` codes for direct-child prefix and neighbor traversal without binary searches.
    private let nodeFirstEdge: IndexColumn<UInt32> // nodeCount + 1 offsets into `edges`
    private let edges: IndexColumn<UInt32>         // (UInt32(sortByte) << 24) | childNode
    private let nodeDepth: IndexColumn<UInt8>      // trie path depth (word letter count) at node
    private let nodeTerm: IndexColumn<UInt32>      // (termCount << 24) | termLo; 0 termCount for non-terminal nodes
    private let nodeSubRange: IndexColumn<UInt64>  // low32 = subtree first word index, high32 = subtree end word index (+1)
    // Compact (first, last)-bucketed, rank-ordered unique collapsed glide paths (0...25) for SIMD swipe decoding.
    private let glideBucketOffsets: IndexColumn<UInt32>   // 677 offsets into `glidePathOffsets` (first * 26 + last)
    private let glidePathOffsets: IndexColumn<UInt32>     // pathCount + 1 offsets into `glidePaths`
    private let glidePaths: IndexColumn<UInt8>            // concatenated collapsed 0...25 letter paths
    private let glidePathMinRank: IndexColumn<Float>      // sequential minRank per unique path (eliminates 3-level pointer chase)
    private let glidePathWordOffsets: IndexColumn<UInt32> // pathCount + 1 offsets into `glideWordIndices`
    private let glideWordIndices: IndexColumn<UInt32>     // word indices sorted by (rank, scanRank) within each path
    private let visitedBox: VisitedBox

    /// Generation-stamped slot table: every `edits == 1` state on a trie node has `depth - pos` in {-1,0,+1},
    /// giving at most 3 states per node -> exact collision-free O(1) dedup with no hashing or probing.
    private final class VisitedBox: Sendable {
        let lock: Mutex<(stamps: [UInt8], stack: [UInt32], gen: UInt8)>
        init(stampCount: Int) {
            self.lock = Mutex((stamps: [UInt8](repeating: 0, count: stampCount),
                               stack: [UInt32](repeating: 0, count: 32_768), gen: 0))
        }
    }

    private static let sortByteTable: [UInt8] = {
        (0..<256).map { value -> UInt8 in
            let byte = UInt8(value)
            return byte == 0 ? 0 : TypingDistance.plain(byte)
        }
    }()

    private static let baseCodeTable: [UInt8] = {
        (0..<256).map { value -> UInt8 in
            let plain = TypingDistance.plain(UInt8(value))
            guard plain >= UInt8(ascii: "a"), plain <= UInt8(ascii: "z") else { return 0 }
            return plain - UInt8(ascii: "a") + 1
        }
    }()

    private static let accentTable: [Bool] = {
        (0..<256).map { value -> Bool in
            let byte = UInt8(value)
            let plain = TypingDistance.plain(byte)
            return plain >= UInt8(ascii: "a") && plain <= UInt8(ascii: "z") && byte != plain
        }
    }()

    static func baseCode(_ latin1: UInt8) -> Int { Int(baseCodeTable[Int(latin1)]) }
    static func isAccent(_ latin1: UInt8) -> Bool { accentTable[Int(latin1)] }

    private struct FinalParts {
        var codes: IndexColumn<UInt8>, offsets: IndexColumn<UInt32>, utf8Pool: IndexColumn<UInt8>, wordLoc: IndexColumn<UInt32>
        var ranks: IndexColumn<Float>, flags: IndexColumn<UInt8>, scanRank: IndexColumn<UInt32>
    }

    private struct TrieParts {
        var firstEdge: IndexColumn<UInt32>, edges: IndexColumn<UInt32>, depth: IndexColumn<UInt8>, term: IndexColumn<UInt32>
        var sub: IndexColumn<UInt64>
    }

    private struct GlideParts {
        var bucketOffsets: IndexColumn<UInt32>
        var pathOffsets: IndexColumn<UInt32>
        var paths: IndexColumn<UInt8>
        var pathMinRank: IndexColumn<Float>
        var pathWordOffsets: IndexColumn<UInt32>
        var wordIndices: IndexColumn<UInt32>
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
        let buckets = UnsafeMutablePointer<UInt32>.allocate(capacity: bucketCount)
        buckets.initialize(repeating: 0, count: bucketCount)
        Self.plainTable.withUnsafeBufferPointer { plB in
            parts.offsets.withUnsafeBufferPointer { oB in
                parts.codes.withUnsafeBufferPointer { cB in
                        let plP = plB.baseAddress!, op = oB.baseAddress!, cp = cB.baseAddress!, bp = buckets
                        for i in 0..<n {
                            let s = Int(op[i]), e = Int(op[i + 1])
                            var h: UInt64 = 0xcbf29ce484222325
                            for k in s..<e {
                                h ^= UInt64(plP[Int(cp[k])])
                                h = h &* 0x100000001b3
                            }
                            var place = Int(h & UInt64(mask))
                            while bp[place] != 0 {
                                let existing = Int(bp[place] - 1)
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
                            if bp[place] == 0 { bp[place] = UInt32(i + 1) }
                        }
                }
            }
        }
        self.buckets = IndexColumn(taking: buckets, count: bucketCount)
        self.bucketMask = mask

        let t = Self.buildTrie(codes: parts.codes, offsets: parts.offsets, count: n)
        self.nodeFirstEdge = t.firstEdge
        self.edges = t.edges
        self.nodeDepth = t.depth
        self.nodeTerm = t.term
        self.nodeSubRange = t.sub
        let g = Self.buildGlideIndex(codes: parts.codes, offsets: parts.offsets, ranks: parts.ranks,
                                     flags: parts.flags, scanRank: parts.scanRank, count: n)
        self.glideBucketOffsets = g.bucketOffsets
        self.glidePathOffsets = g.pathOffsets
        self.glidePaths = g.paths
        self.glidePathMinRank = g.pathMinRank
        self.glidePathWordOffsets = g.pathWordOffsets
        self.glideWordIndices = g.wordIndices
        self.visitedBox = VisitedBox(stampCount: t.depth.count * 3)
    }

    private static let plainTable: [UInt8] = (0..<256).map { TypingDistance.plain(UInt8($0)) }

    /// 4-pass 10-bit LSD radix sort on the upper 40-bit primary key (`packed >> 24`), preserving exact tie stability.
    private static func radixSortPacked(_ p: UnsafeMutablePointer<UInt64>, _ count: Int) {
        guard count > 1 else { return }
        let aux = UnsafeMutablePointer<UInt64>.allocate(capacity: count)
        defer { aux.deallocate() }
        var counts = [Int](repeating: 0, count: 1024)
        var src = p
        var dst = aux
        for pass in 0..<4 {
            let shift = UInt64(24 + pass * 10)
            counts.withUnsafeMutableBufferPointer { cBuf in
                let cp = cBuf.baseAddress!
                memset(cp, 0, 1024 * MemoryLayout<Int>.stride)
                for i in 0..<count {
                    cp[Int((src[i] >> shift) & 0x3FF)] += 1
                }
                var sum = 0
                for b in 0..<1024 {
                    let c = cp[b]
                    cp[b] = sum
                    sum += c
                }
                for i in 0..<count {
                    let val = src[i]
                    let bucket = Int((val >> shift) & 0x3FF)
                    let pos = cp[bucket]
                    cp[bucket] = pos + 1
                    dst[pos] = val
                }
            }
            swap(&src, &dst)
        }
        // 4 passes (even) guarantees the sorted result lives back in `p`.
    }

    /// Local staging buffers go out of scope on return, so init keeps only compact final arrays.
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
        baseCodeTable.withUnsafeBufferPointer { bcB in
            sortByteTable.withUnsafeBufferPointer { sbB in
                let bcP = bcB.baseAddress!, sbP = sbB.baseAddress!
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
                _ = bcP
            }
        }
        radixSortPacked(packed, m)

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
                    // Tiny exact tie-break insertion sort on indices (integer/pointer reads only).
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
            wordLoc: IndexColumn(taking: fLoc, count: m), ranks: IndexColumn(taking: fRank, count: m),
            flags: IndexColumn(taking: fFlags, count: m), scanRank: IndexColumn(taking: fScan, count: m)
        )
    }


    private static func buildTrie(codes: IndexColumn<UInt8>, offsets: IndexColumn<UInt32>, count: Int) -> TrieParts {
        let totalBytes = Int(offsets[count])
        let capNodes = max(totalBytes + 1, 64)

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
        let depthArr = UnsafeMutablePointer<UInt8>.allocate(capacity: capNodes)
        defer { depthArr.deallocate() }
        let lastNodeArr = UnsafeMutablePointer<Int32>.allocate(capacity: max(count, 1))
        defer { lastNodeArr.deallocate() }
        let curSB = UnsafeMutablePointer<UInt8>.allocate(capacity: 512)
        defer { curSB.deallocate() }
        let prevSB = UnsafeMutablePointer<UInt8>.allocate(capacity: 512)
        defer { prevSB.deallocate() }
        let pathBuf = UnsafeMutablePointer<Int32>.allocate(capacity: 512)
        defer { pathBuf.deallocate() }

        var edgeCount = 0, nodeCount = 1, prevLen = 0
        tmpHead[0] = -1
        tSubLo[0] = 0
        tSubHi[0] = 0
        depthArr[0] = 0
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
                            depthArr[newNode] = UInt8(d + 1)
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

        let firstEdge = UnsafeMutablePointer<UInt32>.allocate(capacity: nodeCount + 1)
        let packedEdges = UnsafeMutablePointer<UInt32>.allocate(capacity: max(edgeCount, 1))
        let sub = UnsafeMutablePointer<UInt64>.allocate(capacity: nodeCount)
        var eWrite = 0
        for u in 0..<nodeCount {
            firstEdge[u] = UInt32(eWrite)
            sub[u] = UInt64(tSubLo[u]) | (UInt64(tSubHi[u]) << 32)
            var e = tmpHead[u]
            while e != -1 {
                let idx = Int(e)
                packedEdges[eWrite] = (UInt32(tmpChar[idx]) << 24) | UInt32(bitPattern: tmpChild[idx]) & 0xFF_FFFF
                eWrite += 1
                e = tmpNext[idx]
            }
        }
        firstEdge[nodeCount] = UInt32(eWrite)

        // Terminal blocks: words sharing exact plain sequence are contiguous in codes and share lastNodeArr.
        let term = UnsafeMutablePointer<UInt32>.allocate(capacity: nodeCount)
        term.initialize(repeating: 0, count: nodeCount)
        var i = 0
        while i < count {
            let node = Int(lastNodeArr[i])
            if node < 0 { i += 1; continue }
            var j = i + 1
            while j < count, lastNodeArr[j] == Int32(node) { j += 1 }
            let groupCount = j - i
            precondition(groupCount <= 255, "too many spellings on one plain sequence")
            term[node] = (UInt32(groupCount) << 24) | UInt32(i)
            i = j
        }

        let depth = UnsafeMutablePointer<UInt8>.allocate(capacity: nodeCount)
        depth.initialize(from: depthArr, count: nodeCount)
        return TrieParts(
            firstEdge: IndexColumn(taking: firstEdge, count: nodeCount + 1),
            edges: IndexColumn(taking: packedEdges, count: edgeCount),
            depth: IndexColumn(taking: depth, count: nodeCount),
            term: IndexColumn(taking: term, count: nodeCount),
            sub: IndexColumn(taking: sub, count: nodeCount)
        )
    }

    /// Builds a compact `(first, last)`-bucketed index of unique collapsed 0...25 letter paths for offered words.
    /// Within each bucket, paths are sorted by minimum rank ascending so swipe decoding tightens its bound early
    /// and breaks out of the rest of each bucket as soon as `prior + bucketFloor >= limit`.
    private static func buildGlideIndex(
        codes: IndexColumn<UInt8>,
        offsets: IndexColumn<UInt32>,
        ranks: IndexColumn<Float>,
        flags: IndexColumn<UInt8>,
        scanRank: IndexColumn<UInt32>,
        count: Int
    ) -> GlideParts {
        let bucketCount = 676
        if count == 0 {
            let bOff = UnsafeMutablePointer<UInt32>.allocate(capacity: bucketCount + 1)
            bOff.initialize(repeating: 0, count: bucketCount + 1)
            let pOff = UnsafeMutablePointer<UInt32>.allocate(capacity: 1); pOff[0] = 0
            let pBytes = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
            let pMinR = UnsafeMutablePointer<Float>.allocate(capacity: 1)
            let pwOff = UnsafeMutablePointer<UInt32>.allocate(capacity: 1); pwOff[0] = 0
            let wIdx = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
            return GlideParts(
                bucketOffsets: IndexColumn(taking: bOff, count: bucketCount + 1),
                pathOffsets: IndexColumn(taking: pOff, count: 1),
                paths: IndexColumn(taking: pBytes, count: 0),
                pathMinRank: IndexColumn(taking: pMinR, count: 0),
                pathWordOffsets: IndexColumn(taking: pwOff, count: 1),
                wordIndices: IndexColumn(taking: wIdx, count: 0)
            )
        }

        let maxPathBytes = max(codes.count, 1)
        let rawPaths = UnsafeMutablePointer<UInt8>.allocate(capacity: maxPathBytes)
        defer { rawPaths.deallocate() }
        let entrySpan = UnsafeMutablePointer<UInt32>.allocate(capacity: count) // (pathOff << 6) | pathLen
        defer { entrySpan.deallocate() }
        let entryWord = UnsafeMutablePointer<UInt32>.allocate(capacity: count)
        defer { entryWord.deallocate() }
        let entryBucket = UnsafeMutablePointer<UInt16>.allocate(capacity: count)
        defer { entryBucket.deallocate() }
        var bucketCounts = [Int](repeating: 0, count: bucketCount)

        var offeredCount = 0
        var rawPathPos = 0
        plainTable.withUnsafeBufferPointer { plB in
            codes.withUnsafeBufferPointer { cB in
                offsets.withUnsafeBufferPointer { oB in
                    flags.withUnsafeBufferPointer { fB in
                        let plP = plB.baseAddress!, cp = cB.baseAddress!, op = oB.baseAddress!, fp = fB.baseAddress!
                        for w in 0..<count {
                            guard (fp[w] & 4) != 0 else { continue }
                            let s = Int(op[w]), e = Int(op[w + 1])
                            let pStart = rawPathPos
                            var pLen = 0
                            var lastLetter: UInt8 = 255
                            for k in s..<e {
                                let plain = plP[Int(cp[k])]
                                guard plain >= 97 && plain <= 122 else { continue }
                                let code = plain - 97
                                if code != lastLetter {
                                    if pLen < 63 {
                                        rawPaths[rawPathPos] = code
                                        rawPathPos += 1
                                        pLen += 1
                                    }
                                    lastLetter = code
                                }
                            }
                            if pLen < 2 {
                                rawPathPos = pStart
                                continue
                            }
                            let first = Int(rawPaths[pStart])
                            let last = Int(rawPaths[pStart + pLen - 1])
                            let b = first * 26 + last
                            entrySpan[offeredCount] = (UInt32(pStart) << 6) | UInt32(pLen)
                            entryWord[offeredCount] = UInt32(w)
                            entryBucket[offeredCount] = UInt16(b)
                            bucketCounts[b] += 1
                            offeredCount += 1
                        }
                    }
                }
            }
        }

        var bucketStart = [Int](repeating: 0, count: bucketCount + 1)
        for b in 0..<bucketCount { bucketStart[b + 1] = bucketStart[b] + bucketCounts[b] }

        let bucketedEntries = UnsafeMutablePointer<Int>.allocate(capacity: max(offeredCount, 1))
        defer { bucketedEntries.deallocate() }
        var writeCursor = bucketStart
        for idx in 0..<offeredCount {
            let b = Int(entryBucket[idx])
            bucketedEntries[writeCursor[b]] = idx
            writeCursor[b] += 1
        }

        // O(n) open-addressed FNV-1a deduplication per bucket (zero string-closure sort) + packed UInt64 rank sort.
        let outBucketOffsets = UnsafeMutablePointer<UInt32>.allocate(capacity: bucketCount + 1)
        let tmpPathStart = UnsafeMutablePointer<UInt32>.allocate(capacity: max(offeredCount, 1))
        defer { tmpPathStart.deallocate() }
        let tmpPathLen = UnsafeMutablePointer<UInt8>.allocate(capacity: max(offeredCount, 1))
        defer { tmpPathLen.deallocate() }
        let tmpHeadEntry = UnsafeMutablePointer<Int32>.allocate(capacity: max(offeredCount, 1))
        defer { tmpHeadEntry.deallocate() }
        let tmpNextEntry = UnsafeMutablePointer<Int32>.allocate(capacity: max(offeredCount, 1))
        defer { tmpNextEntry.deallocate() }
        let tmpWordCount = UnsafeMutablePointer<UInt32>.allocate(capacity: max(offeredCount, 1))
        defer { tmpWordCount.deallocate() }
        let tmpSortKey = UnsafeMutablePointer<UInt64>.allocate(capacity: max(offeredCount, 1))
        defer { tmpSortKey.deallocate() }
        let tmpOrder = UnsafeMutablePointer<UInt32>.allocate(capacity: max(offeredCount, 1))
        defer { tmpOrder.deallocate() }

        var maxBucketSize = 0
        for b in 0..<bucketCount {
            let sz = bucketStart[b + 1] - bucketStart[b]
            if sz > maxBucketSize { maxBucketSize = sz }
        }
        var htSize = 64
        while htSize < maxBucketSize * 2 { htSize <<= 1 }
        let htMask = htSize - 1
        let hashTable = UnsafeMutablePointer<Int32>.allocate(capacity: htSize)
        defer { hashTable.deallocate() }
        hashTable.initialize(repeating: -1, count: htSize)
        let usedSlots = UnsafeMutablePointer<Int32>.allocate(capacity: max(maxBucketSize, 1))
        defer { usedSlots.deallocate() }
        let bucketRankPacked = UnsafeMutablePointer<UInt64>.allocate(capacity: max(maxBucketSize, 1))
        defer { bucketRankPacked.deallocate() }

        var uniquePathCount = 0
        var totalPathBytes = 0

        ranks.withUnsafeBufferPointer { rB in
            scanRank.withUnsafeBufferPointer { srB in
                let rp = rB.baseAddress!, srp = srB.baseAddress!

                for b in 0..<bucketCount {
                    outBucketOffsets[b] = UInt32(uniquePathCount)
                    let lo = bucketStart[b], hi = bucketStart[b + 1]
                    guard lo < hi else { continue }
                    let baseGroup = uniquePathCount
                    var usedCount = 0

                    for pos in lo..<hi {
                        let eIdx = bucketedEntries[pos]
                        let span = entrySpan[eIdx]
                        let pOff = Int(span >> 6), pLen = Int(span & 0x3F)
                        var h: UInt64 = 0xcbf29ce484222325
                        var k = 0
                        while k < pLen {
                            h ^= UInt64(rawPaths[pOff + k])
                            h = h &* 0x100000001b3
                            k += 1
                        }
                        var slot = Int(h & UInt64(htMask))
                        var matchedGroup: Int32 = -1
                        while hashTable[slot] != -1 {
                            let g = Int(hashTable[slot])
                            if Int(tmpPathLen[g]) == pLen {
                                let gOff = Int(tmpPathStart[g])
                                var eq = true
                                var c = 0
                                while c < pLen {
                                    if rawPaths[gOff + c] != rawPaths[pOff + c] { eq = false; break }
                                    c += 1
                                }
                                if eq { matchedGroup = Int32(g); break }
                            }
                            slot = (slot + 1) & htMask
                        }
                        if matchedGroup >= 0 {
                            let g = Int(matchedGroup)
                            tmpNextEntry[eIdx] = tmpHeadEntry[g]
                            tmpHeadEntry[g] = Int32(eIdx)
                            tmpWordCount[g] += 1
                        } else {
                            let g = uniquePathCount
                            uniquePathCount += 1
                            hashTable[slot] = Int32(g)
                            usedSlots[usedCount] = Int32(slot)
                            usedCount += 1
                            tmpPathStart[g] = UInt32(pOff)
                            tmpPathLen[g] = UInt8(pLen)
                            tmpHeadEntry[g] = Int32(eIdx)
                            tmpNextEntry[eIdx] = -1
                            tmpWordCount[g] = 1
                            totalPathBytes += pLen
                        }
                    }

                    // Clear only touched slots in O(uniquePathsInBucket).
                    for u in 0..<usedCount { hashTable[Int(usedSlots[u])] = -1 }

                    let gCount = uniquePathCount - baseGroup
                    for offset in 0..<gCount {
                        let g = baseGroup + offset
                        var bestW = entryWord[Int(tmpHeadEntry[g])]
                        var bestR = rp[Int(bestW)]
                        var bestSR = srp[Int(bestW)]
                        if tmpWordCount[g] > 1 {
                            var cur = tmpNextEntry[Int(tmpHeadEntry[g])]
                            while cur != -1 {
                                let w = entryWord[Int(cur)]
                                let r = rp[Int(w)], sr = srp[Int(w)]
                                if r < bestR || (r == bestR && (sr < bestSR || (sr == bestSR && w < bestW))) {
                                    bestW = w; bestR = r; bestSR = sr
                                }
                                cur = tmpNextEntry[Int(cur)]
                            }
                        }
                        // Non-negative finite Float32 bitPattern preserves exact ascending rank order.
                        let rankBits = bestR >= 0 ? bestR.bitPattern : 0
                        tmpSortKey[g] = (UInt64(rankBits) << 32) | UInt64(bestW)
                        bucketRankPacked[offset] = (UInt64(rankBits) << 32) | UInt64(offset)
                    }

                    if gCount > 1 {
                        var slice = UnsafeMutableBufferPointer(start: bucketRankPacked, count: gCount)
                        slice.sort { a, b in
                            let ka = a >> 32, kb = b >> 32
                            if ka != kb { return ka < kb }
                            let ga = baseGroup + Int(a & 0xFFFF_FFFF)
                            let gb = baseGroup + Int(b & 0xFFFF_FFFF)
                            return tmpSortKey[ga] < tmpSortKey[gb]
                        }
                        for offset in 0..<gCount {
                            tmpOrder[baseGroup + offset] = UInt32(baseGroup + Int(bucketRankPacked[offset] & 0xFFFF_FFFF))
                        }
                    } else if gCount == 1 {
                        tmpOrder[baseGroup] = UInt32(baseGroup)
                    }
                }
            }
        }
        outBucketOffsets[bucketCount] = UInt32(uniquePathCount)

        let outPathOffsets = UnsafeMutablePointer<UInt32>.allocate(capacity: uniquePathCount + 1)
        let outPaths = UnsafeMutablePointer<UInt8>.allocate(capacity: max(totalPathBytes, 1))
        let outPathMinRank = UnsafeMutablePointer<Float>.allocate(capacity: max(uniquePathCount, 1))
        let outPathWordOffsets = UnsafeMutablePointer<UInt32>.allocate(capacity: uniquePathCount + 1)
        let outWordIndices = UnsafeMutablePointer<UInt32>.allocate(capacity: max(offeredCount, 1))

        var pWrite = 0
        var wWrite = 0
        ranks.withUnsafeBufferPointer { rB in
            scanRank.withUnsafeBufferPointer { srB in
                let rp = rB.baseAddress!, srp = srB.baseAddress!
                for idx in 0..<uniquePathCount {
                    let g = Int(tmpOrder[idx])
                    outPathOffsets[idx] = UInt32(pWrite)
                    let pOff = Int(tmpPathStart[g]), pLen = Int(tmpPathLen[g])
                    memcpy(outPaths + pWrite, rawPaths + pOff, pLen)
                    pWrite += pLen

                    outPathWordOffsets[idx] = UInt32(wWrite)
                    let wStart = wWrite
                    var cur = tmpHeadEntry[g]
                    while cur != -1 {
                        outWordIndices[wWrite] = entryWord[Int(cur)]
                        wWrite += 1
                        cur = tmpNextEntry[Int(cur)]
                    }
                    // Tiny insertion sort for homograph groups (typically 2-3 spellings sharing one path).
                    if wWrite - wStart > 1 {
                        for k in (wStart + 1)..<wWrite {
                            let val = outWordIndices[k]
                            let rv = rp[Int(val)], srv = srp[Int(val)]
                            var p = k - 1
                            while p >= wStart {
                                let w = outWordIndices[p]
                                let rw = rp[Int(w)], srw = srp[Int(w)]
                                let less = rv < rw || (rv == rw && (srv < srw || (srv == srw && val < w)))
                                if !less { break }
                                outWordIndices[p + 1] = w
                                p -= 1
                            }
                            outWordIndices[p + 1] = val
                        }
                    }
                    outPathMinRank[idx] = rp[Int(outWordIndices[wStart])]
                }
                outPathOffsets[uniquePathCount] = UInt32(pWrite)
                outPathWordOffsets[uniquePathCount] = UInt32(wWrite)
            }
        }

        return GlideParts(
            bucketOffsets: IndexColumn(taking: outBucketOffsets, count: bucketCount + 1),
            pathOffsets: IndexColumn(taking: outPathOffsets, count: uniquePathCount + 1),
            paths: IndexColumn(taking: outPaths, count: pWrite),
            pathMinRank: IndexColumn(taking: outPathMinRank, count: uniquePathCount),
            pathWordOffsets: IndexColumn(taking: outPathWordOffsets, count: uniquePathCount + 1),
            wordIndices: IndexColumn(taking: outWordIndices, count: wWrite)
        )
    }

    /// Exposes raw mmap-backed glide index pointers for zero-allocation SIMD swipe decoding.
    @inline(__always)
    func withGlideBuffers<R>(
        _ body: (
            _ bucketOffsets: UnsafeBufferPointer<UInt32>,
            _ pathOffsets: UnsafeBufferPointer<UInt32>,
            _ paths: UnsafeBufferPointer<UInt8>,
            _ pathMinRank: UnsafeBufferPointer<Float>,
            _ pathWordOffsets: UnsafeBufferPointer<UInt32>,
            _ wordIndices: UnsafeBufferPointer<UInt32>,
            _ ranks: UnsafeBufferPointer<Float>
        ) -> R
    ) -> R {
        glideBucketOffsets.withUnsafeBufferPointer { bOff in
            glidePathOffsets.withUnsafeBufferPointer { pOff in
                glidePaths.withUnsafeBufferPointer { pBytes in
                    glidePathMinRank.withUnsafeBufferPointer { pMinR in
                        glidePathWordOffsets.withUnsafeBufferPointer { pwOff in
                            glideWordIndices.withUnsafeBufferPointer { wIdx in
                                ranks.withUnsafeBufferPointer { rBuf in
                                    body(bOff, pOff, pBytes, pMinR, pwOff, wIdx, rBuf)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Exposes raw flat-trie pointers for direct zero-binary-search touch beam traversal.
    @inline(__always)
    func withTrieBuffers<R>(
        _ body: (
            _ firstEdge: UnsafeBufferPointer<UInt32>,
            _ edges: UnsafeBufferPointer<UInt32>,
            _ term: UnsafeBufferPointer<UInt32>,
            _ flags: UnsafeBufferPointer<UInt8>
        ) -> R
    ) -> R {
        nodeFirstEdge.withUnsafeBufferPointer { fe in
            edges.withUnsafeBufferPointer { ed in
                nodeTerm.withUnsafeBufferPointer { tm in
                    flags.withUnsafeBufferPointer { fl in
                        body(fe, ed, tm, fl)
                    }
                }
            }
        }
    }

    /// The order of `write` and `init(_:)`.
    func write(to file: inout KeyboardIndexFile.Writer) {
        func put<T>(_ column: IndexColumn<T>) { column.withUnsafeBufferPointer { file.append($0) } }
        put(utf8Pool); put(codes); put(offsets); put(wordLoc); put(ranks); put(flags); put(scanRank); put(buckets)
        put(nodeFirstEdge); put(edges); put(nodeDepth); put(nodeTerm); put(nodeSubRange)
        put(glideBucketOffsets); put(glidePathOffsets); put(glidePaths); put(glidePathMinRank); put(glidePathWordOffsets); put(glideWordIndices)
    }

    /// Nil unless the arrays fit the file and each other. The file’s checksum vouches for their contents.
    init?(_ file: inout KeyboardIndexFile.Reader) {
        guard let utf8Pool: IndexColumn<UInt8> = file.column(), let codes: IndexColumn<UInt8> = file.column(),
              let offsets: IndexColumn<UInt32> = file.column(), let wordLoc: IndexColumn<UInt32> = file.column(),
              let ranks: IndexColumn<Float> = file.column(), let flags: IndexColumn<UInt8> = file.column(),
              let scanRank: IndexColumn<UInt32> = file.column(), let buckets: IndexColumn<UInt32> = file.column(),
              let firstEdge: IndexColumn<UInt32> = file.column(), let edges: IndexColumn<UInt32> = file.column(),
              let depth: IndexColumn<UInt8> = file.column(), let term: IndexColumn<UInt32> = file.column(),
              let sub: IndexColumn<UInt64> = file.column(),
              let gBuckets: IndexColumn<UInt32> = file.column(), let gPathOff: IndexColumn<UInt32> = file.column(),
              let gPaths: IndexColumn<UInt8> = file.column(), let gMinRank: IndexColumn<Float> = file.column(),
              let gWordOff: IndexColumn<UInt32> = file.column(), let gWords: IndexColumn<UInt32> = file.column() else { return nil }
        let words = wordLoc.count, nodes = depth.count
        let glidePathCount = gPathOff.count - 1
        guard let words32 = UInt32(exactly: words),
              let glidePathCount32 = UInt32(exactly: glidePathCount),
              let gPathsCount32 = UInt32(exactly: gPaths.count),
              let gWordsCount32 = UInt32(exactly: gWords.count),
              offsets.count == words + 1, ranks.count == words, flags.count == words, scanRank.count == words,
              offsets[words] == codes.count, buckets.count >= 16, buckets.count & (buckets.count - 1) == 0,
              nodes > 0, firstEdge.count == nodes + 1, term.count == nodes, sub.count == nodes,
              firstEdge[nodes] == edges.count,
              gBuckets.count == 677, gMinRank.count == glidePathCount, gWordOff.count == glidePathCount + 1,
              gBuckets[0] == 0, gBuckets[676] == glidePathCount32,
              gPathOff[0] == 0, gPathOff[glidePathCount] == gPathsCount32,
              gWordOff[0] == 0, gWordOff[glidePathCount] == gWordsCount32 else { return nil }
        let utf8Count = utf8Pool.count
        let wordLocValid = wordLoc.withUnsafeBufferPointer { wlB in
            for loc in wlB {
                if Int(loc >> 8) + Int(loc & 0xFF) > utf8Count { return false }
            }
            return true
        }
        guard wordLocValid else { return nil }
        let glideValid = gBuckets.withUnsafeBufferPointer { bB in
            gPathOff.withUnsafeBufferPointer { poB in
                gPaths.withUnsafeBufferPointer { pbB in
                    gMinRank.withUnsafeBufferPointer { mrB in
                        gWordOff.withUnsafeBufferPointer { woB in
                            gWords.withUnsafeBufferPointer { wiB in
                                ranks.withUnsafeBufferPointer { rB in
                                    for b in pbB where b >= 26 { return false }
                                    for w in wiB where w >= words32 { return false }
                                    for b in 0..<676 {
                                        let pLo = bB[b], pHi = bB[b + 1]
                                        if pHi < pLo || pHi > glidePathCount32 { return false }
                                        let expFirst = UInt8(b / 26), expLast = UInt8(b % 26)
                                        var prevMinRank = -Float.infinity
                                        var p = Int(pLo)
                                        let pEnd = Int(pHi)
                                        while p < pEnd {
                                            let ps = poB[p], pe = poB[p + 1]
                                            if pe < ps || pe - ps < 2 || pe > gPathsCount32 { return false }
                                            if pbB[Int(ps)] != expFirst || pbB[Int(pe - 1)] != expLast { return false }
                                            let ws = woB[p], we = woB[p + 1]
                                            if we <= ws || we > gWordsCount32 { return false }
                                            let mr = mrB[p]
                                            if !mr.isFinite || mr < prevMinRank { return false }
                                            let firstWordRank = rB[Int(wiB[Int(ws)])]
                                            if mr != firstWordRank { return false }
                                            prevMinRank = mr
                                            p += 1
                                        }
                                    }
                                    return true
                                }
                            }
                        }
                    }
                }
            }
        }
        guard glideValid else { return nil }
        self.utf8Pool = utf8Pool
        self.count = codes.isEmpty ? 0 : words
        self.codes = codes
        self.offsets = offsets
        self.wordLoc = wordLoc
        self.ranks = ranks
        self.flags = flags
        self.scanRank = scanRank
        self.buckets = buckets
        self.bucketMask = buckets.count - 1
        self.nodeFirstEdge = firstEdge
        self.edges = edges
        self.nodeDepth = depth
        self.nodeTerm = term
        self.nodeSubRange = sub
        self.glideBucketOffsets = gBuckets
        self.glidePathOffsets = gPathOff
        self.glidePaths = gPaths
        self.glidePathMinRank = gMinRank
        self.glidePathWordOffsets = gWordOff
        self.glideWordIndices = gWords
        self.visitedBox = VisitedBox(stampCount: nodes * 3)
    }

    @inline(__always) func length(_ i: Int) -> Int { Int(offsets[i + 1] - offsets[i]) }

    func narrow(_ lo: Int, _ hi: Int, depth: Int, byte: Int) -> (Int, Int) {
        var a = lo, b = hi, c = a, d = hi
        offsets.withUnsafeBufferPointer { ob in
            codes.withUnsafeBufferPointer { cb in
                let op = ob.baseAddress!, cp = cb.baseAddress!
                while a < b {
                    let mid = (a + b) >> 1
                    let start = Int(op[mid])
                    let sc = depth < Int(op[mid + 1]) - start ? Int(Self.sortByteTable[Int(cp[start + depth])]) : 0
                    if sc < byte { a = mid + 1 } else { b = mid }
                }
                c = a; d = hi
                while c < d {
                    let mid = (c + d) >> 1
                    let start = Int(op[mid])
                    let sc = depth < Int(op[mid + 1]) - start ? Int(Self.sortByteTable[Int(cp[start + depth])]) : 0
                    if sc <= byte { c = mid + 1 } else { d = mid }
                }
            }
        }
        return (a, c)
    }

    func exactString(_ i: Int) -> String {
        let packed = wordLoc[i]
        let off = Int(packed >> 8), len = Int(packed & 0xFF)
        return utf8Pool.withUnsafeBufferPointer { buf -> String in
            guard let base = buf.baseAddress else { return "" }
            return String(decoding: UnsafeBufferPointer(start: base + off, count: len), as: UTF8.self)
        }
    }

    func codeSlice(_ i: Int) -> Slice<UnsafeBufferPointer<UInt8>> {
        codes[Int(offsets[i])..<Int(offsets[i + 1])]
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
        for k in 0..<query.count {
            let wb = codes[s + k], qb = query[k]
            if wb != qb, TypingDistance.plain(wb) != qb { return false }
        }
        return true
    }

    func triePrefixRange(of typed: [UInt8]) -> (Int, Int)? {
        var node = 0
        for b in typed {
            let target = Int(TypingDistance.plain(b))
            let eStart = Int(nodeFirstEdge[node]), eEnd = Int(nodeFirstEdge[node + 1])
            var next = -1
            for e in eStart..<eEnd where Int(edges[e] >> 24) == target {
                next = Int(edges[e] & 0xFF_FFFF)
                break
            }
            if next < 0 { return nil }
            node = next
        }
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
                let op = ob.baseAddress!
                var probes = 0
                while probes < buckets.count {
                    let slotEntry = buckets[slot]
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
                            let sr = scanRank[entry]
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
        return bestEntry >= 0 ? makeMatch(bestEntry) : nil
    }

    @inline(__always)
    private static func pushSlot(_ node: Int, _ pos: Int, _ slot: Int,
                                 stamps: UnsafeMutablePointer<UInt8>, gen: UInt8,
                                 sp: UnsafeMutablePointer<UInt32>, stackCap: Int, stackCount: inout Int,
                                 extra: inout [UInt32]) {
        let idx = node * 3 + slot
        if stamps[idx] == gen { return }
        stamps[idx] = gen
        let k = (UInt32(node) << 10) | (UInt32(pos) << 2) | UInt32(slot)
        if stackCount < stackCap {
            sp[stackCount] = k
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
                                    state.gen &+= 1
                                    if state.gen == 0 {
                                        state.stamps = [UInt8](repeating: 0, count: state.stamps.count)
                                        state.gen = 1
                                    }
                                    let gen = state.gen
                                    return state.stamps.withUnsafeMutableBufferPointer { sb -> [Int] in
                                        guard let stamps = sb.baseAddress else { return [] }
                                        return state.stack.withUnsafeMutableBufferPointer { stb -> [Int] in
                                            guard let sp = stb.baseAddress else { return [] }
                                            let stackCap = stb.count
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
                                                    Self.pushSlot(curNode, depth + 1, 0, stamps: stamps, gen: gen, sp: sp, stackCap: stackCap, stackCount: &stackCount, extra: &extra)
                                                    if depth < n + 1 {
                                                        for e in eStart..<eEnd {
                                                            let edge = edgeP[e]
                                                            let child = Int(edge & 0xFF_FFFF)
                                                            if Int(edge >> 24) != t {
                                                                Self.pushSlot(child, depth + 1, 1, stamps: stamps, gen: gen, sp: sp, stackCap: stackCap, stackCount: &stackCount, extra: &extra)
                                                            }
                                                            Self.pushSlot(child, depth, 2, stamps: stamps, gen: gen, sp: sp, stackCap: stackCap, stackCount: &stackCount, extra: &extra)
                                                        }
                                                    }
                                                    if depth + 1 < n {
                                                        let tNext = Int(tp[depth + 1])
                                                        for e1 in eStart..<eEnd where Int(edgeP[e1] >> 24) == tNext {
                                                            let child1 = Int(edgeP[e1] & 0xFF_FFFF)
                                                            let c1S = Int(nfe[child1]), c1E = Int(nfe[child1 + 1])
                                                            for e2 in c1S..<c1E where Int(edgeP[e2] >> 24) == t {
                                                                Self.pushSlot(Int(edgeP[e2] & 0xFF_FFFF), depth + 2, 1, stamps: stamps, gen: gen, sp: sp, stackCap: stackCap, stackCount: &stackCount, extra: &extra)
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
                                                    Self.pushSlot(Int(edgeP[e] & 0xFF_FFFF), n, 2, stamps: stamps, gen: gen, sp: sp, stackCap: stackCap, stackCount: &stackCount, extra: &extra)
                                                }
                                            }

                                            while stackCount > 0 || !extra.isEmpty {
                                                let k: UInt32
                                                if !extra.isEmpty { k = extra.removeLast() } else { stackCount -= 1; k = sp[stackCount] }
                                                let pos = Int((k >> 2) & 0xFF)
                                                let slot = Int(k & 3)
                                                let node = Int(k >> 10)
                                                if pos == n {
                                                    emitNode(node, Int(nDepthP[node]))
                                                } else {
                                                    let t = Int(tp[pos])
                                                    let eStart = Int(nfe[node]), eEnd = Int(nfe[node + 1])
                                                    for e in eStart..<eEnd where Int(edgeP[e] >> 24) == t {
                                                        Self.pushSlot(Int(edgeP[e] & 0xFF_FFFF), pos + 1, slot, stamps: stamps, gen: gen, sp: sp, stackCap: stackCap, stackCount: &stackCount, extra: &extra)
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
            }
        }
        let sortedIndices = matchedIndices.sorted { scanRank[$0] < scanRank[$1] }
        return sortedIndices.map(makeMatch)
    }
}

enum TouchBeamDecoder {
    private struct State {
        var node: Int32
        var tap: Int16
        var edits: Int8
        var cost: Float
    }

    @inline(__always) static func priorNats(_ rank: Float) -> Double { Double(rank) * 0.6931471805599453 }

    /// Max-heap bounded to `limit` lowest-cost states: O(1) reject when worse than heap root, O(log K) sift, zero memmove.
    @inline(__always)
    private static func pushBounded(_ heap: inout [State], _ s: State, limit: Int) {
        if heap.count < limit {
            heap.append(s)
            var idx = heap.count - 1
            while idx > 0 {
                let parent = (idx - 1) >> 1
                if heap[parent].cost < heap[idx].cost {
                    heap.swapAt(parent, idx)
                    idx = parent
                } else {
                    break
                }
            }
            return
        }
        guard s.cost < heap[0].cost else { return }
        heap[0] = s
        var idx = 0
        while true {
            let left = (idx << 1) + 1
            if left >= limit { break }
            var largest = left
            let right = left + 1
            if right < limit, heap[right].cost > heap[left].cost { largest = right }
            if heap[largest].cost > heap[idx].cost {
                heap.swapAt(idx, largest)
                idx = largest
            } else {
                break
            }
        }
    }

    private static let alphabetChars: [Character] = Array("abcdefghijklmnopqrstuvwxyz")

    static func decode(index: WordBeamIndex, typedLower: String, taps: [CGPoint], centers: [Character: CGPoint],
                       parameters: TouchBeamParameters = .default, limit: Int = 10) -> (literalSpatial: Double, matches: [TouchBeamMatch]) {
        let n = taps.count
        guard n >= 2, n <= 32, index.wordCount > 0, let typedCodes = TypingDistance.keys(typedLower),
              typedCodes.count == n else { return (0, []) }
        let sx = parameters.sigmaX, sy = parameters.sigmaY
        guard sx > 0, sy > 0 else { return (0, []) }
        let invSx = 1.0 / sx, invSy = 1.0 / sy

        // Extract the 26 key centers once so the inner tap loop never constructs Character or hashes Dictionary.
        var centerX = [Double](repeating: 0, count: 27)
        var centerY = [Double](repeating: 0, count: 27)
        var hasCenter = [Bool](repeating: false, count: 27)
        for code in 1...26 {
            if let c = centers[alphabetChars[code - 1]] {
                centerX[code] = Double(c.x)
                centerY[code] = Double(c.y)
                hasCenter[code] = true
            }
        }

        var baseRel = [Double](repeating: 0, count: n * 27)
        var letterChoices = [[(code: Int, cost: Double)]](repeating: [], count: n)
        var raw = [Double](repeating: .infinity, count: 27)
        for i in 0..<n {
            let tx = Double(taps[i].x), ty = Double(taps[i].y)
            var best = Double.infinity
            for code in 1...26 {
                guard hasCenter[code] else { raw[code] = .infinity; continue }
                let dx = (tx - centerX[code]) * invSx
                let dy = (ty - centerY[code]) * invSy
                let v = 0.5 * (dx * dx + dy * dy)
                raw[code] = v
                if v < best { best = v }
            }
            if !best.isFinite { best = 0 }
            let rowOff = i * 27
            var choices: [(Int, Double)] = []
            choices.reserveCapacity(parameters.maxBranchLetters + 2)
            for code in 1...26 where raw[code].isFinite {
                let rel = raw[code] - best
                baseRel[rowOff + code] = rel
                if rel <= parameters.maxTapCost {
                    choices.append((code, rel))
                }
            }
            if choices.isEmpty { return (0, []) }
            choices.sort { $0.1 < $1.1 }
            if choices.count > parameters.maxBranchLetters {
                choices.removeLast(choices.count - parameters.maxBranchLetters)
            }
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

        // Direct flat-trie traversal indexed by monotonic `step = nodeDepth + skippedTaps`:
        // - normal tap match: node -> child, tap+1, step+1
        // - skipped letter (word has extra letter): node -> child, tap, edits+1, step+1
        // - extra tap (insertion): node unchanged, tap+1, edits+1, step+1
        // - transposition: node -> child1 -> child2, tap+2, edits+1, step+2
        let maxStep = n + parameters.maxEdits + 1
        var layers = [[State]](repeating: [], count: maxStep + 2)
        for i in layers.indices { layers[i].reserveCapacity(parameters.beamWidth + 1) }
        layers[0].append(State(node: 0, tap: 0, edits: 0, cost: 0))
        var found: [(index: Int, approx: Double)] = []
        var sameLength: [(index: Int, approx: Double)] = []
        found.reserveCapacity(49)
        sameLength.reserveCapacity(49)

        @inline(__always)
        func record(_ list: inout [(index: Int, approx: Double)], _ word: Int, _ cost: Double, cap: Int) {
            for pos in list.indices where list[pos].index == word {
                if cost < list[pos].approx { list[pos].approx = cost }
                return
            }
            if list.count >= cap {
                var worstPos = 0
                var worstVal = list[0].approx
                for pos in 1..<list.count where list[pos].approx > worstVal {
                    worstVal = list[pos].approx
                    worstPos = pos
                }
                if cost >= worstVal { return }
                list[worstPos] = (word, cost)
                return
            }
            list.append((word, cost))
        }

        let beamWidth = parameters.beamWidth
        let maxEdits = parameters.maxEdits
        let delCost = parameters.deletionCost
        let transpCost = parameters.transpositionCost

        index.withTrieBuffers { feB, edB, tmB, flB in
            guard let nfe = feB.baseAddress, let edgeP = edB.baseAddress,
                  let termP = tmB.baseAddress, let flagP = flB.baseAddress else { return }

            // O(1) direct lookup table for the root node's 26 outgoing letter edges.
            var rootChild = (Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1),
                             Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1),
                             Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1), Int32(-1),
                             Int32(-1), Int32(-1))
            withUnsafeMutablePointer(to: &rootChild) { rcTuple in
                rcTuple.withMemoryRebound(to: Int32.self, capacity: 26) { rootPtr in
                    let rStart = Int(nfe[0]), rEnd = Int(nfe[1])
                    var re = rStart
                    while re < rEnd {
                        let packed = edgeP[re]
                        let ch = Int(packed >> 24) - 97
                        if ch >= 0 && ch < 26 { rootPtr[ch] = Int32(packed & 0xFF_FFFF) }
                        re += 1
                    }

                    @inline(__always)
                    func childOf(_ node: Int, targetByte: Int) -> Int32 {
                        if node == 0 {
                            let idx = targetByte - 97
                            return (idx >= 0 && idx < 26) ? rootPtr[idx] : -1
                        }
                        let eStart = Int(nfe[node]), eEnd = Int(nfe[node + 1])
                        var e = eStart
                        while e < eEnd {
                            let packed = edgeP[e]
                            if Int(packed >> 24) == targetByte {
                                return Int32(packed & 0xFF_FFFF)
                            }
                            e += 1
                        }
                        return -1
                    }

                    for step in 0...maxStep {
                        let layer = layers[step]
                        guard !layer.isEmpty else { continue }
                        for s in layer {
                            let node = Int(s.node), tap = Int(s.tap)
                            if tap == n {
                                let pt = termP[node]
                                let cnt = Int(pt >> 24)
                                if cnt > 0 {
                                    var w = Int(pt & 0xFF_FFFF)
                                    let wEnd = w + cnt
                                    while w < wEnd {
                                        if (flagP[w] & 4) != 0 {
                                            if s.edits == 0 { record(&sameLength, w, Double(s.cost), cap: 48) }
                                            record(&found, w, Double(s.cost), cap: 48)
                                        }
                                        w += 1
                                    }
                                }
                                continue
                            }
                            guard step < maxStep else { continue }
                            let base = Double(s.cost)
                            let choices = letterChoices[tap]
                            for choice in choices {
                                let child = childOf(node, targetByte: choice.code + 96)
                                if child >= 0 {
                                    pushBounded(&layers[step + 1],
                                                State(node: child, tap: Int16(tap + 1), edits: s.edits, cost: Float(base + choice.cost)),
                                                limit: beamWidth)
                                }
                            }
                            guard Int(s.edits) < maxEdits else { continue }
                            let e = s.edits + 1
                            let skipLimit = min(3, choices.count)
                            for idx in 0..<skipLimit {
                                let child = childOf(node, targetByte: choices[idx].code + 96)
                                if child >= 0 {
                                    pushBounded(&layers[step + 1],
                                                State(node: child, tap: Int16(tap), edits: e, cost: Float(base + delCost)),
                                                limit: beamWidth)
                                }
                            }
                            pushBounded(&layers[step + 1],
                                        State(node: s.node, tap: Int16(tap + 1), edits: e, cost: Float(base + extraTapCosts[tap])),
                                        limit: beamWidth)
                            if tap + 1 < n, step + 2 <= maxStep {
                                let nextChoices = letterChoices[tap + 1]
                                let aLim = min(2, nextChoices.count), bLim = min(2, choices.count)
                                for ai in 0..<aLim {
                                    let aChoice = nextChoices[ai]
                                    let child1 = childOf(node, targetByte: aChoice.code + 96)
                                    guard child1 >= 0 else { continue }
                                    for bi in 0..<bLim {
                                        let bChoice = choices[bi]
                                        guard bChoice.code != aChoice.code else { continue }
                                        let child2 = childOf(Int(child1), targetByte: bChoice.code + 96)
                                        guard child2 >= 0 else { continue }
                                        pushBounded(&layers[step + 2],
                                                    State(node: child2, tap: Int16(tap + 2), edits: e,
                                                          cost: Float(base + aChoice.cost + bChoice.cost + transpCost)),
                                                    limit: beamWidth)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        var pool: [Int] = []
        pool.reserveCapacity(32)
        var seen = Set<Int>()
        seen.reserveCapacity(48)
        let approxSorted = (found + sameLength).sorted { $0.approx < $1.approx }
        for entry in approxSorted where pool.count < 32 {
            if seen.insert(entry.index).inserted { pool.append(entry.index) }
        }

        @inline(__always)
        func letterRel(tap: Int, byte: UInt8) -> Double {
            baseRel[tap * 27 + WordBeamIndex.baseCode(byte)] + (WordBeamIndex.isAccent(byte) ? parameters.accentCost : 0)
        }

        var prevPrev = [Double](repeating: 0, count: 40)
        var prev = [Double](repeating: 0, count: 40)
        var row = [Double](repeating: 0, count: 40)

        func exactCost(_ slice: Slice<UnsafeBufferPointer<UInt8>>) -> Double {
            let m = slice.count
            if m == n {
                var sum = 0.0
                var k = 0
                for byte in slice {
                    sum += letterRel(tap: k, byte: byte)
                    k += 1
                }
                return sum
            }
            let width = m + 1
            if prevPrev.count < width {
                prevPrev = [Double](repeating: 0, count: width)
                prev = [Double](repeating: 0, count: width)
                row = [Double](repeating: 0, count: width)
            }
            for j in 0..<width { prev[j] = Double(j) * parameters.deletionCost }
            let startIdx = slice.startIndex
            for i in 1...n {
                row[0] = Double(i) * parameters.insertionCost
                let tapIdx = i - 1
                for j in 1...m {
                    let byte = slice[startIdx + j - 1]
                    let sub = prev[j - 1] + letterRel(tap: tapIdx, byte: byte)
                    let del = prev[j] + parameters.insertionCost
                    let ins = row[j - 1] + parameters.deletionCost
                    var best = min(sub, del, ins)
                    if i > 1, j > 1 { best = min(best, prevPrev[j - 2] + parameters.transpositionCost) }
                    row[j] = best
                }
                let tmp = prevPrev; prevPrev = prev; prev = row; row = tmp
            }
            return prev[m]
        }

        var scored: [TouchBeamMatch] = []
        scored.reserveCapacity(pool.count)
        for w in pool {
            let slice = index.codeSlice(w)
            let cost = exactCost(slice)
            var peak = Double.infinity
            if slice.count == n {
                peak = 0
                var k = 0
                for byte in slice {
                    let code = WordBeamIndex.baseCode(byte)
                    let typedBase = Int(typedCodes[k]) - Int(UInt8(ascii: "a")) + 1
                    if code != typedBase {
                        peak = max(peak, baseRel[k * 27 + code])
                    }
                    k += 1
                }
            }
            let word = index.exactString(w)
            if KeyboardAutocorrectEngine.fastLower(word) == typedLower { continue }
            scored.append(TouchBeamMatch(word: word, rank: index.rank(w), spatialCost: cost, changedPeakCost: peak))
        }
        scored.sort { $0.spatialCost < $1.spatialCost }
        return (literalSpatial, Array(scored.prefix(limit)))
    }
}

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
    var accentCost = 1.0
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
        self.visitedBox = VisitedBox(stampCount: t.depth.count * 3)
    }

    private static let plainTable: [UInt8] = (0..<256).map { TypingDistance.plain(UInt8($0)) }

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

    /// The order of `write` and `init(_:)`.
    func write(to file: inout KeyboardIndexFile.Writer) {
        func put<T>(_ column: IndexColumn<T>) { column.withUnsafeBufferPointer { file.append($0) } }
        put(utf8Pool); put(codes); put(offsets); put(wordLoc); put(ranks); put(flags); put(scanRank); put(buckets)
        put(nodeFirstEdge); put(edges); put(nodeDepth); put(nodeTerm); put(nodeSubRange)
    }

    /// Nil unless the arrays fit the file and each other. The file’s checksum vouches for their contents.
    init?(_ file: inout KeyboardIndexFile.Reader) {
        guard let utf8Pool: IndexColumn<UInt8> = file.column(), let codes: IndexColumn<UInt8> = file.column(),
              let offsets: IndexColumn<UInt32> = file.column(), let wordLoc: IndexColumn<UInt32> = file.column(),
              let ranks: IndexColumn<Float> = file.column(), let flags: IndexColumn<UInt8> = file.column(),
              let scanRank: IndexColumn<UInt32> = file.column(), let buckets: IndexColumn<UInt32> = file.column(),
              let firstEdge: IndexColumn<UInt32> = file.column(), let edges: IndexColumn<UInt32> = file.column(),
              let depth: IndexColumn<UInt8> = file.column(), let term: IndexColumn<UInt32> = file.column(),
              let sub: IndexColumn<UInt64> = file.column() else { return nil }
        let words = wordLoc.count, nodes = depth.count
        guard offsets.count == words + 1, ranks.count == words, flags.count == words, scanRank.count == words,
              offsets[words] == codes.count, buckets.count >= 16, buckets.count & (buckets.count - 1) == 0,
              nodes > 0, firstEdge.count == nodes + 1, term.count == nodes, sub.count == nodes,
              firstEdge[nodes] == edges.count else { return nil }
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
        var lo: Int32
        var hi: Int32
        var tap: Int16
        var edits: Int8
        var cost: Float
    }

    @inline(__always) static func priorNats(_ rank: Float) -> Double { Double(rank) * 0.6931471805599453 }

    /// Inserts into a sorted ascending layer capped at `limit` (identical top-K set to append+sort+prefix, O(1) bound).
    private static func pushBounded(_ layer: inout [State], _ s: State, limit: Int) {
        if layer.count >= limit {
            if layer.last.map({ s.cost >= $0.cost }) == true { return }
        }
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

        var baseRel = [[Double]](repeating: [Double](repeating: 0, count: 27), count: n)
        var letterChoices = [[(code: Int, cost: Double)]](repeating: [], count: n)
        for i in 0..<n {
            var raw = [Double](repeating: .infinity, count: 27)
            for code in 1...26 {
                let letter = Character(UnicodeScalar(UInt8(ascii: "a") + UInt8(code - 1)))
                guard let center = centers[letter] else { continue }
                let dx = Double(taps[i].x - center.x) / sx
                let dy = Double(taps[i].y - center.y) / sy
                raw[code] = 0.5 * (dx * dx + dy * dy)
            }
            let best = raw.dropFirst().min() ?? 0
            var choices: [(Int, Double)] = []
            for code in 1...26 where raw[code].isFinite {
                let rel = raw[code] - best
                baseRel[i][code] = rel
            }
            for code in 1...26 where raw[code].isFinite && baseRel[i][code] <= parameters.maxTapCost {
                choices.append((code, baseRel[i][code]))
            }
            choices.sort { $0.1 < $1.1 }
            if choices.count > parameters.maxBranchLetters {
                choices.removeLast(choices.count - parameters.maxBranchLetters)
            }
            letterChoices[i] = choices
        }
        guard letterChoices.allSatisfy({ !$0.isEmpty }) else { return (0, []) }

        var literalSpatial = 0.0
        for (i, codeByte) in typedCodes.enumerated() {
            literalSpatial += baseRel[i][WordBeamIndex.baseCode(codeByte)]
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

        let maxDepth = n + parameters.maxEdits + 2
        var layers = [[State]](repeating: [], count: maxDepth + 2)
        layers[0] = [State(lo: 0, hi: Int32(index.wordCount), tap: 0, edits: 0, cost: 0)]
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

        for depth in 0...maxDepth {
            let layer = layers[depth]
            for s in layer {
                let lo = Int(s.lo), hi = Int(s.hi), tap = Int(s.tap)
                if tap == n {
                    if hi > lo {
                        for w in lo..<hi where index.length(w) == depth && index.isOffered(w) {
                            if s.edits == 0 { record(&sameLength, w, Double(s.cost), cap: 48) }
                            record(&found, w, Double(s.cost), cap: 48)
                        }
                    }
                    continue
                }
                guard depth < maxDepth else { continue }
                let base = Double(s.cost)
                for choice in letterChoices[tap] {
                    let (a, b) = index.narrow(lo, hi, depth: depth, byte: choice.code + 96)
                    if a < b {
                        pushBounded(&layers[depth + 1],
                                    State(lo: Int32(a), hi: Int32(b), tap: Int16(tap + 1), edits: s.edits, cost: Float(base + choice.cost)),
                                    limit: parameters.beamWidth)
                    }
                }
                guard Int(s.edits) < parameters.maxEdits else { continue }
                let e = s.edits + 1
                // Letter the finger skipped (word has an extra letter): narrow over plausible letters only (top branch choices).
                for choice in letterChoices[tap].prefix(3) {
                    let (a, b) = index.narrow(lo, hi, depth: depth, byte: choice.code + 96)
                    if a < b {
                        pushBounded(&layers[depth + 1],
                                    State(lo: Int32(a), hi: Int32(b), tap: Int16(tap), edits: e, cost: Float(base + parameters.deletionCost)),
                                    limit: parameters.beamWidth)
                    }
                }
                pushBounded(&layers[depth + 1],
                            State(lo: s.lo, hi: s.hi, tap: Int16(tap + 1), edits: e, cost: Float(base + extraTapCosts[tap])),
                            limit: parameters.beamWidth)
                if tap + 1 < n, depth + 2 <= maxDepth {
                    for aChoice in letterChoices[tap + 1].prefix(2) {
                        let (lo2, hi2) = index.narrow(lo, hi, depth: depth, byte: aChoice.code + 96)
                        guard lo2 < hi2 else { continue }
                        for bChoice in letterChoices[tap].prefix(2) where bChoice.code != aChoice.code {
                            let (lo3, hi3) = index.narrow(lo2, hi2, depth: depth + 1, byte: bChoice.code + 96)
                            guard lo3 < hi3 else { continue }
                            pushBounded(&layers[depth + 2],
                                        State(lo: Int32(lo3), hi: Int32(hi3), tap: Int16(tap + 2), edits: e,
                                              cost: Float(base + aChoice.cost + bChoice.cost + parameters.transpositionCost)),
                                        limit: parameters.beamWidth)
                        }
                    }
                }
            }
        }

        var pool: [Int] = []
        var seen = Set<Int>()
        let approxSorted = (found + sameLength).sorted { $0.approx < $1.approx }
        for entry in approxSorted where pool.count < 32 {
            if seen.insert(entry.index).inserted { pool.append(entry.index) }
        }

        func letterRel(tap: Int, byte: UInt8) -> Double {
            baseRel[tap][WordBeamIndex.baseCode(byte)] + (WordBeamIndex.isAccent(byte) ? parameters.accentCost : 0)
        }

        func exactCost(_ wordIndex: Int) -> Double {
            let slice = index.codeSlice(wordIndex)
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
            var prevPrev = [Double](repeating: 0, count: width)
            var prev = (0..<width).map { Double($0) * parameters.deletionCost }
            var row = [Double](repeating: 0, count: width)
            for i in 1...n {
                row[0] = Double(i) * parameters.insertionCost
                let tapIdx = i - 1
                for j in 1...m {
                    let byte = slice[slice.index(slice.startIndex, offsetBy: j - 1)]
                    let sub = prev[j - 1] + letterRel(tap: tapIdx, byte: byte)
                    let del = prev[j] + parameters.insertionCost
                    let ins = row[j - 1] + parameters.deletionCost
                    var best = min(sub, del, ins)
                    if i > 1, j > 1 { best = min(best, prevPrev[j - 2] + parameters.transpositionCost) }
                    row[j] = best
                }
                (prevPrev, prev, row) = (prev, row, prevPrev)
            }
            return prev[m]
        }

        var scored: [TouchBeamMatch] = []
        for w in pool {
            let slice = index.codeSlice(w)
            let cost = exactCost(w)
            var peak = Double.infinity
            if slice.count == n {
                peak = 0
                var k = 0
                for byte in slice {
                    let code = WordBeamIndex.baseCode(byte)
                    let typedBase = Int(typedCodes[k]) - Int(UInt8(ascii: "a")) + 1
                    if code != typedBase {
                        peak = max(peak, baseRel[k][code] + (WordBeamIndex.isAccent(byte) ? parameters.accentCost : 0))
                    }
                    k += 1
                }
            }
            let word = index.exactString(w)
            if word.lowercased() == typedLower { continue }
            scored.append(TouchBeamMatch(word: word, rank: index.rank(w), spatialCost: cost, changedPeakCost: peak))
        }
        scored.sort { $0.spatialCost < $1.spatialCost }
        return (literalSpatial, Array(scored.prefix(limit)))
    }
}

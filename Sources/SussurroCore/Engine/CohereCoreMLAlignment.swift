import Accelerate
import CoreML
import Foundation

/// Word timestamp alignment pipeline for `CohereCoreMLActor`, adapted from
/// `WhisperNotesHQ/cohere-transcribe-2-nano-coreml` (Apache 2.0):
/// sparse BF16 CTC projection (`NanoCTC.bf16`), Viterbi forced alignment (`1x`/`2x`),
/// and ordered boundary DP refinement (`NanoBoundary`).

/// Half-open interval in 10 ms mel frames (`0...3504`).
public struct CohereCoreMLSpan: Equatable, Sendable {
    public let start: Int
    public let end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

/// Word unit prepared for forced alignment; `text` retains punctuation/OOV decorations
/// while `anchorText` and `labels` carry the acoustic CTC alignment target.
public struct CohereCoreMLTargetWord: Equatable, Sendable {
    public var text: String
    public let anchorText: String
    public let leadingSpace: Bool
    public let labels: [Int]

    public init(text: String, anchorText: String, leadingSpace: Bool, labels: [Int]) {
        self.text = text
        self.anchorText = anchorText
        self.leadingSpace = leadingSpace
        self.labels = labels
    }
}

/// Restricted BPE alignment vocabulary matching `ctc_vocab.json` and `tokenizer.json` merges.
public struct CohereCoreMLTimingVocabulary: Sendable {
    public static let blank = 14_964

    private struct TokenizerFile: Decodable {
        struct BPE: Decodable {
            let vocab: [String: Int]
            let merges: [MergeEntry]

            enum MergeEntry: Decodable {
                case pair([String])
                case line(String)

                init(from decoder: Decoder) throws {
                    let single = try decoder.singleValueContainer()
                    if let arr = try? single.decode([String].self) {
                        self = .pair(arr)
                    } else {
                        self = .line(try single.decode(String.self))
                    }
                }

                var parts: [String] {
                    switch self {
                    case let .pair(arr): arr
                    case let .line(str): str.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
                    }
                }
            }
        }
        let model: BPE
    }

    private struct Pair: Hashable, Sendable {
        let left: Int
        let right: Int
    }

    private struct Merge: Sendable {
        let rank: Int
        let result: Int
    }

    private let alphabet: [String: Int]
    private let rules: [Pair: Merge]

    public init(ctcVocabURL: URL, tokenizerURL: URL) throws {
        let decoder = JSONDecoder()
        let rows = try decoder.decode([String].self, from: Data(contentsOf: ctcVocabURL))
        let tokFile = try decoder.decode(TokenizerFile.self, from: Data(contentsOf: tokenizerURL))
        let merges = tokFile.model.merges.map(\.parts)
        try self.init(rows: rows, decoderVocab: tokFile.model.vocab, merges: merges, validateFullTable: true)
    }

    public init(
        rows: [String],
        decoderVocab: [String: Int],
        merges: [[String]],
        validateFullTable: Bool = true
    ) throws {
        if validateFullTable {
            guard rows.count == Self.blank,
                  rows.first == "<unk>",
                  !rows.contains("\u{2581}"),
                  Set(rows).count == rows.count,
                  (0...255).allSatisfy({ rows[$0 + 1] == String(format: "<0x%02X>", $0) }) else {
                throw CohereCoreMLRuntimeError.alignmentFailed("Incompatible CTC class table")
            }
        }
        var ids = ["\u{2581}": Self.blank]
        for (i, label) in rows.enumerated() where decoderVocab[label] != nil {
            ids[label] = i
        }
        var pairs = [Pair: Merge]()
        pairs.reserveCapacity(merges.count)
        for (rank, merge) in merges.enumerated() {
            guard merge.count == 2 else {
                throw CohereCoreMLRuntimeError.alignmentFailed("Invalid BPE merge rule")
            }
            guard let a = ids[merge[0]],
                  let b = ids[merge[1]],
                  let id = ids[merge[0] + merge[1]] else {
                continue
            }
            pairs[Pair(left: a, right: b)] = Merge(rank: rank, result: id)
        }
        if validateFullTable {
            guard ids.count == 14_716, pairs.count == 21_107 else {
                throw CohereCoreMLRuntimeError.alignmentFailed("Unexpected alignment tokenizer version")
            }
        }
        self.alphabet = ids
        self.rules = pairs
    }

    /// NFKC compatibility composition + POSIX case folding + punctuation removal,
    /// preserving a decimal point only when both neighbors are numeric.
    public static func normalized(_ word: String) -> String {
        let folded = word.precomposedStringWithCompatibilityMapping
            .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let input = Array(folded.unicodeScalars)
        func isNumber(_ index: Int) -> Bool {
            guard input.indices.contains(index) else { return false }
            let c = input[index].properties.generalCategory
            return c == .decimalNumber || c == .otherNumber
        }
        var result = ""
        for (i, u) in input.enumerated() {
            if u == "." || u == "\u{066B}" {
                if isNumber(i - 1) && isNumber(i + 1) { result.append(".") }
                continue
            }
            switch u.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .letterNumber, .otherNumber:
                result.unicodeScalars.append(u)
            default:
                break
            }
        }
        return result.precomposedStringWithCompatibilityMapping
    }

    public func labels(for token: String) -> [Int] {
        var ids = [Self.blank]
        for u in Self.normalized(token).unicodeScalars {
            if let id = alphabet[String(u)] {
                ids.append(id)
            } else {
                // CTC byte labels are 1...256, independent of decoder IDs.
                ids.append(contentsOf: String(u).utf8.map { Int($0) + 1 })
            }
        }
        // Leftmost tie-breaking over short per-word label lists.
        while ids.count >= 2 {
            var best = Int.max
            var offset = 0
            var replacement = 0
            for i in 1..<ids.count {
                let pair = Pair(left: ids[i - 1], right: ids[i])
                if let rule = rules[pair], rule.rank < best {
                    best = rule.rank
                    offset = i
                    replacement = rule.result
                }
            }
            if best == Int.max { break }
            ids[offset - 1] = replacement
            ids.remove(at: offset)
        }
        return ids.filter { $0 != Self.blank }
    }

    public static func perPiece(language: String, text: String) -> Bool {
        guard language == "auto" else {
            return language == "zh" || language == "ja"
        }
        var majority = 0
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
                break
            default:
                continue
            }
            switch scalar.value {
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
                 0xF900...0xFAFF, 0xFF66...0xFF9F, 0x20000...0x2A6DF, 0x2A700...0x2CEAF,
                 0x2F800...0x2FA1F:
                majority += 1
            default:
                majority -= 1
            }
        }
        return majority > 0
    }

    public func targets(text: String, language: String) -> [CohereCoreMLTargetWord] {
        targets(
            CohereCoreMLTranscript(pieces: [.init(text: text, fromBytes: false)]),
            language: language
        )
    }

    public func targets(_ transcript: CohereCoreMLTranscript, language: String) -> [CohereCoreMLTargetWord] {
        let byPiece = Self.perPiece(language: language, text: transcript.text)
        let units = byPiece ? transcript.pieces : [.init(text: transcript.text, fromBytes: false)]
        var result: [CohereCoreMLTargetWord] = []
        var prefix = ""
        var space = false

        for unit in units {
            var fragment = ""
            func finish() {
                guard !fragment.isEmpty else { return }
                let ids = unit.fromBytes ? [] : labels(for: fragment)
                if ids.isEmpty {
                    if result.isEmpty {
                        prefix += (space && !prefix.isEmpty ? " " : "") + fragment
                    } else {
                        result[result.count - 1].text += (space ? " " : "") + fragment
                    }
                } else {
                    let surface = prefix + (space && !prefix.isEmpty ? " " : "") + fragment
                    result.append(CohereCoreMLTargetWord(
                        text: surface,
                        anchorText: fragment,
                        leadingSpace: space && !result.isEmpty,
                        labels: ids
                    ))
                    prefix = ""
                }
                fragment = ""
                space = false
            }
            for scalar in unit.text.unicodeScalars {
                if scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value) {
                    finish()
                    space = true
                } else {
                    fragment.unicodeScalars.append(scalar)
                }
            }
            finish()
        }
        return result
    }
}

/// Sparse BF16 CTC projection (`NanoCTC.bf16`): materializes only requested transcript classes + blank.
public struct CohereCoreMLSparseProjection: Sendable {
    private let data: Data
    private let rows: Int
    private let width: Int

    public init(url: URL, rows: Int = CohereCoreMLTimingVocabulary.blank + 1, width: Int = 768) throws {
        let mapped = try Data(contentsOf: url, options: .mappedIfSafe)
        try self.init(data: mapped, rows: rows, width: width)
    }

    public init(data: Data, rows: Int = CohereCoreMLTimingVocabulary.blank + 1, width: Int = 768) throws {
        guard (2...14_965).contains(rows),
              (1...768).contains(width),
              data.count == 2 * rows * (width + 1) else {
            throw CohereCoreMLRuntimeError.invalidResourceSize("NanoCTC.bf16")
        }
        self.data = data
        self.rows = rows
        self.width = width
    }

    public func logits(_ input: [Float], classes: [Int]) throws -> [Float] {
        let frames = input.count / width
        let count = classes.count
        guard input.count == frames * width,
              (1...438).contains(frames),
              input.allSatisfy(\.isFinite),
              (2...rows).contains(count),
              classes.allSatisfy({ (0..<rows).contains($0) }),
              Set(classes).count == count else {
            throw CohereCoreMLRuntimeError.alignmentFailed("Invalid sparse projection request")
        }
        // Unpack BF16 rows contiguously into [count, width] (zero strided transpose) and validate finiteness via exponent mask.
        var wRows = [Float](repeating: 0, count: count * width)
        var bias = [Float](repeating: 0, count: count)
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            try wRows.withUnsafeMutableBufferPointer { wBuf in
                try bias.withUnsafeMutableBufferPointer { bBuf in
                    guard let wp = wBuf.baseAddress, let bp = bBuf.baseAddress else { return }
                    for (i, id) in classes.enumerated() {
                        let rowByteStart = id * (width + 1) * 2
                        let dstRow = wp + i * width
                        var c = 0
                        let limit = width & ~3
                        let expMask = SIMD4<UInt16>(repeating: 0x7F80)
                        while c < limit {
                            let h = base.loadUnaligned(fromByteOffset: rowByteStart + c * 2, as: SIMD4<UInt16>.self)
                            let hLE = SIMD4<UInt16>(
                                UInt16(littleEndian: h[0]), UInt16(littleEndian: h[1]),
                                UInt16(littleEndian: h[2]), UInt16(littleEndian: h[3])
                            )
                            if any((hLE & expMask) .== expMask) {
                                throw CohereCoreMLRuntimeError.alignmentFailed("Invalid BF16 weight or bias")
                            }
                            let bits = SIMD4<UInt32>(
                                UInt32(hLE[0]) << 16, UInt32(hLE[1]) << 16,
                                UInt32(hLE[2]) << 16, UInt32(hLE[3]) << 16
                            )
                            let f = unsafeBitCast(bits, to: SIMD4<Float>.self)
                            dstRow[c] = f[0]
                            dstRow[c + 1] = f[1]
                            dstRow[c + 2] = f[2]
                            dstRow[c + 3] = f[3]
                            c += 4
                        }
                        while c < width {
                            let h = UInt16(littleEndian: base.loadUnaligned(fromByteOffset: rowByteStart + c * 2, as: UInt16.self))
                            if (h & 0x7F80) == 0x7F80 {
                                throw CohereCoreMLRuntimeError.alignmentFailed("Invalid BF16 weight or bias")
                            }
                            dstRow[c] = Float(bitPattern: UInt32(h) << 16)
                            c += 1
                        }
                        let bh = UInt16(littleEndian: base.loadUnaligned(fromByteOffset: rowByteStart + width * 2, as: UInt16.self))
                        if (bh & 0x7F80) == 0x7F80 {
                            throw CohereCoreMLRuntimeError.alignmentFailed("Invalid BF16 weight or bias")
                        }
                        bp[i] = Float(bitPattern: UInt32(bh) << 16)
                    }
                }
            }
        }
        var wTransposed = [Float](repeating: 0, count: width * count)
        var scores = [Float](repeating: 0, count: frames * count)
        input.withUnsafeBufferPointer { inBuf in
            wRows.withUnsafeBufferPointer { wBuf in
                wTransposed.withUnsafeMutableBufferPointer { wtBuf in
                    bias.withUnsafeBufferPointer { bBuf in
                        scores.withUnsafeMutableBufferPointer { sBuf in
                            guard let a = inBuf.baseAddress, let b = wBuf.baseAddress,
                                  let bt = wtBuf.baseAddress, let bp = bBuf.baseAddress,
                                  let s = sBuf.baseAddress else { return }
                            vDSP_mtrans(b, 1, bt, 1, vDSP_Length(width), vDSP_Length(count))
                            vDSP_mmul(
                                a, 1,
                                bt, 1,
                                s, 1,
                                vDSP_Length(frames),
                                vDSP_Length(count),
                                vDSP_Length(width)
                            )
                            let vCount = vDSP_Length(count)
                            for t in 0..<frames {
                                let row = s + t * count
                                vDSP_vadd(row, 1, bp, 1, row, 1, vCount)
                            }
                        }
                    }
                }
            }
        }
        let allFinite = scores.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            let total = scores.count
            var i = 0
            let limit = total & ~3
            let expMask = SIMD4<UInt32>(repeating: 0x7F80_0000)
            while i < limit {
                let v = base.loadUnaligned(fromByteOffset: i * 4, as: SIMD4<UInt32>.self)
                if any((v & expMask) .== expMask) { return false }
                i += 4
            }
            while i < total {
                let bits = base.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
                if (bits & 0x7F80_0000) == 0x7F80_0000 { return false }
                i += 1
            }
            return true
        }
        guard allFinite else {
            throw CohereCoreMLRuntimeError.alignmentFailed("Non-finite CTC score")
        }
        return scores
    }
}

/// Sparse CTC Viterbi alignment over encoder frames (1x or 2x frame expansion).
public enum CohereCoreMLCTC: Sendable {
    public static func copies(labels: [Int], frames: Int) -> Int? {
        guard !labels.isEmpty, (1...438).contains(frames) else { return nil }
        var need = labels.count
        for i in labels.indices.dropFirst() where labels[i] == labels[i - 1] {
            need += 1
        }
        if need <= frames { return 1 }
        return need <= 2 * frames ? 2 : nil
    }

    public static func viterbi(
        _ scores: [Float],
        columns: Int,
        targets: [Int],
        copies: Int
    ) throws -> [CohereCoreMLSpan] {
        guard columns >= 2,
              scores.count.isMultiple(of: columns),
              (1...438).contains(scores.count / columns),
              scores.allSatisfy(\.isFinite),
              targets.allSatisfy({ $0 > 0 && $0 < columns }),
              Self.copies(labels: targets, frames: scores.count / columns) == copies else {
            throw CohereCoreMLRuntimeError.alignmentFailed("Invalid sparse CTC inputs")
        }
        let step = 8 / copies
        let frames = scores.count / columns * copies
        let states = 2 * targets.count + 1
        let emitted = (0..<states).map { $0.isMultiple(of: 2) ? 0 : targets[$0 / 2] }
        var trace = [UInt8](repeating: 0, count: frames * states)
        var prev = [Double](repeating: -.infinity, count: states)
        var curr = prev
        prev[0] = 0
        for t in 0..<frames {
            let row = t / copies * columns
            for s in 0..<states {
                var from = s
                if s >= 1, prev[s - 1] > prev[from] { from = s - 1 }
                if s >= 3, emitted[s] != 0, emitted[s] != emitted[s - 2],
                   prev[s - 2] > prev[from] {
                    from = s - 2
                }
                curr[s] = prev[from] + Double(scores[row + emitted[s]])
                trace[t * states + s] = UInt8(s - from)
            }
            swap(&prev, &curr)
        }
        var state = states - 2
        if prev[state + 1] > prev[state] { state += 1 }
        guard prev[state].isFinite else {
            throw CohereCoreMLRuntimeError.alignmentFailed("CTC has no complete path")
        }
        var spans = [CohereCoreMLSpan](repeating: CohereCoreMLSpan(start: 0, end: 0), count: targets.count)
        for t in (0..<frames).reversed() {
            if emitted[state] != 0 {
                let i = state / 2
                spans[i] = CohereCoreMLSpan(start: t * step, end: max((t + 1) * step, spans[i].end))
            }
            state -= Int(trace[t * states + state])
        }
        guard state == 0, spans.allSatisfy({ $0.end > $0.start }) else {
            throw CohereCoreMLRuntimeError.alignmentFailed("Invalid CTC backtrace")
        }
        return spans
    }
}

/// Ordered boundary DP refinement over 10 ms `NanoBoundary` logits.
public enum CohereCoreMLBoundaries: Sendable {
    public static let radius = 48
    public static let minDuration = 6
    public static let penalty = 0.05

    private struct Node {
        let frame: Int
        let score: Double
        let parent: Int
    }

    public static func refine(_ anchors: [CohereCoreMLSpan], logits: [Float]) throws -> [CohereCoreMLSpan]? {
        guard !logits.isEmpty,
              logits.count.isMultiple(of: 2),
              logits.allSatisfy(\.isFinite),
              anchors.allSatisfy({ $0.start >= 0 && $0.start < $0.end && $0.end <= 438 * 8 }) else {
            throw CohereCoreMLRuntimeError.alignmentFailed("Invalid boundary inputs")
        }
        if anchors.isEmpty { return [] }
        let n = logits.count / 2
        if anchors.count * minDuration > n { return nil }
        let evidence = logits.map { value -> Double in
            let x = Double(value)
            return min(x, 0) - log1p(exp(-abs(x)))
        }
        var layers: [[Node]] = []
        layers.reserveCapacity(2 * anchors.count)

        for index in 0..<(2 * anchors.count) {
            let channel = index % 2
            let word = anchors[index / 2]
            let center = channel == 0 ? word.start : word.end
            let gap = channel == 0 ? 0 : minDuration
            let low = max(0, center - radius)
            let high = min(n, center + radius)
            guard low <= high else { return nil }

            let previous = layers.last ?? [Node(frame: 0, score: 0, parent: -1)]
            var layer: [Node] = []
            var cursor = 0
            var best = -1
            for frame in low...high {
                while cursor < previous.count && previous[cursor].frame <= frame - gap {
                    if best < 0 || previous[cursor].score > previous[best].score {
                        best = cursor
                    }
                    cursor += 1
                }
                guard best >= 0 else { continue }
                let logP = evidence[2 * min(frame, n - 1) + channel]
                let score = previous[best].score + logP - penalty * Double(abs(frame - center))
                layer.append(Node(frame: frame, score: score, parent: best))
            }
            guard !layer.isEmpty else { return nil }
            layers.append(layer)
        }

        guard let last = layers.last else { return nil }
        var best = 0
        for j in last.indices where last[j].score > last[best].score {
            best = j
        }
        var path = [Int](repeating: 0, count: layers.count)
        for i in layers.indices.reversed() {
            let node = layers[i][best]
            path[i] = node.frame
            best = node.parent
        }
        return anchors.indices.map {
            CohereCoreMLSpan(start: path[$0 * 2], end: path[$0 * 2 + 1])
        }
    }
}

public struct CohereCoreMLAlignmentResult: Equatable, Sendable {
    public enum Status: String, Equatable, Sendable {
        case empty
        case boundary
        case ctcOnly = "ctc_only"
        case unaligned
    }

    public let status: Status
    public let words: [TimedWord]
    public let copies: Int
    public let warning: String?

    public init(status: Status, words: [TimedWord], copies: Int, warning: String?) {
        self.status = status
        self.words = words
        self.copies = copies
        self.warning = warning
    }
}

enum CohereCoreMLTensorReader {
    static func validRows(_ array: MLMultiArray, count: Int, width: Int) throws -> [Float] {
        let dims = array.shape.map(\.intValue)
        guard dims.count == 3,
              dims[0] == 1,
              count > 0,
              count <= dims[1],
              width > 0,
              dims[2] == width,
              array.dataType == .float16 || array.dataType == .float32 else {
            throw CohereCoreMLRuntimeError.invalidModelShape
        }
        let strides = array.strides.map(\.intValue)
        let values: [Float] = withExtendedLifetime(array) {
            var out = [Float](repeating: 0, count: count * width)
            if array.dataType == .float16 {
                let src = array.dataPointer.assumingMemoryBound(to: Float16.self)
                out.withUnsafeMutableBufferPointer { dstBuf in
                    guard let dst = dstBuf.baseAddress else { return }
                    if strides[2] == 1 {
                        for i in 0..<count {
                            var srcV = vImage_Buffer(
                                data: UnsafeMutableRawPointer(mutating: src.advanced(by: i * strides[1])),
                                height: 1, width: vImagePixelCount(width),
                                rowBytes: width * MemoryLayout<Float16>.size
                            )
                            var dstV = vImage_Buffer(
                                data: UnsafeMutableRawPointer(dst.advanced(by: i * width)),
                                height: 1, width: vImagePixelCount(width),
                                rowBytes: width * MemoryLayout<Float>.size
                            )
                            vImageConvert_Planar16FtoPlanarF(&srcV, &dstV, 0)
                        }
                    } else {
                        for i in 0..<count {
                            let rowBase = i * strides[1]
                            for j in 0..<width {
                                dst[i * width + j] = Float(src[rowBase + j * strides[2]])
                            }
                        }
                    }
                }
            } else {
                let src = array.dataPointer.assumingMemoryBound(to: Float.self)
                out.withUnsafeMutableBufferPointer { dstBuf in
                    guard let dst = dstBuf.baseAddress else { return }
                    if strides[2] == 1 {
                        let rowBytes = width * MemoryLayout<Float>.size
                        for i in 0..<count {
                            memcpy(dst.advanced(by: i * width), src.advanced(by: i * strides[1]), rowBytes)
                        }
                    } else {
                        for i in 0..<count {
                            let rowBase = i * strides[1]
                            for j in 0..<width {
                                dst[i * width + j] = src[rowBase + j * strides[2]]
                            }
                        }
                    }
                }
            }
            return out
        }
        guard values.allSatisfy(\.isFinite) else {
            throw CohereCoreMLRuntimeError.nonFiniteLogits
        }
        return values
    }
}

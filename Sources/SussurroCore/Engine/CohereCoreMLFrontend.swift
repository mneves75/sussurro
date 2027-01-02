import Accelerate
import Foundation

public enum CohereCoreMLRuntimeError: TranscriptionFailure, Equatable, Sendable {
    case modelNotInstalled(String)
    case invalidResourceSize(String)
    case invalidConfig(String)
    case invalidTokenizer
    case invalidModelShape
    case invalidAudio
    case nonFiniteLogits
    case missingOutput(String)
    case alignmentFailed(String)
    case insufficientMemory

    var message: String.LocalizationValue {
        switch self {
        case let .modelNotInstalled(path):
            "Cohere Core ML model not installed at \(path)."
        case let .invalidResourceSize(name):
            "Cohere Core ML resource has unexpected size: \(name)."
        case let .invalidConfig(reason):
            "Cohere Core ML config is invalid: \(reason)."
        case .invalidTokenizer:
            "Cohere Core ML tokenizer.json could not be parsed."
        case .invalidModelShape:
            "Cohere Core ML model tensors have an unexpected layout."
        case .invalidAudio:
            "Could not decode audio into 16 kHz mono float samples."
        case .nonFiniteLogits:
            "Cohere Core ML produced non-finite decoder logits."
        case let .missingOutput(name):
            "Cohere Core ML output tensor missing: \(name)."
        case let .alignmentFailed(reason):
            "Cohere Core ML word alignment failed: \(reason)."
        case .insufficientMemory:
            "Insufficient memory available to load Cohere Core ML."
        }
    }
}

/// Enumerated mel-frame bucket for `CohereEncoder.mlpackage` (5 s / 15 s / 35 s).
public struct CohereCoreMLWindow: Equatable, Sendable {
    public static let supportedSlots = [501, 1_501, 3_501]
    public static let minSamples = 320
    public static let maxSamples = 560_000

    public let frames: Int
    public let slots: Int

    public var validEncoder: Int { (frames + 7) / 8 }
    public var encoderSlots: Int { (slots + 7) / 8 }

    public init(sampleCount: Int) throws {
        guard (Self.minSamples...Self.maxSamples).contains(sampleCount) else {
            throw CohereCoreMLRuntimeError.invalidAudio
        }
        let n = sampleCount / CohereCoreMLFrontend.hopLength
        self.frames = n
        self.slots = if n <= 501 {
            501
        } else if n <= 1_501 {
            1_501
        } else {
            3_501
        }
    }
}

/// Pure-Swift Accelerate log-mel frontend, energy-valley chunk splitter, and SentencePiece BPE decoder
/// matching `CohereAsrFeatureExtractor` (`dither = 0`) for `CohereCoreMLActor`.
public enum CohereCoreMLFrontend {
    public static let sampleRate: Double = 16_000
    public static let nFFT = 512
    public static let winLength = 400
    public static let hopLength = 160
    public static let nFreqs = 257
    public static let nMels = 128
    public static let maxMelFrames = 3_501
    public static let preEmphasis: Float = 0.97
    public static let logGuard: Float = pow(2.0, -24.0)
    public static let normEps: Float = 1e-5

    public static let maxChunkSamples = 560_000 // 35.0 s @ 16 kHz
    public static let splitSearchStart = 448_000
    public static let splitSearchEnd = 552_000
    public static let splitWindowSamples = 1_600
    public static let splitStrideSamples = 400
    public static let silenceRMSThreshold: Float = 1e-4

    private final class SharedFFTSetup: Sendable {
        nonisolated(unsafe) let setup: FFTSetup
        init(log2n: vDSP_Length) {
            guard let created = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
                preconditionFailure("Failed to create vDSP FFTSetup for log2n=\(log2n)")
            }
            self.setup = created
        }
        deinit { vDSP_destroy_fftsetup(setup) }
    }

    private static let fftSetup9 = SharedFFTSetup(log2n: 9)

    private static let hannWindow: [Float] = {
        var win = [Float](repeating: 0, count: nFFT)
        let offset = (nFFT - winLength) / 2
        for i in 0..<winLength {
            win[offset + i] = 0.5 * (1.0 - cos(2.0 * Float.pi * Float(i) / Float(winLength - 1)))
        }
        return win
    }()

    public static func isSilent(_ samples: ArraySlice<Float>, rmsThreshold: Float = silenceRMSThreshold) -> Bool {
        guard samples.count >= hopLength else { return true }
        var rms: Float = 0
        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            vDSP_rmsqv(base, 1, &rms, vDSP_Length(buf.count))
        }
        return rms.isFinite && rms < rmsThreshold
    }

    /// Validates finiteness, filters silence, and zero-pads short audible chunks (`160..<320` samples) to `320` samples.
    public static func prepareChunkSamples(_ slice: ArraySlice<Float>) throws -> [Float]? {
        guard slice.allSatisfy(\.isFinite) else {
            throw CohereCoreMLRuntimeError.invalidAudio
        }
        guard !isSilent(slice) else {
            return nil
        }
        if slice.count < CohereCoreMLWindow.minSamples {
            var padded = [Float](repeating: 0, count: CohereCoreMLWindow.minSamples)
            padded.replaceSubrange(0..<slice.count, with: slice)
            return padded
        }
        if slice.count > CohereCoreMLWindow.maxSamples {
            throw CohereCoreMLRuntimeError.invalidAudio
        }
        return Array(slice)
    }

    public static func splitChunks(_ samples: [Float]) -> [ArraySlice<Float>] {
        guard samples.count > maxChunkSamples else { return [samples[...]] }
        var chunks: [ArraySlice<Float>] = []
        var start = 0
        let total = samples.count
        let halfWin = splitWindowSamples / 2

        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            while total - start > maxChunkSamples {
                let lo = min(start + splitSearchStart, total - splitWindowSamples)
                let hi = min(start + splitSearchEnd, total - splitWindowSamples)
                var bestSplit = start + maxChunkSamples
                if lo <= hi {
                    var bestEnergy = Float.infinity
                    var pos = lo
                    while pos <= hi {
                        var sumSq: Float = 0
                        vDSP_svesq(base + pos, 1, &sumSq, vDSP_Length(splitWindowSamples))
                        if sumSq < bestEnergy {
                            bestEnergy = sumSq
                            bestSplit = pos + halfWin
                        }
                        pos += splitStrideSamples
                    }
                }
                if bestSplit <= start {
                    bestSplit = min(start + maxChunkSamples, total)
                }
                chunks.append(samples[start..<bestSplit])
                start = bestSplit
            }
            if start < total {
                chunks.append(samples[start..<total])
            }
        }
        return chunks
    }

    public static func loadTransposedMelFilters(from url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url)
        let expectedCount = nMels * nFreqs
        guard data.count == expectedCount * MemoryLayout<Float>.size else {
            throw CohereCoreMLRuntimeError.invalidResourceSize(url.lastPathComponent)
        }
        var raw = [Float](repeating: 0, count: expectedCount)
        _ = raw.withUnsafeMutableBytes { data.copyBytes(to: $0, count: data.count) }
        guard raw.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
            throw CohereCoreMLRuntimeError.invalidResourceSize(url.lastPathComponent)
        }
        var transposed = [Float](repeating: 0, count: expectedCount)
        vDSP_mtrans(raw, 1, &transposed, 1, vDSP_Length(nFreqs), vDSP_Length(nMels))
        return transposed
    }

    public static func subsamplingStepLens(_ n: Int) -> (Int, Int, Int) {
        let l1 = (n + 2 - 3) / 2 + 1
        let l2 = (l1 + 2 - 3) / 2 + 1
        let l3 = (l2 + 2 - 3) / 2 + 1
        return (l1, l2, l3)
    }

    public static func extractMel(
        samples: ArraySlice<Float>,
        melFiltersTransposed: [Float]
    ) -> (mel: [Float], validFrames: Int) {
        let count = samples.count
        let validFrames = min(count / hopLength, maxMelFrames)
        guard validFrames > 0, melFiltersTransposed.count >= nFreqs * nMels else { return ([], 0) }

        let pad = nFFT / 2
        var padded = [Float](repeating: 0, count: count + 2 * pad)
        samples.withUnsafeBufferPointer { src in
            guard let sb = src.baseAddress, count > 0 else { return }
            padded.withUnsafeMutableBufferPointer { dst in
                guard let db = dst.baseAddress else { return }
                db[pad] = sb[0]
                if count > 1 {
                    var negPre = -preEmphasis
                    vDSP_vsma(sb, 1, &negPre, sb.advanced(by: 1), 1, db.advanced(by: pad + 1), 1, vDSP_Length(count - 1))
                }
            }
        }

        let log2n = vDSP_Length(9)
        let fftSetup = Self.fftSetup9.setup
        let halfFFT = nFFT / 2

        var powerSpec = [Float](repeating: 0, count: validFrames * nFreqs)
        var frame = [Float](repeating: 0, count: nFFT)
        var realBuf = [Float](repeating: 0, count: halfFFT)
        var imagBuf = [Float](repeating: 0, count: halfFFT)
        var quarter: Float = 0.25

        hannWindow.withUnsafeBufferPointer { winBuf in
            padded.withUnsafeBufferPointer { pb in
                powerSpec.withUnsafeMutableBufferPointer { psBuf in
                    frame.withUnsafeMutableBufferPointer { fBuf in
                        realBuf.withUnsafeMutableBufferPointer { rb in
                            imagBuf.withUnsafeMutableBufferPointer { ib in
                                guard let winP = winBuf.baseAddress,
                                      let pBase = pb.baseAddress,
                                      let psBase = psBuf.baseAddress,
                                      let fBase = fBuf.baseAddress,
                                      let rBase = rb.baseAddress,
                                      let iBase = ib.baseAddress else { return }
                                var split = DSPSplitComplex(realp: rBase, imagp: iBase)
                                let vNFFT = vDSP_Length(nFFT)
                                let vHalf = vDSP_Length(halfFFT)

                                for f in 0..<validFrames {
                                    vDSP_vmul(pBase + f * hopLength, 1, winP, 1, fBase, 1, vNFFT)
                                    fBuf.withMemoryRebound(to: DSPComplex.self) { complexBuf in
                                        if let complexPtr = complexBuf.baseAddress {
                                            vDSP_ctoz(complexPtr, 2, &split, 1, vHalf)
                                        }
                                    }
                                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))

                                    let dst = psBase + f * nFreqs
                                    vDSP_zvmags(&split, 1, dst, 1, vHalf)
                                    vDSP_vsmul(dst, 1, &quarter, dst, 1, vHalf)
                                    let dc = rBase[0] * 0.5
                                    let nyq = iBase[0] * 0.5
                                    dst[0] = dc * dc
                                    dst[nFreqs - 1] = nyq * nyq
                                }
                            }
                        }
                    }
                }
            }
        }

        // Single mel buffer: single-threaded AMX vDSP_mmul -> in-place log guard -> in-place vvlogf -> cache-contiguous SIMD4 norm.
        let totalMel = validFrames * nMels
        var mel = [Float](repeating: 0, count: totalMel)
        powerSpec.withUnsafeBufferPointer { psBuf in
            melFiltersTransposed.withUnsafeBufferPointer { fltBuf in
                mel.withUnsafeMutableBufferPointer { melBuf in
                    guard let a = psBuf.baseAddress, let b = fltBuf.baseAddress, let c = melBuf.baseAddress else { return }
                    vDSP_mmul(
                        a, 1,
                        b, 1,
                        c, 1,
                        vDSP_Length(validFrames),
                        vDSP_Length(nMels),
                        vDSP_Length(nFreqs)
                    )
                    var guardVal = logGuard
                    vDSP_vsadd(c, 1, &guardVal, c, 1, vDSP_Length(totalMel))
                    var count32 = Int32(totalMel)
                    vvlogf(c, c, &count32)
                }
            }
        }

        var allFinite = true
        if validFrames > 1 {
            let invN = 1.0 / Float(validFrames)
            let invNm1 = 1.0 / Float(validFrames - 1)
            let vecCols = nMels / 4 // 32 SIMD4<Float> vectors per row (512 B, L1-resident)
            var mean = [SIMD4<Float>](repeating: .zero, count: vecCols)
            var vsum = [SIMD4<Float>](repeating: .zero, count: vecCols)
            var invStd = [SIMD4<Float>](repeating: .zero, count: vecCols)

            mel.withUnsafeMutableBufferPointer { melBuf in
                guard let base = melBuf.baseAddress else { return }
                let rawBase = UnsafeRawPointer(base)
                mean.withUnsafeMutableBufferPointer { mBuf in
                    vsum.withUnsafeMutableBufferPointer { vBuf in
                        invStd.withUnsafeMutableBufferPointer { isBuf in
                            let mp = mBuf.baseAddress!, vp = vBuf.baseAddress!, isp = isBuf.baseAddress!
                            for f in 0..<validFrames {
                                let rowByte = f * nMels * 4
                                for c in 0..<vecCols {
                                    mp[c] += rawBase.loadUnaligned(fromByteOffset: rowByte + c * 16, as: SIMD4<Float>.self)
                                }
                            }
                            let invNV = SIMD4<Float>(repeating: invN)
                            for c in 0..<vecCols { mp[c] *= invNV }

                            for f in 0..<validFrames {
                                let rowByte = f * nMels * 4
                                for c in 0..<vecCols {
                                    let d = rawBase.loadUnaligned(fromByteOffset: rowByte + c * 16, as: SIMD4<Float>.self) - mp[c]
                                    vp[c] += d * d
                                }
                            }
                            let invNm1V = SIMD4<Float>(repeating: invNm1)
                            let epsV = SIMD4<Float>(repeating: normEps)
                            let oneV = SIMD4<Float>(repeating: 1.0)
                            for c in 0..<vecCols {
                                isp[c] = oneV / ((vp[c] * invNm1V).squareRoot() + epsV)
                            }

                            var badMask = SIMD4<UInt32>.zero
                            let expMask = SIMD4<UInt32>(repeating: 0x7F80_0000)
                            for f in 0..<validFrames {
                                let rowIdx = f * nMels
                                let rowByte = rowIdx * 4
                                for c in 0..<vecCols {
                                    let v = (rawBase.loadUnaligned(fromByteOffset: rowByte + c * 16, as: SIMD4<Float>.self) - mp[c]) * isp[c]
                                    let dst = base + rowIdx + c * 4
                                    dst[0] = v[0]; dst[1] = v[1]; dst[2] = v[2]; dst[3] = v[3]
                                    let bits = unsafeBitCast(v, to: SIMD4<UInt32>.self)
                                    let isNonFinite = (bits & expMask) .== expMask
                                    badMask |= SIMD4<UInt32>(
                                        isNonFinite[0] ? 1 : 0, isNonFinite[1] ? 1 : 0,
                                        isNonFinite[2] ? 1 : 0, isNonFinite[3] ? 1 : 0
                                    )
                                }
                            }
                            if (badMask[0] | badMask[1] | badMask[2] | badMask[3]) != 0 {
                                allFinite = false
                            }
                        }
                    }
                }
            }
        } else {
            allFinite = mel.allSatisfy(\.isFinite)
        }
        guard allFinite else {
            return ([], 0)
        }
        return (mel, validFrames)
    }

    public static func joinTranscripts(_ parts: [String]) -> String {
        let nonEmpty = parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard var joined = nonEmpty.first else { return "" }
        for part in nonEmpty.dropFirst() {
            if let last = joined.unicodeScalars.last,
               let first = part.unicodeScalars.first,
               isCJKNoSpace(last) && isCJKNoSpace(first) {
                joined.append(part)
            } else {
                joined.append(" ")
                joined.append(part)
            }
        }
        return joined
    }

    private static func isCJKNoSpace(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x303F,
             0x3040...0x309F,
             0x30A0...0x30FF,
             0x3400...0x4DBF,
             0x4E00...0x9FFF,
             0xF900...0xFAFF,
             0xFF01...0xFF60,
             0xFF65...0xFF9F,
             0x20000...0x2FA1F:
            true
        default:
            false
        }
    }
}

/// Decoded transcript preserving BPE piece boundaries for CJK/per-piece word timing alignment.
public struct CohereCoreMLTranscript: Equatable, Sendable {
    public struct Piece: Equatable, Sendable {
        public let text: String
        public let fromBytes: Bool

        public init(text: String, fromBytes: Bool) {
            self.text = text
            self.fromBytes = fromBytes
        }
    }

    public let pieces: [Piece]

    public init(pieces: [Piece]) {
        self.pieces = pieces
    }

    public var text: String {
        pieces.map(\.text).joined()
    }
}

public struct CohereCoreMLTokenizer: Sendable {
    private let pieces: [String]
    private let byteFallback: [UInt8?]
    private let specialIDs: Set<Int>

    public init(contentsOf url: URL, expectedVocabSize: Int = 16_384) throws {
        let data = try Data(contentsOf: url)
        try self.init(data: data, expectedVocabSize: expectedVocabSize)
    }

    public init(data: Data, expectedVocabSize: Int = 16_384) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let model = root["model"] as? [String: Any],
              let vocab = model["vocab"] as? [String: Int] else {
            throw CohereCoreMLRuntimeError.invalidTokenizer
        }

        var maxID = expectedVocabSize - 1
        for id in vocab.values where id > maxID { maxID = id }
        let added = root["added_tokens"] as? [[String: Any]] ?? []
        for entry in added {
            if let id = entry["id"] as? Int, id > maxID { maxID = id }
        }

        let size = maxID + 1
        var pieces = [String](repeating: "", count: size)
        var byteFallback = [UInt8?](repeating: nil, count: size)
        var specialIDs = Set<Int>()

        for (token, id) in vocab where id >= 0 && id < size {
            if let byte = Self.parseByteToken(token) {
                byteFallback[id] = byte
            } else {
                pieces[id] = token.replacingOccurrences(of: "\u{2581}", with: " ")
            }
            if Self.isControlToken(token) {
                specialIDs.insert(id)
            }
        }

        for entry in added {
            guard let id = entry["id"] as? Int, id >= 0 && id < size else { continue }
            if let content = entry["content"] as? String {
                if let byte = Self.parseByteToken(content) {
                    byteFallback[id] = byte
                } else {
                    pieces[id] = content.replacingOccurrences(of: "\u{2581}", with: " ")
                }
                if (entry["special"] as? Bool) == true || Self.isControlToken(content) {
                    specialIDs.insert(id)
                }
            } else if (entry["special"] as? Bool) == true {
                specialIDs.insert(id)
            }
        }

        self.pieces = pieces
        self.byteFallback = byteFallback
        self.specialIDs = specialIDs
    }

    public func decodeTranscript(_ tokenIDs: [Int]) -> CohereCoreMLTranscript {
        var runs: [CohereCoreMLTranscript.Piece] = []
        runs.reserveCapacity(tokenIDs.count)
        var bytes: [UInt8] = []
        var atStart = true

        func appendPiece(_ raw: String, fromBytes: Bool) {
            guard !raw.isEmpty else { return }
            var text = raw
            // Strip at most one leading ASCII space across the entire transcript.
            if atStart, text.utf8.first == 32 {
                text.unicodeScalars.removeFirst()
            }
            atStart = false
            if !text.isEmpty {
                runs.append(CohereCoreMLTranscript.Piece(text: text, fromBytes: fromBytes))
            }
        }

        func flushBytes() {
            guard !bytes.isEmpty else { return }
            appendPiece(String(decoding: bytes, as: UTF8.self), fromBytes: true)
            bytes.removeAll(keepingCapacity: true)
        }

        for id in tokenIDs {
            guard id >= 0 && id < pieces.count, !specialIDs.contains(id) else { continue }
            if let rawByte = byteFallback[id] {
                bytes.append(rawByte)
            } else {
                flushBytes()
                appendPiece(pieces[id], fromBytes: false)
            }
        }
        flushBytes()
        return CohereCoreMLTranscript(pieces: runs)
    }

    public func decode(_ tokenIDs: [Int]) -> String {
        decodeTranscript(tokenIDs).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isControlToken(_ token: String) -> Bool {
        token.hasPrefix("<|") && token.hasSuffix("|>")
    }

    private static func parseByteToken(_ token: String) -> UInt8? {
        guard token.count == 6, token.hasPrefix("<0x"), token.hasSuffix(">") else { return nil }
        let start = token.index(token.startIndex, offsetBy: 3)
        let end = token.index(start, offsetBy: 2)
        return UInt8(token[start..<end], radix: 16)
    }
}

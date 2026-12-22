import Foundation

/// Compact binary response codec (`SRBR`) for Mac Companion `/transcribe` and `/transcribe-bin`.
/// Eliminates 36-byte random UUID strings and JSON key overhead per `TimedWord` via delta-centisecond
/// zigzag varints and length-prefixed UTF-8 strings, typically cutting response wire bytes by >70% vs LZFSE JSON.
public enum CompanionBinaryResponseCodec {
    public static let magic = Data("SRBR".utf8)
    public static let contentType = "application/vnd.sussurro.response.v1"
    public static let maxWords = 100_000
    public static let maxTextBytes = 4 * 1024 * 1024
    public static let maxTimestampSeconds: Double = 1_000_000_000.0
    public static let maxTimestampCentiseconds: Int64 = 100_000_000_000
    private static let version: UInt8 = 1

    public static func encode(_ response: CompanionTranscribeResponse) -> Data {
        var out = Data()
        out.reserveCapacity(128 + response.result.text.utf8.count + response.result.words.count * 10)
        out.append(magic)
        out.append(version)

        let flags: UInt8 = response.result.alignmentError == nil ? 0 : 0x01
        out.append(flags)

        appendString(response.serverName, to: &out)
        appendString(response.result.text, to: &out)
        if let err = response.result.alignmentError {
            appendString(err, to: &out)
        }

        let t = response.result.timing
        appendDoubleLE(t.audioSeconds, to: &out)
        appendDoubleLE(t.melMs, to: &out)
        appendDoubleLE(t.encoderMs, to: &out)
        appendDoubleLE(t.decoderMs, to: &out)
        appendDoubleLE(t.alignMs, to: &out)
        appendDoubleLE(t.totalMs, to: &out)
        appendUVarint(UInt64(max(0, t.tokenCount)), to: &out)

        let words = response.result.words
        appendUVarint(UInt64(words.count), to: &out)
        var prevStartCs: Int64 = 0
        for w in words {
            let startCs = safeCentiseconds(w.start)
            let endCs = max(startCs, safeCentiseconds(w.end))
            let deltaStart = startCs - prevStartCs
            let durCs = endCs - startCs
            prevStartCs = startCs
            appendZigZagVarint64(deltaStart, to: &out)
            appendUVarint(UInt64(durCs), to: &out)
            appendString(w.text, to: &out)
        }
        return out
    }

    public static func decode(_ data: Data) -> CompanionTranscribeResponse? {
        guard data.count >= 6 else { return nil }
        return data.withUnsafeBytes { raw -> CompanionTranscribeResponse? in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard bytes.count >= 6,
                  bytes[0] == 0x53, bytes[1] == 0x52, bytes[2] == 0x42, bytes[3] == 0x52, // "SRBR"
                  bytes[4] == version else {
                return nil
            }
            let flags = bytes[5]
            guard (flags & 0xFE) == 0 else { return nil }
            var cursor = 6

            guard let serverName = readString(bytes, cursor: &cursor, maxBytes: 4_096),
                  let text = readString(bytes, cursor: &cursor, maxBytes: maxTextBytes) else {
                return nil
            }
            var alignmentError: String?
            if (flags & 0x01) != 0 {
                guard let err = readString(bytes, cursor: &cursor, maxBytes: 65_536) else { return nil }
                alignmentError = err
            }

            guard let audioSeconds = readDoubleLE(bytes, cursor: &cursor),
                  let melMs = readDoubleLE(bytes, cursor: &cursor),
                  let encoderMs = readDoubleLE(bytes, cursor: &cursor),
                  let decoderMs = readDoubleLE(bytes, cursor: &cursor),
                  let alignMs = readDoubleLE(bytes, cursor: &cursor),
                  let totalMs = readDoubleLE(bytes, cursor: &cursor),
                  let tokenCountU64 = readUVarint(bytes, cursor: &cursor),
                  tokenCountU64 <= UInt64(Int.max),
                  let wordCountU64 = readUVarint(bytes, cursor: &cursor),
                  wordCountU64 <= UInt64(maxWords) else {
                return nil
            }
            guard audioSeconds.isFinite, melMs.isFinite, encoderMs.isFinite,
                  decoderMs.isFinite, alignMs.isFinite, totalMs.isFinite else {
                return nil
            }

            let wordCount = Int(wordCountU64)
            var words: [TimedWord] = []
            words.reserveCapacity(min(wordCount, 4_096))
            var prevStartCs: Int64 = 0
            for _ in 0..<wordCount {
                guard let deltaStart = readZigZagVarint64(bytes, cursor: &cursor),
                      let durCs = readUVarint(bytes, cursor: &cursor),
                      durCs <= UInt64(Int64.max),
                      let wordText = readString(bytes, cursor: &cursor, maxBytes: 1_024) else {
                    return nil
                }
                let (nextStartCs, overflow) = prevStartCs.addingReportingOverflow(deltaStart)
                guard !overflow, nextStartCs >= 0, nextStartCs <= maxTimestampCentiseconds else { return nil }
                let (endCs, endOverflow) = nextStartCs.addingReportingOverflow(Int64(durCs))
                guard !endOverflow, endCs <= maxTimestampCentiseconds else { return nil }
                prevStartCs = nextStartCs
                let startSec = Double(nextStartCs) / 100.0
                let endSec = Double(endCs) / 100.0
                words.append(TimedWord(text: wordText, start: startSec, end: max(startSec, endSec)))
            }
            guard cursor == bytes.count else { return nil }

            let timing = TimingMetrics(
                audioSeconds: audioSeconds,
                melMs: melMs,
                encoderMs: encoderMs,
                decoderMs: decoderMs,
                alignMs: alignMs,
                totalMs: totalMs,
                tokenCount: Int(tokenCountU64)
            )
            return CompanionTranscribeResponse(
                result: TranscriptionResult(text: text, words: words, timing: timing, alignmentError: alignmentError),
                serverName: serverName
            )
        }
    }

    @inline(__always)
    private static func safeCentiseconds(_ seconds: Double) -> Int64 {
        guard seconds.isFinite else { return 0 }
        let clamped = max(0.0, min(maxTimestampSeconds, seconds))
        return Int64((clamped * 100.0).rounded())
    }

    @inline(__always)
    private static func appendUVarint(_ value: UInt64, to data: inout Data) {
        var v = value
        while v >= 0x80 {
            data.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        data.append(UInt8(v))
    }

    @inline(__always)
    private static func appendZigZagVarint64(_ value: Int64, to data: inout Data) {
        let zz = UInt64(bitPattern: (value << 1) ^ (value >> 63))
        appendUVarint(zz, to: &data)
    }

    @inline(__always)
    private static func appendDoubleLE(_ value: Double, to data: inout Data) {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }

    @inline(__always)
    private static func appendString(_ string: String, to data: inout Data) {
        let utf8 = string.utf8
        appendUVarint(UInt64(utf8.count), to: &data)
        data.append(contentsOf: utf8)
    }

    @inline(__always)
    private static func readUVarint(_ bytes: UnsafeBufferPointer<UInt8>, cursor: inout Int) -> UInt64? {
        var shift: UInt64 = 0
        var acc: UInt64 = 0
        while cursor < bytes.count && shift <= 63 {
            let b = bytes[cursor]
            cursor += 1
            if shift == 63 && b > 1 { return nil }
            acc |= UInt64(b & 0x7F) << shift
            if (b & 0x80) == 0 { return acc }
            shift += 7
        }
        return nil
    }

    @inline(__always)
    private static func readZigZagVarint64(_ bytes: UnsafeBufferPointer<UInt8>, cursor: inout Int) -> Int64? {
        guard let zz = readUVarint(bytes, cursor: &cursor) else { return nil }
        let half = Int64(bitPattern: zz >> 1)
        return (zz & 1) == 0 ? half : ~half
    }

    @inline(__always)
    private static func readDoubleLE(_ bytes: UnsafeBufferPointer<UInt8>, cursor: inout Int) -> Double? {
        guard cursor + 8 <= bytes.count else { return nil }
        var bits: UInt64 = 0
        for i in 0..<8 {
            bits |= UInt64(bytes[cursor + i]) << (i * 8)
        }
        cursor += 8
        return Double(bitPattern: bits)
    }

    @inline(__always)
    private static func readString(_ bytes: UnsafeBufferPointer<UInt8>, cursor: inout Int, maxBytes: Int) -> String? {
        guard let lenU64 = readUVarint(bytes, cursor: &cursor),
              lenU64 <= UInt64(maxBytes),
              lenU64 <= UInt64(bytes.count - cursor) else {
            return nil
        }
        let len = Int(lenU64)
        let slice = UnsafeBufferPointer(rebasing: bytes[cursor..<(cursor + len)])
        cursor += len
        return String(decoding: slice, as: UTF8.self)
    }
}

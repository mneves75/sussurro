import Accelerate
import Compression
import CryptoKit
import Foundation
import Security

public enum CompanionEnginePreference: String, Codable, CaseIterable, Sendable, Identifiable {
    case auto
    case companionOnly
    case localOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "Auto (Mac Companion -> ANE -> Apple Speech)"
        case .companionOnly: "Mac Companion Only"
        case .localOnly: "Local On-Device Only"
        }
    }
}

public struct CompanionPairingPayload: Codable, Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let tailscaleHost: String?
    /// SHA-256 fingerprint of the only certificate the iPhone accepts from this Mac.
    public let certSHA256: String
    public let pairingToken: String
    public let deviceName: String

    public init(
        host: String,
        port: UInt16,
        tailscaleHost: String? = nil,
        certSHA256: String,
        pairingToken: String,
        deviceName: String
    ) {
        self.host = host
        self.port = port
        self.tailscaleHost = tailscaleHost
        self.certSHA256 = certSHA256
        self.pairingToken = pairingToken
        self.deviceName = deviceName
    }

    public func encodedJSONString() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Refuses a code without a complete fingerprint, such as one from a Mac that does not encrypt the connection yet.
    public static func decode(from jsonString: String) -> CompanionPairingPayload? {
        let data = Data(jsonString.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard let payload = try? JSONDecoder().decode(CompanionPairingPayload.self, from: data),
              isValidFingerprint(payload.certSHA256) else {
            return nil
        }
        return payload
    }

    static func isValidFingerprint(_ value: String) -> Bool {
        value.wholeMatch(of: /[0-9a-fA-F]{64}/) != nil
    }
}

/// A saved pairing without `certSHA256`, from a version that did not require encryption, fails to decode.
/// Only the host app removes incompatible records, serialized with its saves on the main actor.
public struct CompanionPairingRecord: Codable, Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let tailscaleHost: String?
    public let certSHA256: String
    public let bearerToken: String
    public let serverName: String
    public let pairedAt: Date

    public init(
        host: String,
        port: UInt16,
        tailscaleHost: String? = nil,
        certSHA256: String,
        bearerToken: String,
        serverName: String,
        pairedAt: Date = Date()
    ) {
        self.host = host
        self.port = port
        self.tailscaleHost = tailscaleHost
        self.certSHA256 = certSHA256
        self.bearerToken = bearerToken
        self.serverName = serverName
        self.pairedAt = pairedAt
    }
}

public struct CompanionPairRequest: Codable, Equatable, Sendable {
    public let pairingToken: String
    public let clientDeviceName: String

    public init(pairingToken: String, clientDeviceName: String) {
        self.pairingToken = pairingToken
        self.clientDeviceName = clientDeviceName
    }
}

public struct CompanionPairResponse: Codable, Equatable, Sendable {
    public let bearerToken: String
    public let serverName: String

    public init(bearerToken: String, serverName: String) {
        self.bearerToken = bearerToken
        self.serverName = serverName
    }
}

public struct CompanionHealthResponse: Codable, Equatable, Sendable {
    public let status: String
    public let serverName: String
    public let engineReady: Bool

    public init(status: String, serverName: String, engineReady: Bool) {
        self.status = status
        self.serverName = serverName
        self.engineReady = engineReady
    }
}

public struct CompanionTranscribeRequest: Codable, Sendable {
    public let pcmFloat32Base64: String
    public let language: SupportedLanguage
    public let mode: TranscriptMode
    public let timestamps: Bool
    public let quantization: QuantizationMode
    public let encoder: EncoderPreference

    public init(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) {
        let data = samples.withUnsafeBytes { Data($0) }
        self.pcmFloat32Base64 = data.base64EncodedString()
        self.language = language
        self.mode = mode
        self.timestamps = timestamps
        self.quantization = quantization
        self.encoder = encoder
    }

    public func decodedSamples() -> [Float]? {
        guard let data = Data(base64Encoded: pcmFloat32Base64),
              data.count % MemoryLayout<Float>.size == 0 else {
            return nil
        }
        let count = data.count / MemoryLayout<Float>.size
        var samples = [Float](repeating: 0, count: count)
        _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0, count: data.count) }
        return samples
    }
}

public struct CompanionTranscribeResponse: Codable, Sendable {
    public let result: TranscriptionResult
    public let serverName: String

    public init(result: TranscriptionResult, serverName: String) {
        self.result = result
        self.serverName = serverName
    }
}

public struct CompanionBinaryHeader: Codable, Sendable, Equatable {
    public let language: SupportedLanguage
    public let mode: TranscriptMode
    public let timestamps: Bool
    public let quantization: QuantizationMode
    public let encoder: EncoderPreference
    public let sampleCount: Int
    public let compressed: Bool

    public init(
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference,
        sampleCount: Int,
        compressed: Bool
    ) {
        self.language = language
        self.mode = mode
        self.timestamps = timestamps
        self.quantization = quantization
        self.encoder = encoder
        self.sampleCount = sampleCount
        self.compressed = compressed
    }
}

/// Compact wire codec converting Float32 PCM into Int16 little-endian + adaptive DPCM/delta/byte-plane + LZFSE.
public enum CompanionBinaryCodec {
    private static let magicV1 = Data("SRB1".utf8)
    static let magicV2 = Data("SRB2".utf8)
    private static let srb2HeaderBytes = 16
    public static let maxSampleCount = 16_000 * 600
    public static let maxHTTPCompressedPayloadBytes = 16 * 1024 * 1024

    private enum TransformMode: UInt8 {
        case rawInt16 = 0
        case rawInt16LZFSE = 1
        case delta1BytePlanesLZFSE = 2
        case dpcm2BytePlanesLZFSE = 3
        case dpcm2VarintLZFSE = 4
        case delta1VarintLZFSE = 5
        case lpcRiceRaw = 6
        case lpcRiceLZFSE = 7
    }

    public static func encode(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) throws -> Data {
        try encodeV2(
            samples: samples,
            language: language,
            mode: mode,
            timestamps: timestamps,
            quantization: quantization,
            encoder: encoder
        )
    }

    public static func encodeV2(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) throws -> Data {
        guard !samples.isEmpty, samples.count <= maxSampleCount else {
            throw CompanionClientError.emptyAudio
        }
        precondition(
            SupportedLanguage.allCases.count <= 256
                && TranscriptMode.allCases.count <= 4
                && QuantizationMode.allCases.count <= 4
                && EncoderPreference.allCases.count <= 2,
            "Wire bit-field widths exceeded by enum additions"
        )
        let int16Samples = quantizeToInt16(samples)
        let n = int16Samples.count

        // Candidate 0: raw Int16 LE (guaranteed upper bound even on uncompressible white noise).
        var rawPCM = Data(count: n * 2)
        rawPCM.withUnsafeMutableBytes { dstRaw in
            let dst = dstRaw.bindMemory(to: Int16.self)
            for i in 0..<n {
                dst[i] = int16Samples[i].littleEndian
            }
        }
        var bestMode: TransformMode = .rawInt16
        var bestUncompressedBytes = rawPCM.count
        var bestPayload = rawPCM

        func consider(_ transform: TransformMode, uncompressed: Data) {
            guard let compressed = compressLZFSE(uncompressed), compressed.count < bestPayload.count else { return }
            bestMode = transform
            bestUncompressedBytes = uncompressed.count
            bestPayload = compressed
        }

        // Candidate 1: raw Int16 + LZFSE
        consider(.rawInt16LZFSE, uncompressed: rawPCM)

        // Candidate 2: Blockwise Burg LPC + Partitioned Rice + 3-tap LTP (+ optional LZFSE).
        let ricePayload = encodeLPCRice(int16Samples)
        if ricePayload.count < bestPayload.count {
            bestMode = .lpcRiceRaw
            bestUncompressedBytes = ricePayload.count
            bestPayload = ricePayload
        }
        consider(.lpcRiceLZFSE, uncompressed: ricePayload)

        // Run legacy DPCM/delta backup planes only when LPC-Rice did not already clear 50% of raw PCM.
        if bestPayload.count * 2 > rawPCM.count {
            var dpcm2Planes = Data(count: n * 2)
            var dpcm2Varint = Data()
            dpcm2Varint.reserveCapacity(n + (n >> 2))
            dpcm2Planes.withUnsafeMutableBytes { planeRaw in
                let planeBytes = planeRaw.bindMemory(to: UInt8.self)
                for i in 0..<n {
                    let pred: Int16
                    if i == 0 {
                        pred = 0
                    } else if i == 1 {
                        pred = int16Samples[0]
                    } else {
                        let p = (Int32(int16Samples[i - 1]) &* 2) &- Int32(int16Samples[i - 2])
                        pred = Int16(truncatingIfNeeded: p)
                    }
                    let r = int16Samples[i] &- pred
                    let u = UInt16(bitPattern: r)
                    planeBytes[i] = UInt8(truncatingIfNeeded: u)
                    planeBytes[n + i] = UInt8(truncatingIfNeeded: u >> 8)
                    appendZigZagVarint(r, to: &dpcm2Varint)
                }
            }
            consider(.dpcm2BytePlanesLZFSE, uncompressed: dpcm2Planes)
            consider(.dpcm2VarintLZFSE, uncompressed: dpcm2Varint)

            var delta1Planes = Data(count: n * 2)
            var delta1Varint = Data()
            delta1Varint.reserveCapacity(n + (n >> 2))
            delta1Planes.withUnsafeMutableBytes { planeRaw in
                let planeBytes = planeRaw.bindMemory(to: UInt8.self)
                var prev: Int16 = 0
                for i in 0..<n {
                    let x = int16Samples[i]
                    let r = x &- prev
                    prev = x
                    let u = UInt16(bitPattern: r)
                    planeBytes[i] = UInt8(truncatingIfNeeded: u)
                    planeBytes[n + i] = UInt8(truncatingIfNeeded: u >> 8)
                    appendZigZagVarint(r, to: &delta1Varint)
                }
            }
            consider(.delta1BytePlanesLZFSE, uncompressed: delta1Planes)
            consider(.delta1VarintLZFSE, uncompressed: delta1Varint)
        }

        let langIdx = UInt8(SupportedLanguage.allCases.firstIndex(of: language) ?? 0)
        let modeIdx = UInt8(TranscriptMode.allCases.firstIndex(of: mode) ?? 0)
        let quantIdx = UInt8(QuantizationMode.allCases.firstIndex(of: quantization) ?? 0)
        let encIdx = UInt8(EncoderPreference.allCases.firstIndex(of: encoder) ?? 0)
        let packedFlags: UInt8 = (modeIdx & 0x03)
            | (timestamps ? 0x04 : 0)
            | ((quantIdx & 0x03) << 3)
            | ((encIdx & 0x01) << 5)

        var out = Data(capacity: srb2HeaderBytes + bestPayload.count)
        out.append(magicV2)
        out.append(langIdx)
        out.append(packedFlags)
        out.append(bestMode.rawValue)
        out.append(0)
        var beCount = UInt32(n).bigEndian
        var beUncompressed = UInt32(bestUncompressedBytes).bigEndian
        withUnsafeBytes(of: &beCount) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &beUncompressed) { out.append(contentsOf: $0) }
        out.append(bestPayload)
        return out
    }

    /// Legacy SRB1 encoder kept for explicit backward-compatibility testing and fallback to older Mac servers.
    public static func encodeLegacyV1(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) throws -> Data {
        guard !samples.isEmpty, samples.count <= maxSampleCount else {
            throw CompanionClientError.emptyAudio
        }
        let int16Samples = quantizeToInt16(samples)
        var pcm = Data(count: int16Samples.count * MemoryLayout<Int16>.size)
        pcm.withUnsafeMutableBytes { rawBuf in
            let dst = rawBuf.bindMemory(to: Int16.self)
            for i in int16Samples.indices {
                dst[i] = int16Samples[i].littleEndian
            }
        }

        let compressedData = compressLZFSE(pcm)
        let useCompressed = compressedData != nil && (compressedData?.count ?? Int.max) < pcm.count
        let payload = useCompressed ? (compressedData ?? pcm) : pcm

        let header = CompanionBinaryHeader(
            language: language,
            mode: mode,
            timestamps: timestamps,
            quantization: quantization,
            encoder: encoder,
            sampleCount: samples.count,
            compressed: useCompressed
        )
        let headerData = try JSONEncoder().encode(header)
        var out = Data(capacity: 8 + headerData.count + payload.count)
        out.append(magicV1)
        var beLen = UInt32(headerData.count).bigEndian
        out.append(Data(bytes: &beLen, count: 4))
        out.append(headerData)
        out.append(payload)
        return out
    }

    public static func decode(_ data: Data) -> (CompanionBinaryHeader, [Float])? {
        guard data.count >= 8 else { return nil }
        let prefix = data[data.startIndex ..< data.startIndex + 4]
        if prefix == magicV2 {
            return decodeV2(data)
        }
        guard prefix == magicV1 else { return nil }
        return decodeV1(data)
    }

    private static func decodeV1(_ data: Data) -> (CompanionBinaryHeader, [Float])? {
        let lenBytes = data[data.startIndex + 4 ..< data.startIndex + 8]
        let beLen = lenBytes.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        let headerLen = Int(UInt32(bigEndian: beLen))
        let headerStart = data.startIndex + 8
        let payloadStart = headerStart + headerLen
        guard headerLen > 0,
              headerLen <= 16_384,
              payloadStart <= data.endIndex else {
            return nil
        }

        let headerData = data[headerStart ..< payloadStart]
        guard let header = try? JSONDecoder().decode(CompanionBinaryHeader.self, from: headerData),
              header.sampleCount > 0,
              header.sampleCount <= maxSampleCount else {
            return nil
        }

        let expectedBytes = header.sampleCount * MemoryLayout<Int16>.size
        let rawPayload = Data(data[payloadStart...])
        let pcm: Data
        if header.compressed {
            guard let decompressed = decompressLZFSE(rawPayload, expectedSize: expectedBytes) else {
                return nil
            }
            pcm = decompressed
        } else {
            pcm = rawPayload
        }
        guard pcm.count == expectedBytes else { return nil }

        let samples = pcm.withUnsafeBytes { rawBuf -> [Float] in
            let src = rawBuf.bindMemory(to: Int16.self)
            return dequantizeInt16LittleEndian(src, count: header.sampleCount)
        }
        return (header, samples)
    }

    private static func decodeV2(_ data: Data) -> (CompanionBinaryHeader, [Float])? {
        guard data.count >= srb2HeaderBytes else { return nil }
        let base = data.startIndex
        let langIdx = Int(data[base + 4])
        let flags = data[base + 5]
        guard let transform = TransformMode(rawValue: data[base + 6]),
              data[base + 7] == 0,
              (flags & 0xC0) == 0 else {
            return nil
        }
        let languages = SupportedLanguage.allCases
        let modes = TranscriptMode.allCases
        let quants = QuantizationMode.allCases
        let encoders = EncoderPreference.allCases
        let modeIdx = Int(flags & 0x03)
        let timestamps = (flags & 0x04) != 0
        let quantIdx = Int((flags >> 3) & 0x03)
        let encIdx = Int((flags >> 5) & 0x01)
        guard langIdx < languages.count,
              modeIdx < modes.count,
              quantIdx < quants.count,
              encIdx < encoders.count else {
            return nil
        }

        let sampleCount = Int(UInt32(bigEndian: data[(base + 8)..<(base + 12)].withUnsafeBytes {
            $0.loadUnaligned(as: UInt32.self)
        }))
        let uncompressedBytes = Int(UInt32(bigEndian: data[(base + 12)..<(base + 16)].withUnsafeBytes {
            $0.loadUnaligned(as: UInt32.self)
        }))
        guard sampleCount > 0, sampleCount <= maxSampleCount else { return nil }

        let maxAllowedUncompressed: Int
        switch transform {
        case .dpcm2VarintLZFSE, .delta1VarintLZFSE:
            maxAllowedUncompressed = sampleCount * 3
        case .lpcRiceRaw, .lpcRiceLZFSE:
            maxAllowedUncompressed = sampleCount * 2 + ((sampleCount / 1024 + 1) * 64)
        default:
            maxAllowedUncompressed = sampleCount * 2
        }
        guard uncompressedBytes > 0, uncompressedBytes <= maxAllowedUncompressed else { return nil }

        let payload = Data(data[(base + srb2HeaderBytes)...])
        let decodedBytes: Data
        if transform == .rawInt16 || transform == .lpcRiceRaw {
            guard payload.count == uncompressedBytes else { return nil }
            decodedBytes = payload
        } else {
            guard let decompressed = decompressLZFSE(payload, expectedSize: uncompressedBytes) else { return nil }
            decodedBytes = decompressed
        }

        var int16Out = [Int16](repeating: 0, count: sampleCount)
        switch transform {
        case .rawInt16, .rawInt16LZFSE:
            guard decodedBytes.count == sampleCount * 2 else { return nil }
            decodedBytes.withUnsafeBytes { raw in
                let src = raw.bindMemory(to: Int16.self)
                for i in 0..<sampleCount {
                    int16Out[i] = Int16(littleEndian: src[i])
                }
            }
        case .delta1BytePlanesLZFSE:
            guard decodedBytes.count == sampleCount * 2 else { return nil }
            decodedBytes.withUnsafeBytes { raw in
                let bytes = raw.bindMemory(to: UInt8.self)
                var prev: Int16 = 0
                for i in 0..<sampleCount {
                    let residual = Int16(bitPattern: UInt16(bytes[i]) | (UInt16(bytes[sampleCount + i]) << 8))
                    prev = prev &+ residual
                    int16Out[i] = prev
                }
            }
        case .dpcm2BytePlanesLZFSE:
            guard decodedBytes.count == sampleCount * 2 else { return nil }
            decodedBytes.withUnsafeBytes { raw in
                let bytes = raw.bindMemory(to: UInt8.self)
                for i in 0..<sampleCount {
                    let residual = Int16(bitPattern: UInt16(bytes[i]) | (UInt16(bytes[sampleCount + i]) << 8))
                    let pred: Int16
                    if i == 0 {
                        pred = 0
                    } else if i == 1 {
                        pred = int16Out[0]
                    } else {
                        pred = Int16(truncatingIfNeeded: (Int32(int16Out[i - 1]) &* 2) &- Int32(int16Out[i - 2]))
                    }
                    int16Out[i] = pred &+ residual
                }
            }
        case .delta1VarintLZFSE, .dpcm2VarintLZFSE:
            guard decodeZigZagVarints(decodedBytes, count: sampleCount, into: &int16Out) else { return nil }
            if transform == .delta1VarintLZFSE {
                var prev: Int16 = 0
                for i in 0..<sampleCount {
                    prev = prev &+ int16Out[i]
                    int16Out[i] = prev
                }
            } else {
                for i in 0..<sampleCount {
                    let pred: Int16
                    if i == 0 {
                        pred = 0
                    } else if i == 1 {
                        pred = int16Out[0]
                    } else {
                        pred = Int16(truncatingIfNeeded: (Int32(int16Out[i - 1]) &* 2) &- Int32(int16Out[i - 2]))
                    }
                    int16Out[i] = pred &+ int16Out[i]
                }
            }
        case .lpcRiceRaw, .lpcRiceLZFSE:
            guard decodeLPCRice(decodedBytes, sampleCount: sampleCount, into: &int16Out) else { return nil }
        }

        let header = CompanionBinaryHeader(
            language: languages[langIdx],
            mode: modes[modeIdx],
            timestamps: timestamps,
            quantization: quants[quantIdx],
            encoder: encoders[encIdx],
            sampleCount: sampleCount,
            compressed: transform != .rawInt16
        )
        let floats = dequantizeInt16HostOrder(int16Out)
        return (header, floats)
    }

    private static func quantizeToInt16(_ samples: [Float]) -> [Int16] {
        let count = samples.count
        var out = [Int16](repeating: 0, count: count)
        var sanitized: [Float]?
        for i in 0..<count where !samples[i].isFinite {
            if sanitized == nil { sanitized = samples }
            sanitized?[i] = samples[i].isNaN ? 1.0 : (samples[i] > 0 ? 1.0 : -1.0)
        }
        let source = sanitized ?? samples
        var clipped = [Float](repeating: 0, count: count)
        var lo: Float = -1.0
        var hi: Float = 1.0
        var scale: Float = 32_767.0
        source.withUnsafeBufferPointer { srcPtr in
            clipped.withUnsafeMutableBufferPointer { clipPtr in
                guard let s = srcPtr.baseAddress, let c = clipPtr.baseAddress else { return }
                vDSP_vclip(s, 1, &lo, &hi, c, 1, vDSP_Length(count))
                vDSP_vsmul(c, 1, &scale, c, 1, vDSP_Length(count))
                out.withUnsafeMutableBufferPointer { outPtr in
                    guard let o = outPtr.baseAddress else { return }
                    vDSP_vfixr16(c, 1, o, 1, vDSP_Length(count))
                }
            }
        }
        return out
    }

    private static func dequantizeInt16LittleEndian(_ src: UnsafeBufferPointer<Int16>, count: Int) -> [Float] {
        #if _endian(little)
        var floats = [Float](repeating: 0, count: count)
        var divisor: Float = 32_767.0
        guard let s = src.baseAddress else { return floats }
        floats.withUnsafeMutableBufferPointer { dstPtr in
            guard let d = dstPtr.baseAddress else { return }
            vDSP_vflt16(s, 1, d, 1, vDSP_Length(count))
            vDSP_vsdiv(d, 1, &divisor, d, 1, vDSP_Length(count))
        }
        return floats
        #else
        var host = [Int16](repeating: 0, count: count)
        for i in 0..<count {
            host[i] = Int16(littleEndian: src[i])
        }
        return dequantizeInt16HostOrder(host)
        #endif
    }

    private static func dequantizeInt16HostOrder(_ host: [Int16]) -> [Float] {
        let count = host.count
        var floats = [Float](repeating: 0, count: count)
        var divisor: Float = 32_767.0
        host.withUnsafeBufferPointer { srcPtr in
            floats.withUnsafeMutableBufferPointer { dstPtr in
                guard let s = srcPtr.baseAddress, let d = dstPtr.baseAddress else { return }
                vDSP_vflt16(s, 1, d, 1, vDSP_Length(count))
                vDSP_vsdiv(d, 1, &divisor, d, 1, vDSP_Length(count))
            }
        }
        return floats
    }

    @inline(__always)
    private static func appendZigZagVarint(_ value: Int16, to data: inout Data) {
        let s = Int32(value)
        var zz = UInt32(truncatingIfNeeded: (s << 1) ^ (s >> 15)) & 0xFFFF
        while zz >= 0x80 {
            data.append(UInt8(zz & 0x7F) | 0x80)
            zz >>= 7
        }
        data.append(UInt8(zz))
    }

    private static func decodeZigZagVarints(_ data: Data, count: Int, into output: inout [Int16]) -> Bool {
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var cursor = 0
            let len = bytes.count
            for i in 0..<count {
                var shift: UInt32 = 0
                var acc: UInt32 = 0
                while true {
                    guard cursor < len, shift < 21 else { return false }
                    let byte = bytes[cursor]
                    cursor += 1
                    acc |= UInt32(byte & 0x7F) << shift
                    if (byte & 0x80) == 0 { break }
                    shift += 7
                }
                guard acc <= 0xFFFF else { return false }
                let signed = Int32(acc >> 1) ^ -Int32(acc & 1)
                output[i] = Int16(truncatingIfNeeded: signed)
            }
            return cursor == len
        }
    }

    private struct LPCCandidate {
        var order: Int
        var shift: Int
        var wideCoeffs: Bool
        var coeffs: [Int32]
    }

    private static func encodeLPCRice(_ samples: [Int16]) -> Data {
        let blockSize = 1024
        var out = Data()
        out.reserveCapacity(samples.count)
        var residuals = [UInt32](repeating: 0, count: blockSize)
        var bestResiduals = [UInt32](repeating: 0, count: blockSize)
        var candidateCoeffs = (0..<8).map { _ in
            LPCCandidate(order: 1, shift: 12, wideCoeffs: false, coeffs: [Int32](repeating: 0, count: 8))
        }
        var partK = [Int](repeating: 0, count: 4)
        var bestPartK = [Int](repeating: 0, count: 4)
        var fBuf = [Double](repeating: 0, count: blockSize)
        var bBuf = [Double](repeating: 0, count: blockSize)
        var tmpF32 = [Float](repeating: 0, count: blockSize + 256)
        var ltpDbl = [Double](repeating: 0, count: blockSize + 256)
        var burgTmp = [Double](repeating: 0, count: blockSize)
        var bitScratch = [UInt8](repeating: 0, count: blockSize * 4 + 64)

        samples.withUnsafeBufferPointer { sPtr in
            guard let sBase = sPtr.baseAddress else { return }
            let totalCount = sPtr.count
            var start = 0
            while start < totalCount {
                let m = min(blockSize, totalCount - start)
                let s0 = sBase[start]
                var allEqual = true
                for i in 1..<m where sBase[start + i] != s0 {
                    allEqual = false
                    break
                }
                if allEqual {
                    if s0 == 0 {
                        out.append(0x00)
                    } else {
                        out.append(0x01)
                        var le = s0.littleEndian
                        withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
                    }
                    start += m
                    continue
                }

                let candidateCount = computeBurgLPCs(
                    samples: sPtr,
                    start: start,
                    count: m,
                    f: &fBuf,
                    b: &bBuf,
                    tmp: &burgTmp,
                    f32: &tmpF32,
                    into: &candidateCoeffs
                )
                var bestTotalBits = (1 + m * 2) * 8
                var bestCandidateIdx = -1
                var bestPartExp = 0
                var useLTP = false
                var bestLag = 0
                var ltpShift = 13
                var ltpCoeffs: (Int16, Int16, Int16) = (0, 0, 0)

                if candidateCount > 0 {
                    for cIdx in 0..<candidateCount {
                        let cand = candidateCoeffs[cIdx]
                        let order = cand.order
                        let shift = cand.shift
                        let roundBias: Int64 = shift > 0 ? (Int64(1) << (shift - 1)) : 0
                        let resCount = m - order
                        let coeffBytes = order * (cand.wideCoeffs ? 4 : 2)
                        guard resCount > 0 else { continue }

                        cand.coeffs.withUnsafeBufferPointer { cPtr in
                            guard let cBase = cPtr.baseAddress else { return }
                            residuals.withUnsafeMutableBufferPointer { resBuf in
                                guard let rBase = resBuf.baseAddress else { return }
                                switch order {
                                case 2:
                                    let c0 = Int64(cBase[0]), c1 = Int64(cBase[1])
                                    for i in 2..<m {
                                        let idx = start + i
                                        let acc = c0 &* Int64(sBase[idx - 1]) &+ c1 &* Int64(sBase[idx - 2])
                                        let rawPred = (acc + roundBias) >> shift
                                        let pred = min(32767, max(-32768, rawPred))
                                        let res = Int64(sBase[idx]) - pred
                                        rBase[i - 2] = UInt32((res << 1) ^ (res >> 63))
                                    }
                                case 4:
                                    let c0 = Int64(cBase[0]), c1 = Int64(cBase[1]), c2 = Int64(cBase[2]), c3 = Int64(cBase[3])
                                    for i in 4..<m {
                                        let idx = start + i
                                        let acc = c0 &* Int64(sBase[idx - 1]) &+ c1 &* Int64(sBase[idx - 2])
                                            &+ c2 &* Int64(sBase[idx - 3]) &+ c3 &* Int64(sBase[idx - 4])
                                        let rawPred = (acc + roundBias) >> shift
                                        let pred = min(32767, max(-32768, rawPred))
                                        let res = Int64(sBase[idx]) - pred
                                        rBase[i - 4] = UInt32((res << 1) ^ (res >> 63))
                                    }
                                case 8:
                                    let c0 = Int64(cBase[0]), c1 = Int64(cBase[1]), c2 = Int64(cBase[2]), c3 = Int64(cBase[3])
                                    let c4 = Int64(cBase[4]), c5 = Int64(cBase[5]), c6 = Int64(cBase[6]), c7 = Int64(cBase[7])
                                    for i in 8..<m {
                                        let idx = start + i
                                        let acc = c0 &* Int64(sBase[idx - 1]) &+ c1 &* Int64(sBase[idx - 2])
                                            &+ c2 &* Int64(sBase[idx - 3]) &+ c3 &* Int64(sBase[idx - 4])
                                            &+ c4 &* Int64(sBase[idx - 5]) &+ c5 &* Int64(sBase[idx - 6])
                                            &+ c6 &* Int64(sBase[idx - 7]) &+ c7 &* Int64(sBase[idx - 8])
                                        let rawPred = (acc + roundBias) >> shift
                                        let pred = min(32767, max(-32768, rawPred))
                                        let res = Int64(sBase[idx]) - pred
                                        rBase[i - 8] = UInt32((res << 1) ^ (res >> 63))
                                    }
                                default:
                                    for i in order..<m {
                                        var acc: Int64 = 0
                                        let idx = start + i - 1
                                        for j in 0..<order {
                                            acc &+= Int64(cBase[j]) &* Int64(sBase[idx - j])
                                        }
                                        let rawPred = (acc + roundBias) >> shift
                                        let pred = min(32767, max(-32768, rawPred))
                                        let res = Int64(sBase[start + i]) - pred
                                        rBase[i - order] = UInt32((res << 1) ^ (res >> 63))
                                    }
                                }

                                let roBuf = UnsafeBufferPointer(resBuf)
                                let single = optimalRiceK(for: roBuf, lo: 0, hi: resCount)
                                let headerBytes0 = 1 + 1 + 1 + 1 + order * 2 + coeffBytes
                                let bits0 = headerBytes0 * 8 + single.bits
                                if bits0 < bestTotalBits {
                                    bestTotalBits = bits0
                                    bestCandidateIdx = cIdx
                                    bestPartExp = 0
                                    bestPartK[0] = single.k
                                    bestResiduals.withUnsafeMutableBufferPointer { brBuf in
                                        brBuf.baseAddress?.update(from: rBase, count: resCount)
                                    }
                                }
                            }
                        }
                    }

                    if bestCandidateIdx >= 0 {
                        let winCand = candidateCoeffs[bestCandidateIdx]
                        let winOrder = winCand.order
                        let resCount = m - winOrder
                        let coeffBytes = winOrder * (winCand.wideCoeffs ? 4 : 2)
                        if resCount >= 16 {
                            bestResiduals.withUnsafeBufferPointer { bestBuf in
                                let partCount = 4
                                var bits4 = (1 + 1 + 1 + partCount + winOrder * 2 + coeffBytes) * 8
                                for p in 0..<partCount {
                                    let lo = (p * resCount) / partCount
                                    let hi = ((p + 1) * resCount) / partCount
                                    let opt = optimalRiceK(for: bestBuf, lo: lo, hi: hi)
                                    partK[p] = opt.k
                                    bits4 += opt.bits
                                }
                                if bits4 < bestTotalBits {
                                    bestTotalBits = bits4
                                    bestPartExp = 2
                                    for p in 0..<partCount { bestPartK[p] = partK[p] }
                                }
                            }
                        }
                    }
                }

                if start >= 256,
                   let ltp = computePitchLTP(samples: sPtr, start: start, count: m, shift: 13, f32: &tmpF32, dbl: &ltpDbl) {
                    let roundBias: Int64 = ltp.shift > 0 ? (Int64(1) << (ltp.shift - 1)) : 0
                    residuals.withUnsafeMutableBufferPointer { resBuf in
                        guard let rBase = resBuf.baseAddress else { return }
                        let c0 = Int64(ltp.c0), c1 = Int64(ltp.c1), c2 = Int64(ltp.c2)
                        let lag = ltp.lag
                        let sh = ltp.shift
                        for i in 0..<m {
                            let sIdx = start + i
                            let acc = c0 &* Int64(sBase[sIdx - lag + 1])
                                &+ c1 &* Int64(sBase[sIdx - lag])
                                &+ c2 &* Int64(sBase[sIdx - lag - 1])
                            let rawPred = (acc + roundBias) >> sh
                            let pred = min(32767, max(-32768, rawPred))
                            let res = Int64(sBase[sIdx]) - pred
                            rBase[i] = UInt32((res << 1) ^ (res >> 63))
                        }
                        let roBuf = UnsafeBufferPointer(resBuf)
                        let single = optimalRiceK(for: roBuf, lo: 0, hi: m)
                        let bits0 = (1 + 1 + 1 + 1 + 6) * 8 + single.bits
                        if bits0 < bestTotalBits {
                            bestTotalBits = bits0
                            useLTP = true
                            bestLag = lag
                            ltpShift = sh
                            ltpCoeffs = (ltp.c0, ltp.c1, ltp.c2)
                            bestPartExp = 0
                            bestPartK[0] = single.k
                            bestResiduals.withUnsafeMutableBufferPointer { brBuf in
                                brBuf.baseAddress?.update(from: rBase, count: m)
                            }
                        }
                        if m >= 16 {
                            let partCount = 4
                            var bits4 = (1 + 1 + 1 + partCount + 6) * 8
                            for p in 0..<partCount {
                                let lo = (p * m) / partCount
                                let hi = ((p + 1) * m) / partCount
                                let opt = optimalRiceK(for: roBuf, lo: lo, hi: hi)
                                partK[p] = opt.k
                                bits4 += opt.bits
                            }
                            if bits4 < bestTotalBits {
                                bestTotalBits = bits4
                                useLTP = true
                                bestLag = lag
                                ltpShift = sh
                                ltpCoeffs = (ltp.c0, ltp.c1, ltp.c2)
                                bestPartExp = 2
                                for p in 0..<partCount { bestPartK[p] = partK[p] }
                                bestResiduals.withUnsafeMutableBufferPointer { brBuf in
                                    brBuf.baseAddress?.update(from: rBase, count: m)
                                }
                            }
                        }
                    }
                }

                if useLTP, (bestTotalBits + 7) / 8 < (1 + m * 2) {
                    let partCount = 1 << bestPartExp
                    out.append(0x04)
                    out.append(UInt8(bestLag))
                    out.append(UInt8((ltpShift & 0x0F) | ((bestPartExp & 0x03) << 4)))
                    for p in 0..<partCount { out.append(UInt8(bestPartK[p])) }
                    for c in [ltpCoeffs.0, ltpCoeffs.1, ltpCoeffs.2] {
                        var le = c.littleEndian
                        withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
                    }
                    appendPartitionedRiceBits(to: &out, scratch: &bitScratch, residuals: bestResiduals, count: m, partCount: partCount, partK: bestPartK)
                    start += m
                    continue
                }

                if bestCandidateIdx >= 0, (bestTotalBits + 7) / 8 < (1 + m * 2) {
                    let win = candidateCoeffs[bestCandidateIdx]
                    let order = win.order
                    let shift = win.shift
                    let partCount = 1 << bestPartExp
                    let resCount = m - order
                    let meta: UInt8 = UInt8(shift & 0x1F)
                        | UInt8((bestPartExp & 0x03) << 5)
                        | (win.wideCoeffs ? 0x80 : 0)
                    out.append(0x03)
                    out.append(UInt8(order))
                    out.append(meta)
                    for p in 0..<partCount { out.append(UInt8(bestPartK[p])) }
                    for i in 0..<order {
                        var le = sBase[start + i].littleEndian
                        withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
                    }
                    if win.wideCoeffs {
                        for j in 0..<order {
                            var le = win.coeffs[j].littleEndian
                            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
                        }
                    } else {
                        for j in 0..<order {
                            var le = Int16(truncatingIfNeeded: win.coeffs[j]).littleEndian
                            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
                        }
                    }
                    appendPartitionedRiceBits(to: &out, scratch: &bitScratch, residuals: bestResiduals, count: resCount, partCount: partCount, partK: bestPartK)
                    start += m
                    continue
                }

                out.append(0x02)
                for i in 0..<m {
                    var le = sBase[start + i].littleEndian
                    withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
                }
                start += m
            }
        }
        return out
    }

    private static func appendPartitionedRiceBits(
        to out: inout Data,
        scratch: inout [UInt8],
        residuals: [UInt32],
        count: Int,
        partCount: Int,
        partK: [Int]
    ) {
        // Worst-case block output fits well inside count * 4 + 64 bytes when Rice beats raw Int16.
        let maxBytes = max(scratch.count, count * 130 + 64)
        var written = 0
        residuals.withUnsafeBufferPointer { rBuf in
            guard let rBase = rBuf.baseAddress else { return }
            if scratch.count < count * 4 + 64 { scratch = [UInt8](repeating: 0, count: count * 4 + 64) }
            var bitAcc: UInt64 = 0
            var bitCount = 0

            @inline(__always) func flushBytes() {
                while bitCount >= 8 {
                    bitCount -= 8
                    if written == scratch.count {
                        scratch.append(contentsOf: repeatElement(0, count: min(maxBytes - scratch.count, max(1024, scratch.count))))
                    }
                    scratch[written] = UInt8(truncatingIfNeeded: bitAcc >> bitCount)
                    written += 1
                }
            }
            @inline(__always) func writeBits(_ bits: UInt64, bitWidth: Int) {
                bitAcc = (bitAcc << bitWidth) | bits
                bitCount += bitWidth
                if bitCount >= 8 { flushBytes() }
            }

            for p in 0..<partCount {
                let lo = (p * count) / partCount
                let hi = ((p + 1) * count) / partCount
                let k = partK[p]
                let lowMask: UInt64 = (1 << k) - 1
                for i in lo..<hi {
                    let u = rBase[i]
                    let q = Int(u >> k)
                    if q + 1 + k <= 56 {
                        writeBits((UInt64(1) << k) | (UInt64(u) & lowMask), bitWidth: q + 1 + k)
                    } else {
                        var rem = q
                        while rem >= 32 {
                            writeBits(0, bitWidth: 32)
                            rem -= 32
                        }
                        if rem > 0 { writeBits(0, bitWidth: rem) }
                        writeBits((UInt64(1) << k) | (UInt64(u) & lowMask), bitWidth: 1 + k)
                    }
                }
            }
            if bitCount > 0 {
                if written == scratch.count { scratch.append(0) }
                scratch[written] = UInt8(truncatingIfNeeded: bitAcc << (8 - bitCount))
                written += 1
            }
        }
        scratch.withUnsafeBufferPointer { buf in
            if let base = buf.baseAddress, written > 0 {
                out.append(base, count: written)
            }
        }
    }

    private struct RiceBitReader {
        var cursor: Int
        let len: Int
        /// MSB-aligned bit buffer holding `bitCount` valid bits in the top `bitCount` positions of `bitBuf`.
        var bitBuf: UInt64 = 0
        var bitCount = 0

        @inline(__always)
        private mutating func refill(bytes: UnsafeBufferPointer<UInt8>) {
            guard let base = bytes.baseAddress else { return }
            while bitCount <= 56 && cursor < len {
                if bitCount == 0 && cursor + 8 <= len {
                    bitBuf = UnsafeRawPointer(base + cursor).loadUnaligned(as: UInt64.self).bigEndian
                    cursor += 8
                    bitCount = 64
                    return
                }
                bitBuf |= UInt64(base[cursor]) << (56 - bitCount)
                cursor += 1
                bitCount += 8
            }
        }

        /// Rewinds unused whole bytes back into `cursor` after decoding a block.
        mutating func alignToByteBoundary() {
            let extraBytes = bitCount >> 3
            cursor -= extraBytes
            bitCount = 0
            bitBuf = 0
        }

        @inline(__always)
        mutating func nextRiceSample(bytes: UnsafeBufferPointer<UInt8>, k: Int) -> Int64? {
            var q: UInt32 = 0
            while true {
                if bitCount < 32 { refill(bytes: bytes) }
                guard bitCount > 0 else { return nil }
                let lz = bitBuf.leadingZeroBitCount
                if lz < bitCount {
                    q += UInt32(lz)
                    guard q <= 1024 else { return nil }
                    let consume = lz + 1
                    bitBuf = consume == 64 ? 0 : (bitBuf << consume)
                    bitCount -= consume
                    break
                } else {
                    q += UInt32(bitCount)
                    guard q <= 1024 else { return nil }
                    bitBuf = 0
                    bitCount = 0
                }
            }
            let rem: UInt32
            if k == 0 {
                rem = 0
            } else {
                if bitCount < k { refill(bytes: bytes) }
                guard bitCount >= k else { return nil }
                rem = UInt32(bitBuf >> (64 - k))
                bitBuf <<= k
                bitCount -= k
            }
            let u = (q << k) | rem
            return Int64(u >> 1) ^ -Int64(u & 1)
        }
    }

    private static func optimalRiceK(for residuals: UnsafeBufferPointer<UInt32>, lo: Int, hi: Int) -> (k: Int, bits: Int) {
        let count = hi - lo
        guard count > 0 else { return (0, 0) }
        var sumU: UInt64 = 0
        var maxU: UInt32 = 0
        for i in lo..<hi {
            let u = residuals[i]
            sumU &+= UInt64(u)
            if u > maxU { maxU = u }
        }
        var minK = 0
        while (maxU >> minK) > 1024 && minK < 14 { minK += 1 }
        let meanU = max(1, Int(sumU / UInt64(count)))
        var guessK = minK
        while (1 << (guessK + 1)) <= meanU && guessK < 14 { guessK += 1 }
        let loCand = max(minK, guessK - 1)
        let hiCand = min(14, max(minK, guessK + 2))
        let nCand = hiCand - loCand + 1
        // Single-pass evaluation over all candidate Rice parameters (at most 4).
        if nCand == 4 {
            let k0 = loCand, k1 = loCand + 1, k2 = loCand + 2, k3 = loCand + 3
            var b0 = count * (1 + k0), b1 = count * (1 + k1), b2 = count * (1 + k2), b3 = count * (1 + k3)
            for i in lo..<hi {
                let u = Int(residuals[i])
                b0 += u >> k0
                b1 += u >> k1
                b2 += u >> k2
                b3 += u >> k3
            }
            var bestK = k0, bestBits = b0
            if b1 < bestBits { bestBits = b1; bestK = k1 }
            if b2 < bestBits { bestBits = b2; bestK = k2 }
            if b3 < bestBits { bestBits = b3; bestK = k3 }
            return (bestK, bestBits)
        }
        var bestK = guessK
        var bestBits = Int.max
        for candK in loCand...hiCand {
            var bits = count * (1 + candK)
            for i in lo..<hi {
                bits += Int(residuals[i] >> candK)
            }
            if bits < bestBits {
                bestBits = bits
                bestK = candK
            }
        }
        return (bestK, bestBits)
    }

    private static func decodeLPCRice(_ data: Data, sampleCount: Int, into output: inout [Int16]) -> Bool {
        let blockSize = 1024
        return data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var cursor = 0
            var outIdx = 0
            let len = bytes.count
            var coeffs = [Int64](repeating: 0, count: 8)
            var partK = [Int](repeating: 0, count: 4)

            while outIdx < sampleCount {
                let m = min(blockSize, sampleCount - outIdx)
                guard cursor < len else { return false }
                let tag = bytes[cursor]
                cursor += 1
                switch tag {
                case 0x00:
                    for i in 0..<m { output[outIdx + i] = 0 }
                case 0x01:
                    guard cursor + 2 <= len else { return false }
                    let v = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: cursor, as: Int16.self))
                    cursor += 2
                    for i in 0..<m { output[outIdx + i] = v }
                case 0x02:
                    guard cursor + m * 2 <= len else { return false }
                    for i in 0..<m {
                        output[outIdx + i] = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: cursor, as: Int16.self))
                        cursor += 2
                    }
                case 0x03:
                    guard cursor + 2 <= len else { return false }
                    let order = Int(bytes[cursor])
                    let meta = bytes[cursor + 1]
                    cursor += 2
                    let shift = Int(meta & 0x1F)
                    let partExp = Int((meta >> 5) & 0x03)
                    let wideCoeffs = (meta & 0x80) != 0
                    guard (1...8).contains(order), order < m,
                          (0...22).contains(shift),
                          partExp == 0 || partExp == 2 else { return false }
                    let partCount = 1 << partExp
                    let coeffBytes = order * (wideCoeffs ? 4 : 2)
                    guard cursor + partCount + order * 2 + coeffBytes <= len else { return false }
                    for p in 0..<partCount {
                        let k = Int(bytes[cursor])
                        cursor += 1
                        guard (0...14).contains(k) else { return false }
                        partK[p] = k
                    }
                    for i in 0..<order {
                        output[outIdx + i] = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: cursor, as: Int16.self))
                        cursor += 2
                    }
                    if wideCoeffs {
                        for j in 0..<order {
                            coeffs[j] = Int64(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: cursor, as: Int32.self)))
                            cursor += 4
                        }
                    } else {
                        for j in 0..<order {
                            coeffs[j] = Int64(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: cursor, as: Int16.self)))
                            cursor += 2
                        }
                    }
                    var reader = RiceBitReader(cursor: cursor, len: len)
                    let resCount = m - order
                    let roundBias: Int64 = shift > 0 ? (Int64(1) << (shift - 1)) : 0
                    let decodedOK = output.withUnsafeMutableBufferPointer { outBuf -> Bool in
                        guard let oBase = outBuf.baseAddress else { return false }
                        switch order {
                        case 2:
                            let c0 = coeffs[0], c1 = coeffs[1]
                            for p in 0..<partCount {
                                let lo = (p * resCount) / partCount, hi = ((p + 1) * resCount) / partCount, k = partK[p]
                                for resIdx in lo..<hi {
                                    guard let signedRes = reader.nextRiceSample(bytes: bytes, k: k) else { return false }
                                    let sampleIdx = outIdx + 2 + resIdx
                                    let acc = c0 &* Int64(oBase[sampleIdx - 1]) &+ c1 &* Int64(oBase[sampleIdx - 2])
                                    let pred = min(32767, max(-32768, (acc + roundBias) >> shift))
                                    let sample = pred + signedRes
                                    guard sample >= -32768, sample <= 32767 else { return false }
                                    oBase[sampleIdx] = Int16(sample)
                                }
                            }
                        case 4:
                            let c0 = coeffs[0], c1 = coeffs[1], c2 = coeffs[2], c3 = coeffs[3]
                            for p in 0..<partCount {
                                let lo = (p * resCount) / partCount, hi = ((p + 1) * resCount) / partCount, k = partK[p]
                                for resIdx in lo..<hi {
                                    guard let signedRes = reader.nextRiceSample(bytes: bytes, k: k) else { return false }
                                    let sampleIdx = outIdx + 4 + resIdx
                                    let acc = c0 &* Int64(oBase[sampleIdx - 1]) &+ c1 &* Int64(oBase[sampleIdx - 2])
                                        &+ c2 &* Int64(oBase[sampleIdx - 3]) &+ c3 &* Int64(oBase[sampleIdx - 4])
                                    let pred = min(32767, max(-32768, (acc + roundBias) >> shift))
                                    let sample = pred + signedRes
                                    guard sample >= -32768, sample <= 32767 else { return false }
                                    oBase[sampleIdx] = Int16(sample)
                                }
                            }
                        case 8:
                            let c0 = coeffs[0], c1 = coeffs[1], c2 = coeffs[2], c3 = coeffs[3]
                            let c4 = coeffs[4], c5 = coeffs[5], c6 = coeffs[6], c7 = coeffs[7]
                            for p in 0..<partCount {
                                let lo = (p * resCount) / partCount, hi = ((p + 1) * resCount) / partCount, k = partK[p]
                                for resIdx in lo..<hi {
                                    guard let signedRes = reader.nextRiceSample(bytes: bytes, k: k) else { return false }
                                    let sampleIdx = outIdx + 8 + resIdx
                                    let acc = c0 &* Int64(oBase[sampleIdx - 1]) &+ c1 &* Int64(oBase[sampleIdx - 2])
                                        &+ c2 &* Int64(oBase[sampleIdx - 3]) &+ c3 &* Int64(oBase[sampleIdx - 4])
                                        &+ c4 &* Int64(oBase[sampleIdx - 5]) &+ c5 &* Int64(oBase[sampleIdx - 6])
                                        &+ c6 &* Int64(oBase[sampleIdx - 7]) &+ c7 &* Int64(oBase[sampleIdx - 8])
                                    let pred = min(32767, max(-32768, (acc + roundBias) >> shift))
                                    let sample = pred + signedRes
                                    guard sample >= -32768, sample <= 32767 else { return false }
                                    oBase[sampleIdx] = Int16(sample)
                                }
                            }
                        default:
                            for p in 0..<partCount {
                                let lo = (p * resCount) / partCount, hi = ((p + 1) * resCount) / partCount, k = partK[p]
                                for resIdx in lo..<hi {
                                    guard let signedRes = reader.nextRiceSample(bytes: bytes, k: k) else { return false }
                                    var acc: Int64 = 0
                                    let sampleIdx = outIdx + order + resIdx
                                    for j in 0..<order {
                                        acc &+= coeffs[j] &* Int64(oBase[sampleIdx - 1 - j])
                                    }
                                    let pred = min(32767, max(-32768, (acc + roundBias) >> shift))
                                    let sample = pred + signedRes
                                    guard sample >= -32768, sample <= 32767 else { return false }
                                    oBase[sampleIdx] = Int16(sample)
                                }
                            }
                        }
                        return true
                    }
                    guard decodedOK else { return false }
                    reader.alignToByteBoundary()
                    cursor = reader.cursor
                case 0x04:
                    guard cursor + 2 <= len else { return false }
                    let lag = Int(bytes[cursor])
                    let meta = bytes[cursor + 1]
                    cursor += 2
                    let shift = Int(meta & 0x0F)
                    let partExp = Int((meta >> 4) & 0x03)
                    let unusedBits = meta & 0xC0
                    guard unusedBits == 0,
                          lag >= 16, outIdx >= lag + 1,
                          (0...14).contains(shift),
                          partExp == 0 || partExp == 2 else { return false }
                    let partCount = 1 << partExp
                    guard cursor + partCount + 6 <= len else { return false }
                    for p in 0..<partCount {
                        let k = Int(bytes[cursor])
                        cursor += 1
                        guard (0...14).contains(k) else { return false }
                        partK[p] = k
                    }
                    let c0 = Int64(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: cursor, as: Int16.self)))
                    let c1 = Int64(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: cursor + 2, as: Int16.self)))
                    let c2 = Int64(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: cursor + 4, as: Int16.self)))
                    cursor += 6
                    var reader = RiceBitReader(cursor: cursor, len: len)
                    let roundBias: Int64 = shift > 0 ? (Int64(1) << (shift - 1)) : 0
                    let decodedOK = output.withUnsafeMutableBufferPointer { outBuf -> Bool in
                        guard let oBase = outBuf.baseAddress else { return false }
                        for p in 0..<partCount {
                            let lo = (p * m) / partCount
                            let hi = ((p + 1) * m) / partCount
                            let k = partK[p]
                            for resIdx in lo..<hi {
                                guard let signedRes = reader.nextRiceSample(bytes: bytes, k: k) else { return false }
                                let sampleIdx = outIdx + resIdx
                                let acc = c0 &* Int64(oBase[sampleIdx - lag + 1])
                                    &+ c1 &* Int64(oBase[sampleIdx - lag])
                                    &+ c2 &* Int64(oBase[sampleIdx - lag - 1])
                                let rawPred = (acc + roundBias) >> shift
                                let pred = min(32767, max(-32768, rawPred))
                                let sample = pred + signedRes
                                guard sample >= -32768, sample <= 32767 else { return false }
                                oBase[sampleIdx] = Int16(sample)
                            }
                        }
                        return true
                    }
                    guard decodedOK else { return false }
                    reader.alignToByteBoundary()
                    cursor = reader.cursor
                default:
                    return false
                }
                outIdx += m
            }
            return cursor == len
        }
    }

    private static func computePitchLTP(
        samples: UnsafeBufferPointer<Int16>,
        start: Int,
        count: Int,
        shift: Int,
        f32: inout [Float],
        dbl: inout [Double]
    ) -> (lag: Int, shift: Int, c0: Int16, c1: Int16, c2: Int16)? {
        guard let sBase = samples.baseAddress else { return nil }
        let history = 256
        let winLen = history + count
        let winStart = start - history

        // Convert the 1280-sample window once with Accelerate so coarse/fine lag search and 3×3 normal equations run in NEON.
        return f32.withUnsafeMutableBufferPointer { fBuf in
            dbl.withUnsafeMutableBufferPointer { dBuf -> (lag: Int, shift: Int, c0: Int16, c1: Int16, c2: Int16)? in
                guard let fp = fBuf.baseAddress, let dp = dBuf.baseAddress else { return nil }
                vDSP_vflt16(sBase + winStart, 1, fp, 1, vDSP_Length(winLen))
                vDSP_vspdp(fp, 1, dp, 1, vDSP_Length(winLen))

                let xCur = dp + history
                var coarseLag = 0
                var coarseScore = -Double.infinity
                var lag = 17
                while lag <= 254 {
                    let yPtr = xCur - lag
                    var corr = 0.0
                    var energy = 0.0
                    var i = 0
                    while i < count {
                        let y = yPtr[i]
                        corr += xCur[i] * y
                        energy += y * y
                        i += 8
                    }
                    if energy > 1.0 {
                        let norm = (corr * abs(corr)) / energy
                        if norm > coarseScore {
                            coarseScore = norm
                            coarseLag = lag
                        }
                    }
                    lag += 4
                }
                guard coarseLag >= 16, coarseScore > 0 else { return nil }

                var bestLag = coarseLag
                var bestScore = -Double.infinity
                for fineLag in max(17, coarseLag - 4)...min(254, coarseLag + 4) {
                    let yPtr = xCur - fineLag
                    var corr = 0.0
                    var energy = 0.0
                    var i = 0
                    while i < count {
                        let y = yPtr[i]
                        corr += xCur[i] * y
                        energy += y * y
                        i += 4
                    }
                    if energy > 1.0 {
                        let norm = (corr * abs(corr)) / energy
                        if norm > bestScore {
                            bestScore = norm
                            bestLag = fineLag
                        }
                    }
                }
                guard bestLag >= 16, bestScore > 0 else { return nil }

                let nLen = vDSP_Length(count)
                let p0 = xCur - bestLag + 1
                let p1 = xCur - bestLag
                let p2 = xCur - bestLag - 1
                var m00 = 0.0, m01 = 0.0, m02 = 0.0, m11 = 0.0, m12 = 0.0, m22 = 0.0
                var b0 = 0.0, b1 = 0.0, b2 = 0.0
                vDSP_svesqD(p0, 1, &m00, nLen); m00 += 1e-3
                vDSP_dotprD(p0, 1, p1, 1, &m01, nLen)
                vDSP_dotprD(p0, 1, p2, 1, &m02, nLen)
                vDSP_svesqD(p1, 1, &m11, nLen); m11 += 1e-3
                vDSP_dotprD(p1, 1, p2, 1, &m12, nLen)
                vDSP_svesqD(p2, 1, &m22, nLen); m22 += 1e-3
                vDSP_dotprD(xCur, 1, p0, 1, &b0, nLen)
                vDSP_dotprD(xCur, 1, p1, 1, &b1, nLen)
                vDSP_dotprD(xCur, 1, p2, 1, &b2, nLen)

                let det = m00 * (m11 * m22 - m12 * m12)
                    - m01 * (m01 * m22 - m12 * m02)
                    + m02 * (m01 * m12 - m11 * m02)
                guard abs(det) > 1e-6 else { return nil }
                let invDet = 1.0 / det
                let f0 = ((m11 * m22 - m12 * m12) * b0 + (m02 * m12 - m01 * m22) * b1 + (m01 * m12 - m02 * m11) * b2) * invDet
                let f1 = ((m02 * m12 - m01 * m22) * b0 + (m00 * m22 - m02 * m02) * b1 + (m01 * m02 - m00 * m12) * b2) * invDet
                let f2 = ((m01 * m12 - m02 * m11) * b0 + (m01 * m02 - m00 * m12) * b1 + (m00 * m11 - m01 * m01) * b2) * invDet

                let maxAbs = max(abs(f0), max(abs(f1), abs(f2)))
                var actualShift = shift
                while actualShift > 0 && (maxAbs * Double(1 << actualShift)).rounded() > 32_767.0 {
                    actualShift -= 1
                }
                let scale = Double(1 << actualShift)
                func quant(_ v: Double) -> Int16 {
                    Int16(max(-32_767.0, min(32_767.0, (v * scale).rounded())))
                }
                return (bestLag, actualShift, quant(f0), quant(f1), quant(f2))
            }
        }
    }

    private static func computeBurgLPCs(
        samples: UnsafeBufferPointer<Int16>,
        start: Int,
        count: Int,
        f: inout [Double],
        b: inout [Double],
        tmp: inout [Double],
        f32: inout [Float],
        into outCandidates: inout [LPCCandidate]
    ) -> Int {
        let maxOrder = count >= 32 ? 8 : (count >= 8 ? 4 : 0)
        guard maxOrder > 0, let sBase = samples.baseAddress else { return 0 }
        var a = [Double](repeating: 0, count: maxOrder)
        var prev = [Double](repeating: 0, count: maxOrder)
        var candIdx = 0

        f32.withUnsafeMutableBufferPointer { f32Buf in
            f.withUnsafeMutableBufferPointer { fBuf in
                b.withUnsafeMutableBufferPointer { bBuf in
                    tmp.withUnsafeMutableBufferPointer { tBuf in
                        guard let fp = f32Buf.baseAddress, let fBase = fBuf.baseAddress,
                              let bBase = bBuf.baseAddress, let tBase = tBuf.baseAddress else { return }
                        vDSP_vflt16(sBase + start, 1, fp, 1, vDSP_Length(count))
                        vDSP_vspdp(fp, 1, fBase, 1, vDSP_Length(count))
                        memcpy(bBase, fBase, count * MemoryLayout<Double>.size)

                        @inline(__always) func appendCandidate(order: Int, wide: Bool, maxShift: Int, limit: Double) {
                            var maxAbs = 0.0
                            for j in 0..<order {
                                let v = abs(a[j])
                                if v > maxAbs { maxAbs = v }
                            }
                            var shift = maxShift
                            while shift > 0 && (maxAbs * Double(1 << shift)).rounded() > limit {
                                shift -= 1
                            }
                            let scale = Double(1 << shift)
                            outCandidates[candIdx].order = order
                            outCandidates[candIdx].shift = shift
                            outCandidates[candIdx].wideCoeffs = wide
                            for j in 0..<order {
                                let scaled = (a[j] * scale).rounded()
                                outCandidates[candIdx].coeffs[j] = Int32(max(-limit, min(limit, scaled)))
                            }
                            candIdx += 1
                        }

                        for k in 0..<maxOrder {
                            let stepLen = vDSP_Length(count - k - 1)
                            let fSlice = fBase + k + 1
                            let bPrev = bBase + k
                            var num = 0.0, denF = 0.0, denB = 0.0
                            vDSP_dotprD(fSlice, 1, bPrev, 1, &num, stepLen)
                            vDSP_svesqD(fSlice, 1, &denF, stepLen)
                            vDSP_svesqD(bPrev, 1, &denB, stepLen)
                            let den = denF + denB
                            guard den > 1e-9 else { break }
                            let rc = max(-0.999999, min(0.999999, (2.0 * num) / den))
                            a[k] = rc
                            for j in 0..<k {
                                a[j] = prev[j] - rc * prev[k - 1 - j]
                            }
                            for j in 0...k { prev[j] = a[j] }

                            if k + 1 < maxOrder {
                                // Compute disjoint new forward/backward errors via Accelerate FMA before storing into shifted b[k+1..].
                                var negRC = -rc
                                vDSP_vsmaD(bPrev, 1, &negRC, fSlice, 1, tBase, 1, stepLen)
                                vDSP_vsmaD(fSlice, 1, &negRC, bPrev, 1, fSlice, 1, stepLen)
                                memcpy(bBase + k + 1, fSlice, Int(stepLen) * MemoryLayout<Double>.size)
                                memcpy(fSlice, tBase, Int(stepLen) * MemoryLayout<Double>.size)
                            }

                            let order = k + 1
                            if order == 2 {
                                appendCandidate(order: order, wide: false, maxShift: 14, limit: 32_767.0)
                            } else if order == 4 || order == 8 {
                                appendCandidate(order: order, wide: true, maxShift: 22, limit: Double(Int32.max - 1))
                            }
                        }
                    }
                }
            }
        }
        return candIdx
    }

    public static func compressLZFSE(_ input: Data) -> Data? {
        guard !input.isEmpty else { return nil }
        let dstCapacity = input.count
        var dst = Data(count: dstCapacity)
        let written: Int = input.withUnsafeBytes { srcRaw in
            guard let srcPtr = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return dst.withUnsafeMutableBytes { dstRaw in
                guard let dstPtr = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                return compression_encode_buffer(dstPtr, dstCapacity, srcPtr, input.count, nil, COMPRESSION_LZFSE)
            }
        }
        guard written > 0, written < input.count else { return nil }
        return dst.prefix(written)
    }

    private static func decompressLZFSE(_ input: Data, expectedSize: Int) -> Data? {
        guard !input.isEmpty, expectedSize > 0, expectedSize < Int.max else { return nil }
        // Allocate expectedSize + 1 bytes because compression_decode_buffer returns dstCapacity on truncation.
        var dst = Data(count: expectedSize + 1)
        let written: Int = input.withUnsafeBytes { srcRaw in
            guard let srcPtr = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return dst.withUnsafeMutableBytes { dstRaw in
                guard let dstPtr = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                return compression_decode_buffer(dstPtr, expectedSize + 1, srcPtr, input.count, nil, COMPRESSION_LZFSE)
            }
        }
        guard written == expectedSize else { return nil }
        return Data(dst.prefix(expectedSize))
    }

    /// Streaming LZFSE decoder with a hard output cap to prevent HTTP response decompression bombs.
    public static func decompressLZFSEStream(_ input: Data, maxOutputBytes: Int = maxHTTPCompressedPayloadBytes) -> Data? {
        guard !input.isEmpty, maxOutputBytes > 0 else { return nil }
        let dummy = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummy.deallocate() }
        var stream = compression_stream(dst_ptr: dummy, dst_size: 0, src_ptr: dummy, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZFSE) == COMPRESSION_STATUS_OK else {
            return nil
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 32_768
        var scratch = [UInt8](repeating: 0, count: chunkSize)
        var output = Data()
        return input.withUnsafeBytes { srcRaw -> Data? in
            guard let base = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
            stream.src_ptr = base
            stream.src_size = input.count
            while true {
                let status: compression_status = scratch.withUnsafeMutableBufferPointer { dstBuf in
                    guard let dstBase = dstBuf.baseAddress else { return COMPRESSION_STATUS_ERROR }
                    stream.dst_ptr = dstBase
                    stream.dst_size = chunkSize
                    let st = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    let produced = chunkSize - stream.dst_size
                    if produced > 0 {
                        if produced > maxOutputBytes - output.count {
                            return COMPRESSION_STATUS_ERROR
                        }
                        output.append(dstBase, count: produced)
                    }
                    return st
                }
                if status == COMPRESSION_STATUS_END {
                    return output
                }
                if status == COMPRESSION_STATUS_ERROR {
                    return nil
                }
            }
        }
    }
}

public struct DiscoveredCompanionHost: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let host: String
    public let port: UInt16

    public init(name: String, host: String, port: UInt16) {
        self.id = "\(name)@\(host):\(port)"
        self.name = name
        self.host = host
        self.port = port
    }
}

public enum CompanionAuth {
    public static let bonjourServiceType = "_sussurro._tcp"

    public static func generateSecretToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed with OSStatus \(status)")
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Constant-time token comparison via SHA-256 digests so comparison length/timing never leaks.
    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let d1 = Array(SHA256.hash(data: Data(lhs.utf8)))
        let d2 = Array(SHA256.hash(data: Data(rhs.utf8)))
        var diff: UInt8 = 0
        for i in 0..<d1.count {
            diff |= d1[i] ^ d2[i]
        }
        return diff == 0 && !lhs.isEmpty && !rhs.isEmpty
    }

    public static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Keychain-backed storage for paired Mac Companion credentials (shared across host app & keyboard via access group or local keychain).
public struct CompanionKeychainStore: Sendable {
    public let service: String
    public let account: String

    public init(
        service: String = "dev.mneves.Sussurro.companion",
        account: String = "pairedMac"
    ) {
        self.service = service
        self.account = account
    }

    public func save(_ record: CompanionPairingRecord) throws {
        let data = try JSONEncoder().encode(record)
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: data,
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(updateStatus))
        }
        var addQuery = matchQuery
        for (key, value) in attributes {
            addQuery[key] = value
        }
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(addStatus))
        }
    }

    private func storedData() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return data
    }

    static func validRecord(in data: Data) -> CompanionPairingRecord? {
        guard let record = try? JSONDecoder().decode(CompanionPairingRecord.self, from: data),
              CompanionPairingPayload.isValidFingerprint(record.certSHA256) else { return nil }
        return record
    }

    public func load() -> CompanionPairingRecord? {
        storedData().flatMap(Self.validRecord)
    }

    @MainActor
    public func loadForHost() throws -> CompanionPairingRecord? {
        guard let data = storedData() else { return nil }
        if let record = Self.validRecord(in: data) { return record }
        // Leave unreadable or unknown formats intact. Only remove a recognizable unpinned pairing.
        if let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           fields["host"] is String, fields["bearerToken"] is String,
           !CompanionPairingPayload.isValidFingerprint(fields["certSHA256"] as? String ?? "") {
            try delete()
        }
        return nil
    }

    public func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}

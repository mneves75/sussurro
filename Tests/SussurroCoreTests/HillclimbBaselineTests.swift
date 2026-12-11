import Foundation
@testable import SussurroCore
import Testing

struct HillclimbBaselineTests {
    /// Source of the published SRB1 figure (856,851 → 98,965 bytes on this signal). Int16 alone is only ~2.7× smaller
    /// than JSON; the ≥ 8× bound holds only while LZFSE is actually applied, so it guards the compression path.
    @Test func binaryCompanionPayloadIsAtLeastEightTimesSmallerThanJSONOnSpeechLikeSignal() throws {
        // 10.0 seconds @ 16 kHz synthetic speech-like harmonic waveform with pauses, as in real dictation.
        var samples = [Float](repeating: 0, count: 160_000)
        for i in 0..<160_000 {
            let t = Float(i) / 16_000.0
            let gate: Float = ((i / 16_000) % 3 == 2) ? 0.0 : 1.0
            samples[i] = gate * (0.28 * sin(2.0 * .pi * 190.0 * t) + 0.14 * sin(2.0 * .pi * 380.0 * t))
        }

        let json = try JSONEncoder().encode(CompanionTranscribeRequest(
            samples: samples, language: .pt, mode: .clean, timestamps: true, quantization: .int4, encoder: .gpu
        ))
        let jsonRoundTrip = try JSONDecoder().decode(CompanionTranscribeRequest.self, from: json).decodedSamples()
        #expect(jsonRoundTrip?.count == 160_000)

        let binary = try CompanionBinaryCodec.encode(
            samples: samples, language: .pt, mode: .clean, timestamps: true, quantization: .int4, encoder: .gpu
        )
        #expect(binary.count * 8 <= json.count, "binary \(binary.count) B vs JSON \(json.count) B")
        print("[HILLCLIMB] companion_json_bytes=\(json.count) companion_bin_bytes=\(binary.count)")
    }
}

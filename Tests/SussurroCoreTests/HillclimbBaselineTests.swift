import Foundation
@testable import SussurroCore
import Testing

struct HillclimbBaselineTests {
    @Test func measureCompanionJSONAndFormatterBaselines() throws {
        // 10.0 seconds @ 16 kHz speech-like harmonic waveform (with pauses like real dictation)
        var samples = [Float](repeating: 0, count: 160_000)
        for i in 0..<160_000 {
            let t = Float(i) / 16_000.0
            let gate: Float = ((i / 16_000) % 3 == 2) ? 0.0 : 1.0
            samples[i] = gate * (0.28 * sin(2.0 * .pi * 190.0 * t) + 0.14 * sin(2.0 * .pi * 380.0 * t))
        }

        var encodeMsList: [Double] = []
        var jsonBytes = 0
        for _ in 0..<7 {
            let t0 = ContinuousClock.now
            let req = CompanionTranscribeRequest(
                samples: samples,
                language: .pt,
                mode: .clean,
                timestamps: true,
                quantization: .int4,
                encoder: .gpu
            )
            let body = try JSONEncoder().encode(req)
            let decoded = try JSONDecoder().decode(CompanionTranscribeRequest.self, from: body)
            let round = decoded.decodedSamples()
            let dt = ContinuousClock.now - t0
            let ms = Double(dt.components.seconds) * 1_000.0 + Double(dt.components.attoseconds) / 1e15
            encodeMsList.append(ms)
            jsonBytes = body.count
            #expect(round?.count == 160_000)
        }
        let medianCompanionMs = encodeMsList.sorted()[encodeMsList.count / 2]

        var fmtMsList: [Double] = []
        let opts = DictationFormattingOptions(style: .polished, lowercase: false, formatLists: true, spokenPunctuation: true, signature: "-- Sussurro")
        let inputs = [
            "um olá marcus vírgula primeiro testar teclado segundo enviar ponto final",
            "uh i think this works comma new line first item second item period",
            "tipo assim bom dia tudo bem ponto de interrogação",
            "okay yeah sounds good see you at 5",
        ]
        for _ in 0..<7 {
            let t0 = ContinuousClock.now
            var acc = 0
            for idx in 0..<200 {
                let s = DictationStyleFormatter.format(inputs[idx % inputs.count], options: opts, language: idx % 2 == 0 ? .pt : .en)
                acc &+= s.count
            }
            let dt = ContinuousClock.now - t0
            let ms = Double(dt.components.seconds) * 1_000.0 + Double(dt.components.attoseconds) / 1e15
            fmtMsList.append(ms)
            #expect(acc > 0)
        }
        let medianFmtMs = fmtMsList.sorted()[fmtMsList.count / 2]

        var binMsList: [Double] = []
        var binBytes = 0
        for _ in 0..<7 {
            let t0 = ContinuousClock.now
            let body = try CompanionBinaryCodec.encode(
                samples: samples,
                language: .pt,
                mode: .clean,
                timestamps: true,
                quantization: .int4,
                encoder: .gpu
            )
            let decoded = CompanionBinaryCodec.decode(body)
            let dt = ContinuousClock.now - t0
            let ms = Double(dt.components.seconds) * 1_000.0 + Double(dt.components.attoseconds) / 1e15
            binMsList.append(ms)
            binBytes = body.count
            #expect(decoded?.1.count == 160_000)
        }
        let medianBinMs = binMsList.sorted()[binMsList.count / 2]
        #expect(binBytes * 2 <= jsonBytes)

        print("[HILLCLIMB][BASELINE] companion_json_bytes=\(jsonBytes) companion_roundtrip_ms=\(String(format: "%.3f", medianCompanionMs)) formatter_200_ms=\(String(format: "%.3f", medianFmtMs))")
        print("[HILLCLIMB][ITER1] companion_bin_bytes=\(binBytes) companion_bin_roundtrip_ms=\(String(format: "%.3f", medianBinMs))")
    }
}

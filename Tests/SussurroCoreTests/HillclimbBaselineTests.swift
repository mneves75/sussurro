import Foundation
@testable import SussurroCore
import Testing

struct HillclimbBaselineTests {
    /// Verifies SRB2 beats JSON by >= 16x and beats legacy SRB1 (98,965 B) by >= 50% (< 49,482 B)
    /// while remaining 100% lossless at Int16 resolution on both synthetic and real pt-BR speech.
    @Test func binaryCompanionPayloadSRB2CutsWireBytesOverFiftyPercentVsSRB1() throws {
        // 10.0 seconds @ 16 kHz synthetic speech-like harmonic waveform with pauses.
        var samples = [Float](repeating: 0, count: 160_000)
        for i in 0..<160_000 {
            let t = Float(i) / 16_000.0
            let gate: Float = ((i / 16_000) % 3 == 2) ? 0.0 : 1.0
            samples[i] = gate * (0.28 * sin(2.0 * .pi * 190.0 * t) + 0.14 * sin(2.0 * .pi * 380.0 * t))
        }

        let json = try JSONEncoder().encode(CompanionTranscribeRequest(
            samples: samples, language: .pt, mode: .clean, timestamps: true, quantization: .int4, encoder: .gpu
        ))
        let v1 = try CompanionBinaryCodec.encodeLegacyV1(
            samples: samples, language: .pt, mode: .clean, timestamps: true, quantization: .int4, encoder: .gpu
        )
        let v2 = try CompanionBinaryCodec.encode(
            samples: samples, language: .pt, mode: .clean, timestamps: true, quantization: .int4, encoder: .gpu
        )

        let decodedV1 = try #require(CompanionBinaryCodec.decode(v1))
        let decodedV2 = try #require(CompanionBinaryCodec.decode(v2))
        #expect(decodedV2.0.language == .pt)
        #expect(decodedV2.0.mode == .clean)
        #expect(decodedV2.0.timestamps == true)
        #expect(decodedV2.0.quantization == .int4)
        #expect(decodedV2.0.encoder == .gpu)
        #expect(decodedV2.0.sampleCount == 160_000)
        #expect(decodedV2.1 == decodedV1.1)

        // At least 50% smaller than SRB1 (98,965 B -> < 49,482 B) and > 94% smaller than JSON (856,851 B).
        #expect(v2.count * 2 <= v1.count, "SRB2 \(v2.count) B was not <= 50% of SRB1 \(v1.count) B")
        #expect(v2.count * 16 <= json.count, "SRB2 \(v2.count) B vs JSON \(json.count) B")

        // Real pt-BR speech fixture check (lossless Int16 parity + SRB2 strictly <= SRB1).
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let ptWav = root.appendingPathComponent("ios/SussurroIOSTests/Fixtures/pt_br_sample.wav")
        let ptSamples = try AudioFileDecoder.decodeWAV16kMonoFloatForTesting(url: ptWav)
        let ptV1 = try CompanionBinaryCodec.encodeLegacyV1(
            samples: ptSamples, language: .pt, mode: .clean, timestamps: true, quantization: .int4, encoder: .gpu
        )
        let ptV2 = try CompanionBinaryCodec.encode(
            samples: ptSamples, language: .pt, mode: .clean, timestamps: true, quantization: .int4, encoder: .gpu
        )
        let ptDecodedV1 = try #require(CompanionBinaryCodec.decode(ptV1))
        let ptDecodedV2 = try #require(CompanionBinaryCodec.decode(ptV2))
        #expect(ptDecodedV2.1 == ptDecodedV1.1)
        #expect(ptV2.count <= ptV1.count)

        // Response size for about 200 words of ordinary speech with uneven timing. A few repeated words on a regular clock
        // compress to a fraction of this.
        var rng = SplitMix64(seed: 7)
        var clock = 0.0
        let words = Self.dictation.split(separator: " ").map { word in
            let start = clock + Double(rng.nextInt(30)) / 100
            clock = start + 0.08 + Double(word.count * 4 + rng.nextInt(20)) / 100
            return TimedWord(text: String(word), start: start, end: clock)
        }
        let resp = CompanionTranscribeResponse(
            result: TranscriptionResult(
                text: words.map(\.text).joined(separator: " "),
                words: words,
                timing: TimingMetrics(audioSeconds: clock, melMs: 2, encoderMs: 12, decoderMs: 8, alignMs: 2, totalMs: 24, tokenCount: 320)
            ),
            serverName: "Sussurro Mac"
        )
        let rawResp = try JSONEncoder().encode(resp)
        let compResp = try #require(CompanionBinaryCodec.compressLZFSE(rawResp))
        let decompResp = try #require(CompanionBinaryCodec.decompressLZFSEStream(compResp))
        #expect(decompResp == rawResp)
        #expect(compResp.count * 2 <= rawResp.count)

        let srbrResp = CompanionBinaryResponseCodec.encode(resp)
        let srbrComp = CompanionBinaryCodec.compressLZFSE(srbrResp) ?? srbrResp
        #expect(srbrComp.count * 2 <= compResp.count)

        print("[HILLCLIMB] companion_json_bytes=\(json.count) companion_srb1_bytes=\(v1.count) companion_srb2_bytes=\(v2.count) pt_srb1_bytes=\(ptV1.count) pt_srb2_bytes=\(ptV2.count) resp_json_bytes=\(rawResp.count) resp_lzfse_bytes=\(compResp.count) resp_srbr_bytes=\(srbrResp.count) resp_srbr_lzfse_bytes=\(srbrComp.count)")
    }

    private static let dictation = """
    Bom dia, pessoal. Queria dividir com vocês o que combinamos na reunião de ontem e o que ainda falta decidir. Primeiro, a \
    entrega da nova versão continua marcada para quinta-feira, mas só vamos publicar depois que a equipe de testes terminar a \
    última rodada. Se aparecer algum problema grave, a gente adia para a semana seguinte e avisa os clientes com antecedência. \
    Segundo, o relatório de custos ficou pronto e mostra uma queda de doze por cento em relação ao mês passado, principalmente \
    porque desligamos os servidores que ninguém usava mais. Ainda precisamos revisar os contratos antigos, porque dois deles \
    renovam sozinhos em janeiro. Terceiro, a equipe pediu ajuda para organizar o treinamento das pessoas que chegam no começo \
    do ano. Eu posso cuidar da primeira manhã, mas alguém precisa preparar os exemplos e conferir se todos os computadores \
    estão configurados. Por fim, lembrem que na sexta o escritório fecha mais cedo por causa do feriado. Quem tiver alguma \
    dúvida pode responder por aqui mesmo ou me ligar depois do almoço. Vou mandar a lista completa de tarefas até o fim do \
    dia, com o nome de cada responsável e o prazo combinado. Obrigado pelo esforço de todos nas últimas semanas, o resultado \
    ficou muito melhor do que eu esperava.
    """

    @Test func fuzzyVocabularyMatcherAndGlideDecoderLatency() {
        let clock = ContinuousClock()
        let vocab = (0..<250).map { "TermoTecnico\($0)" } + ["Antigravity", "Sussurro", "Kubernetes", "PostgreSQL", "SwiftUI"]
        let transcript = (0..<300).map { i in
            if i % 30 == 0 { return "antigravty" }
            if i % 30 == 15 { return "kuberntes" }
            return "palavra comum texto ditado numero \(i)"
        }.joined(separator: " ")

        let fuzzyStart = clock.now
        var fuzzyOut = ""
        for _ in 0..<10 {
            fuzzyOut = FuzzyVocabularyMatcher.apply(transcript, vocabulary: vocab)
        }
        let fuzzyElapsed = clock.now - fuzzyStart
        let fuzzyMs = Double(fuzzyElapsed.components.seconds) * 1000.0 + Double(fuzzyElapsed.components.attoseconds) / 1e15
        #expect(fuzzyOut.contains("Antigravity"))
        #expect(fuzzyOut.contains("Kubernetes"))

        var centers: [Character: CGPoint] = [:]
        for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            for (column, letter) in letters.enumerated() {
                let x = 20 + 39 * column + [0, 19, 58][row]
                centers[letter] = CGPoint(x: CGFloat(x), y: CGFloat(26 + 52 * row))
            }
        }
        let hidden = Data("Pf hidden\n".utf8)
        let path = "ditado".compactMap { centers[$0] }
        let fillers = (0..<200).map { "d" + String(repeating: "ei", count: $0 % 7 + 1) + "ro" }
        let glideDecoder = KeyboardGlideDecoder(portuguese: Data(("do 5 " + (fillers + ["ditado", "dourado"]).joined(separator: " ")).utf8), english: Data(),
                                                lexicon: KeyboardLexicon(portuguese: hidden, english: hidden))

        let glideStart = clock.now
        var suggestions: [String] = []
        for _ in 0..<25 {
            suggestions = glideDecoder.suggestions(path: path, centers: centers, language: .pt)
        }
        let glideElapsed = clock.now - glideStart
        let glideMs = Double(glideElapsed.components.seconds) * 1000.0 + Double(glideElapsed.components.attoseconds) / 1e15
        #expect(suggestions.first == "ditado")
        print("[HILLCLIMB] fuzzy_10x_ms=\(String(format: "%.2f", fuzzyMs)) glide_25x_ms=\(String(format: "%.2f", glideMs))")
    }
}

private extension AudioFileDecoder {
    static func decodeWAV16kMonoFloatForTesting(url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url)
        guard data.count > 44 else { return [] }
        // Parse standard PCM WAV header dynamically to locate the "data" chunk.
        var cursor = 12
        while cursor + 8 <= data.count {
            let chunkID = String(decoding: data[cursor..<(cursor + 4)], as: UTF8.self)
            let chunkSize = Int(UInt32(littleEndian: data[(cursor + 4)..<(cursor + 8)].withUnsafeBytes {
                $0.loadUnaligned(as: UInt32.self)
            }))
            let payloadStart = cursor + 8
            if chunkID == "data", payloadStart + chunkSize <= data.count {
                return StreamingPCM16Resampler.decodePCM16(Data(data[payloadStart..<(payloadStart + chunkSize)]))
            }
            cursor = payloadStart + chunkSize + (chunkSize & 1)
        }
        return []
    }
}

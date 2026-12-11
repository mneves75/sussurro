import Foundation
import SussurroCore
import Testing

struct CompanionAndSyncTests {
    private actor StubCompanionEngine: TranscriptionEngine {
        var calls = 0

        func status() async -> EngineStatus {
            .ready(quantization: .int4, encoder: .gpu)
        }

        func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {}
        func keepWarm() async {}
        func unload() async {}

        func transcribe(
            samples: [Float],
            language: SupportedLanguage,
            mode: TranscriptMode,
            timestamps: Bool,
            quantization: QuantizationMode,
            encoder: EncoderPreference
        ) async throws -> TranscriptionResult {
            calls += 1
            return TranscriptionResult(
                text: "Transcrito \(samples.count) samples em \(language.rawValue)",
                words: [TimedWord(text: "Transcrito", start: 0.0, end: 0.5)],
                timing: TimingMetrics(audioSeconds: 1.0, melMs: 1, encoderMs: 5, decoderMs: 6, alignMs: 1, totalMs: 13, tokenCount: 6)
            )
        }

        func transcribeFile(
            url: URL,
            language: SupportedLanguage,
            mode: TranscriptMode,
            timestamps: Bool,
            quantization: QuantizationMode,
            encoder: EncoderPreference
        ) async throws -> TranscriptionResult {
            try await transcribe(samples: [0.1], language: language, mode: mode, timestamps: timestamps, quantization: quantization, encoder: encoder)
        }
    }

    @Test func companionLoopbackPairingAuthAndTranscriptionRoundTrip() async throws {
        let engine = StubCompanionEngine()
        let server = CompanionServer(engine: engine, serverName: "TestMac")
        let port = try await server.start(port: 0, localhostOnly: true, advertiseBonjour: false)
        defer { Task { await server.stop() } }
        #expect(port > 0)

        let payload = await server.issuePairingPayload(host: "127.0.0.1")
        let client = CompanionClient(record: nil, timeoutSeconds: 5.0)

        // 1. Health check works once paired or configured
        let pairedRecord = try await client.pair(payload: payload, clientDeviceName: "TestiPhone", useTLS: false)
        #expect(!pairedRecord.bearerToken.isEmpty)
        #expect(pairedRecord.serverName == "TestMac")

        let health = try await client.healthCheck()
        #expect(health.status == "ok")
        #expect(health.engineReady)

        // 2. Replaying the same one-time pairing token must fail with 401 Unauthorized
        let attackerClient = CompanionClient(record: nil, timeoutSeconds: 5.0)
        await #expect(throws: CompanionClientError.unauthorized) {
            _ = try await attackerClient.pair(payload: payload, clientDeviceName: "Attacker", useTLS: false)
        }

        // 3. Invalid bearer token on /transcribe must fail with 401 Unauthorized
        let badRecord = CompanionPairingRecord(
            host: "127.0.0.1",
            port: port,
            bearerToken: "invalid-token",
            serverName: "TestMac",
            useTLS: false
        )
        let badClient = CompanionClient(record: badRecord, timeoutSeconds: 5.0)
        await #expect(throws: CompanionClientError.unauthorized) {
            _ = try await badClient.transcribe(
                samples: [0.1, -0.1, 0.2],
                language: .pt,
                mode: .clean,
                timestamps: true,
                quantization: .int4,
                encoder: .gpu
            )
        }

        // 4. Valid bearer token transcribes over loopback (/transcribe-bin primary) and preserves word timestamps
        let result = try await client.transcribe(
            samples: [0.1, -0.2, 0.3, -0.4],
            language: .pt,
            mode: .clean,
            timestamps: true,
            quantization: .int4,
            encoder: .gpu
        )
        #expect(result.text == "Transcrito 4 samples em pt")
        #expect(result.words.count == 1)
        #expect(await engine.calls == 1)
    }

    @Test func companionBinaryCodecPreservesSamplesWithinPCM16Tolerance() throws {
        var samples = [Float](repeating: 0, count: 16_000)
        for i in samples.indices {
            samples[i] = sin(2.0 * .pi * 220.0 * Float(i) / 16_000.0) * 0.5
        }
        let encoded = try CompanionBinaryCodec.encode(
            samples: samples,
            language: .pt,
            mode: .clean,
            timestamps: true,
            quantization: .int4,
            encoder: .gpu
        )
        let decoded = CompanionBinaryCodec.decode(encoded)
        #expect(decoded != nil)
        #expect(decoded?.0.sampleCount == 16_000)
        #expect(decoded?.0.language == .pt)
        if let round = decoded?.1 {
            var maxErr: Float = 0
            for i in samples.indices {
                maxErr = max(maxErr, abs(samples[i] - round[i]))
            }
            #expect(maxErr < 1e-4)
        }
        #expect(CompanionBinaryCodec.decode(Data("BAD!".utf8)) == nil)
    }

    @Test func constantTimeAuthRejectsMismatchAndEmpty() {
        #expect(CompanionAuth.constantTimeEquals("secret-abc", "secret-abc"))
        #expect(!CompanionAuth.constantTimeEquals("secret-abc", "secret-abd"))
        #expect(!CompanionAuth.constantTimeEquals("", ""))
    }

    @Test func cloudSyncMergerHandlesTombstonesAndPreservesLocalAudio() {
        let idKeep = UUID()
        let idDelete = UUID()
        let tOld = Date(timeIntervalSince1970: 1_000)
        let tNew = Date(timeIntervalSince1970: 2_000)
        let timing = TimingMetrics(audioSeconds: 2, melMs: 1, encoderMs: 2, decoderMs: 3, alignMs: 0, totalMs: 6, tokenCount: 5)

        let localEntryKeep = HistoryEntry(
            id: idKeep,
            createdAt: tOld,
            rawText: "oi",
            finalText: "Oi.",
            language: .pt,
            mode: .clean,
            polishMode: .off,
            quantization: .int4,
            sourceName: "iPhone",
            audioFileName: "clip.m4a",
            words: [TimedWord(text: "Oi.", start: 0, end: 0.4)],
            timing: timing
        )
        let localEntryDelete = HistoryEntry(
            id: idDelete,
            createdAt: tOld,
            rawText: "apagar",
            finalText: "Apagar.",
            language: .pt,
            mode: .clean,
            polishMode: .off,
            quantization: .int4,
            sourceName: "iPhone",
            words: [],
            timing: timing
        )
        let remoteEntryKeepUpdated = HistoryEntry(
            id: idKeep,
            createdAt: tNew,
            rawText: "oi marcus",
            finalText: "Oi, Marcus.",
            language: .pt,
            mode: .clean,
            polishMode: .fixPunctuationAndTerms,
            quantization: .int4,
            sourceName: "Mac",
            audioFileName: nil,
            words: [],
            timing: timing
        )

        let rule1 = ReplacementRule(find: "coerimetal", replace: "cohere-metal")
        let rule2 = ReplacementRule(find: "sussuro", replace: "Sussurro")

        let local = SyncSnapshot(
            entries: [localEntryKeep, localEntryDelete],
            entryTombstones: [],
            rules: [rule1],
            ruleTombstones: [],
            updatedAt: tOld
        )
        let remote = SyncSnapshot(
            entries: [remoteEntryKeepUpdated],
            entryTombstones: [SyncTombstone(id: idDelete, deletedAt: tNew)],
            rules: [rule1, rule2],
            ruleTombstones: [],
            updatedAt: tNew
        )

        let merged = CloudSyncMerger.merge(local: local, remote: remote)
        #expect(merged.entries.count == 1)
        #expect(merged.entries.first?.id == idKeep)
        #expect(merged.entries.first?.finalText == "Oi, Marcus.")
        #expect(merged.entries.first?.audioFileName == "clip.m4a")
        #expect(merged.entries.first?.words.count == 1)
        #expect(merged.rules.map(\.id) == [rule1.id, rule2.id])
    }

    @Test func localAPIRequestGuardBlocksCrossOriginAndNonLoopbackHosts() {
        #expect(LocalAPIRequestGuard.validateLoopbackHeaders(host: "127.0.0.1:8421", origin: nil, port: 8421) == nil)
        #expect(LocalAPIRequestGuard.validateLoopbackHeaders(host: "localhost:8421", origin: nil, port: 8421) == nil)
        #expect(LocalAPIRequestGuard.validateLoopbackHeaders(host: "[::1]:8421", origin: nil, port: 8421) == nil)

        #expect(LocalAPIRequestGuard.validateLoopbackHeaders(host: "127.0.0.1:8421", origin: "https://evil.example", port: 8421) != nil)
        #expect(LocalAPIRequestGuard.validateLoopbackHeaders(host: "evil.localhost.attacker:8421", origin: nil, port: 8421) != nil)
        #expect(LocalAPIRequestGuard.validateLoopbackHeaders(host: nil, origin: nil, port: 8421) != nil)
    }

    @Test func loopbackOpenAIHealthAndMultipartTranscriptionWithSecurityHardening() async throws {
        let engine = StubCompanionEngine()
        let server = CompanionServer(engine: engine, serverName: "TestMac")
        let port = try await server.start(
            port: 0,
            localhostOnly: true,
            advertiseBonjour: false,
            localOpenAIAPIEnabled: true
        )
        defer { Task { await server.stop() } }

        // 1. /v1/health succeeds on 127.0.0.1 without Origin
        let healthURL = URL(string: "http://127.0.0.1:\(port)/v1/health")!
        let (healthData, healthResp) = try await URLSession.shared.data(from: healthURL)
        #expect((healthResp as? HTTPURLResponse)?.statusCode == 200)
        let decodedHealth = try JSONDecoder().decode(CompanionHealthResponse.self, from: healthData)
        #expect(decodedHealth.engineReady)

        // 2. Cross-origin browser request must be rejected with 403 Forbidden
        var csrfReq = URLRequest(url: healthURL)
        csrfReq.setValue("https://attacker.example", forHTTPHeaderField: "Origin")
        let (_, csrfResp) = try await URLSession.shared.data(for: csrfReq)
        #expect((csrfResp as? HTTPURLResponse)?.statusCode == 403)

        // 3. Build a tiny valid 16 kHz mono WAV file and upload via multipart/form-data
        let wavURL = FileManager.default.temporaryDirectory.appendingPathComponent("test-openai-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wavURL) }
        let samples = (0..<3200).map { i in Float(0.2 * sin(2.0 * .pi * 440.0 * Double(i) / 16_000.0)) }
        try AudioCaptureEngine.writeWAV(samples: samples, to: wavURL)
        let wavData = try Data(contentsOf: wavURL)

        let boundary = "----SussurroBoundary12345"
        var body = Data()
        func appendStr(_ s: String) { body.append(contentsOf: s.utf8) }
        appendStr("--\(boundary)\r\nContent-Disposition: form-data; name=\"language\"\r\n\r\npt\r\n")
        appendStr("--\(boundary)\r\nContent-Disposition: form-data; name=\"response_format\"\r\n\r\nverbose_json\r\n")
        appendStr("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"clip.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(wavData)
        appendStr("\r\n--\(boundary)--\r\n")

        var uploadReq = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/audio/transcriptions")!)
        uploadReq.httpMethod = "POST"
        uploadReq.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        uploadReq.httpBody = body

        let (respData, uploadResp) = try await URLSession.shared.data(for: uploadReq)
        #expect((uploadResp as? HTTPURLResponse)?.statusCode == 200)
        struct VerboseOut: Decodable {
            let task: String
            let language: String
            let text: String
            let words: [TimedWord]
        }
        let verbose = try JSONDecoder().decode(VerboseOut.self, from: respData)
        #expect(verbose.task == "transcribe")
        #expect(verbose.language == "pt")
        #expect(verbose.text.contains("em pt"))
        #expect(verbose.words.count == 1)

        // 4. Multipart binary payload containing boundary-like bytes (`--boundaryX`) must NOT truncate
        let trickyBodyPrefix = "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"tricky.wav\"\r\n\r\n"
        let trickyAudio = Data("RIFFabcd\r\n--\(boundary)XefghWAVE".utf8)
        let trickyBodySuffix = "\r\n--\(boundary)--\r\n"
        var fullTricky = Data(trickyBodyPrefix.utf8)
        fullTricky.append(trickyAudio)
        fullTricky.append(Data(trickyBodySuffix.utf8))
        let parsedTricky = LocalAPIRequestGuard.parseMultipartFormData(body: fullTricky, boundary: boundary)
        #expect(parsedTricky.count == 1)
        #expect(parsedTricky.first?.data == trickyAudio)

        // 5. Quoted Host header produces valid JSON error body (no unescaped injection)
        var badHostReq = URLRequest(url: healthURL)
        badHostReq.setValue("evil\"host", forHTTPHeaderField: "Host")
        let (badHostData, badHostResp) = try await URLSession.shared.data(for: badHostReq)
        #expect((badHostResp as? HTTPURLResponse)?.statusCode == 403)
        let parsedJSON = try JSONSerialization.jsonObject(with: badHostData) as? [String: Any]
        #expect(parsedJSON?["error"] is String)
    }
}

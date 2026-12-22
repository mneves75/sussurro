import Foundation
import Network
@testable import SussurroCore
import Synchronization
import Testing

struct CompanionAndSyncTests {
    private actor StubCompanionEngine: TranscriptionEngine {
        var calls = 0
        let delay: Duration

        init(delay: Duration = .zero) {
            self.delay = delay
        }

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
            if delay > .zero {
                try await Task.sleep(for: delay)
            }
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

        let payload = try #require(await server.issuePairingPayload(host: "127.0.0.1"))
        let client = CompanionClient(record: nil, timeoutSeconds: 5.0)

        // 1. Health check works once paired or configured
        let pairedRecord = try await client.pair(payload: payload, clientDeviceName: "TestiPhone")
        #expect(!pairedRecord.bearerToken.isEmpty)
        #expect(pairedRecord.serverName == "TestMac")

        let health = try await client.healthCheck()
        #expect(health.status == "ok")
        #expect(health.engineReady)

        // 2. Replaying the same one-time pairing token must fail with 401 Unauthorized
        let attackerClient = CompanionClient(record: nil, timeoutSeconds: 5.0)
        await #expect(throws: CompanionClientError.unauthorized) {
            _ = try await attackerClient.pair(payload: payload, clientDeviceName: "Attacker")
        }

        // 3. Invalid bearer token on /transcribe must fail with 401 Unauthorized
        let badRecord = CompanionPairingRecord(
            host: "127.0.0.1",
            port: port,
            certSHA256: payload.certSHA256,
            bearerToken: "invalid-token",
            serverName: "TestMac"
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

        // 5. Deferring configuration leaves both nil and previously configured clients untouched until explicitly applied.
        let stagedPayload = try #require(await server.issuePairingPayload(host: "127.0.0.1"))
        let stagedClient = CompanionClient(record: nil, timeoutSeconds: 5.0)
        _ = try await stagedClient.pair(
            payload: stagedPayload,
            clientDeviceName: "TestiPhone",
            configureOnSuccess: false
        )
        #expect(await stagedClient.configuredRecord == nil)
        await #expect(throws: CompanionClientError.notConfigured) {
            _ = try await stagedClient.healthCheck()
        }

        let existingPayload = try #require(await server.issuePairingPayload(host: "127.0.0.1"))
        let existingClient = CompanionClient(record: pairedRecord, timeoutSeconds: 5.0)
        let deferredRecord = try await existingClient.pair(
            payload: existingPayload,
            clientDeviceName: "TestiPhone",
            configureOnSuccess: false
        )
        #expect(deferredRecord.serverName == "TestMac")
        #expect(await existingClient.configuredRecord == pairedRecord)
    }

    /// An older code may still be in a screenshot or a synced clipboard, so only the newest one pairs.
    @Test func companionPairsOnlyWithTheNewestCode() async throws {
        let server = CompanionServer(engine: StubCompanionEngine(), serverName: "TestMac")
        _ = try await server.start(port: 0, localhostOnly: true, advertiseBonjour: false)
        defer { Task { await server.stop() } }
        let client = CompanionClient(record: nil, timeoutSeconds: 5.0)
        func expectRefusal(of code: CompanionPairingPayload) async {
            await #expect(throws: CompanionClientError.unauthorized) {
                _ = try await client.pair(payload: code, clientDeviceName: "TestiPhone")
            }
        }

        let replaced = try #require(await server.issuePairingPayload(host: "127.0.0.1"))
        let newest = try #require(await server.issuePairingPayload(host: "127.0.0.1"))
        await expectRefusal(of: replaced)
        _ = try await client.pair(payload: newest, clientDeviceName: "TestiPhone")

        let unused = try #require(await server.issuePairingPayload(host: "127.0.0.1"))
        let port = try await server.start(port: 0, localhostOnly: true, advertiseBonjour: false)
        await expectRefusal(of: CompanionPairingPayload(
            host: unused.host, port: port, certSHA256: unused.certSHA256,
            pairingToken: unused.pairingToken, deviceName: unused.deviceName
        ))
    }

    @Test func restartingAsLocalAPIClosesCompanionSessions() async throws {
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        defer { release.continuation.finish() }
        let engine = GatedCompanionEngine(
            onStart: { started.continuation.yield() },
            waitRelease: { for await _ in release.stream { break } }
        )
        let server = CompanionServer(engine: engine, serverName: "TestMac")
        try await server.start(localhostOnly: true)
        defer { Task { await server.stop() } }
        let code = try #require(await server.issuePairingPayload())
        let client = CompanionClient(record: nil)
        _ = try await client.pair(payload: code, clientDeviceName: "TestiPhone")
        let request = Task {
            try await client.transcribe(samples: [0.5], language: .pt, mode: .clean,
                                        timestamps: false, quantization: .int4, encoder: .gpu)
        }
        try await Self.withTimeout(seconds: 3) {
            for await _ in started.stream { return }
        }
        try await server.start(localOpenAIAPIEnabled: true)
        #expect(await server.issuePairingPayload() == nil)
        release.continuation.finish()
        await #expect(throws: (any Error).self) { _ = try await request.value }
    }

    /// The connection watchdog bounds only request *receipt*; a transcription slower than that window must
    /// still be answered instead of the connection being cancelled mid-inference.
    @Test func companionWatchdogDoesNotKillSlowTranscription() async throws {
        // Receipt includes the TLS handshake. Give a busy CI runner time for it, then exceed the entire
        // receipt window inside the engine so a watchdog that stays armed still fails the test.
        let engine = StubCompanionEngine(delay: .seconds(3))
        let server = CompanionServer(engine: engine, serverName: "TestMac", requestReceiveTimeout: .seconds(2))
        _ = try await server.start(port: 0, localhostOnly: true, advertiseBonjour: false)
        defer { Task { await server.stop() } }
        let payload = try #require(await server.issuePairingPayload(host: "127.0.0.1"))
        let client = CompanionClient(record: nil, timeoutSeconds: 5.0)
        _ = try await client.pair(payload: payload, clientDeviceName: "TestiPhone")

        let result = try await client.transcribe(
            samples: [0.1, -0.2, 0.3],
            language: .pt,
            mode: .clean,
            timestamps: false,
            quantization: .int4,
            encoder: .gpu
        )
        #expect(result.text == "Transcrito 3 samples em pt")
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

    @Test func cloudMergeSendsOnlyContentChanges() throws {
        var before = 0
        var after = 0
        let time = Date(timeIntervalSince1970: 1_700_000_000.25)
        for count in [1, 10, 100, 200] {
            let words = (0..<count).map { "term-\($0)" }
            var local = SyncSnapshot(personalVocabulary: words, vocabularyAddedAt: ["term-0": time], updatedAt: time)
            let first = try CloudSyncMerger.plan(local: local, remotePayload: nil)
            let remote = try #require(first.upload)
            local.updatedAt = time.addingTimeInterval(120)
            let repeatPlan = try CloudSyncMerger.plan(local: local, remotePayload: remote)
            #expect(repeatPlan.upload == nil)
            #expect(repeatPlan.merged.personalVocabulary == words)
            before += remote.count + (try SyncSnapshot.encodeCloudPayload(local)).count
            after += remote.count + (repeatPlan.upload?.count ?? 0)

            local.personalVocabulary.append("new")
            let changed = try CloudSyncMerger.plan(local: local, remotePayload: remote)
            let uploaded = try #require(changed.upload)
            #expect(try SyncSnapshot.decodeCloudPayload(uploaded).personalVocabulary == words + ["new"])
            #expect(throws: (any Error).self) { try CloudSyncMerger.plan(local: local, remotePayload: Data([0])) }
        }
        print("[sync] unchanged snapshot payload bytes, both directions: \(before) -> \(after)")
        #expect(after * 2 <= before)
    }

    @Test func equalTimestampHistoryConvergesBeforeTruncation() {
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        let timing = TimingMetrics(audioSeconds: 1, melMs: 0, encoderMs: 1, decoderMs: 1, alignMs: 0, totalMs: 2, tokenCount: 1)
        let entries = (0..<20).map { i in
            HistoryEntry(id: UUID(), createdAt: time, rawText: "raw", finalText: String(i),
                         language: .pt, mode: .clean, polishMode: .off, quantization: .int4,
                         sourceName: "Test", words: [], timing: timing)
        }
        let sorted = entries.sorted { $0.id.uuidString < $1.id.uuidString }
        for limit in 1...entries.count {
            let local = SyncSnapshot(entries: Array(entries.prefix(limit)))
            let remote = SyncSnapshot(entries: Array(entries.dropFirst(limit).reversed()))
            let merged = CloudSyncMerger.merge(local: local, remote: remote, maxEntries: limit)
            #expect(merged.entries.map(\.id) == sorted.prefix(limit).map(\.id))
        }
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

        // The pairing routes exist only on the encrypted server.
        #expect(await Self.rawStatusLine(port: port, request: "GET /health HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 404"))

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

    /// A deletion on device A must win against device B syncing *later* while still holding the word, unless B
    /// re-added the word after the deletion. Snapshot-level `updatedAt` cannot decide this; per-word add time can.
    @Test func vocabularyDeletionPropagatesToADeviceThatSyncsLater() {
        let t = { (s: Double) in Date(timeIntervalSince1970: s) }
        let deviceA = SyncSnapshot(
            personalVocabulary: ["Sussurro"],
            vocabularyTombstones: ["imarcus": t(2_000)],
            vocabularyAddedAt: ["sussurro": t(500)],
            updatedAt: t(2_000)
        )
        let deviceBLater = SyncSnapshot(
            personalVocabulary: ["iMarcus", "Sussurro"],
            vocabularyAddedAt: ["imarcus": t(1_000), "sussurro": t(500)],
            updatedAt: t(3_000)
        )
        let merged = CloudSyncMerger.merge(local: deviceBLater, remote: deviceA)
        #expect(merged.personalVocabulary == ["Sussurro"])
        #expect(merged.vocabularyAddedAt["imarcus"] == nil)

        // Legacy snapshot without add times: the tombstone still wins.
        let legacyB = SyncSnapshot(personalVocabulary: ["iMarcus", "Sussurro"], updatedAt: t(3_000))
        #expect(CloudSyncMerger.merge(local: legacyB, remote: deviceA).personalVocabulary == ["Sussurro"])

        // An explicit re-add after the deletion resurrects the word on every device.
        let reAdded = SyncSnapshot(
            personalVocabulary: ["iMarcus", "Sussurro"],
            vocabularyAddedAt: ["imarcus": t(4_000), "sussurro": t(500)],
            updatedAt: t(4_000)
        )
        let afterReAdd = CloudSyncMerger.merge(local: reAdded, remote: deviceA)
        #expect(afterReAdd.personalVocabulary == ["iMarcus", "Sussurro"])
        #expect(afterReAdd.vocabularyAddedAt["imarcus"] == t(4_000))
        #expect(CloudSyncMerger.merge(local: deviceA, remote: afterReAdd).personalVocabulary.contains("iMarcus"))
    }

    /// The CloudKit payload must decode with the same date strategy it was encoded with; otherwise every sync
    /// silently treats the remote snapshot as absent and overwrites it with the local one.
    @Test func cloudPayloadRoundTripsThroughTheSyncCodec() throws {
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        let snapshot = SyncSnapshot(
            personalVocabulary: ["Sussurro"],
            vocabularyTombstones: ["imarcus": t],
            vocabularyAddedAt: ["sussurro": t],
            updatedAt: t
        )
        let decoded = try SyncSnapshot.decodeCloudPayload(SyncSnapshot.encodeCloudPayload(snapshot))
        #expect(decoded == snapshot)
        #expect(throws: (any Error).self) { try SyncSnapshot.decodeCloudPayload(Data("not json".utf8)) }
    }

    /// Ambiguous request framing (duplicate Content-Length, Transfer-Encoding) is refused with 400.
    @Test func companionRejectsAmbiguousHTTPFraming() async throws {
        let server = CompanionServer(engine: StubCompanionEngine(), serverName: "TestMac")
        let port = try await server.start(port: 0, localhostOnly: true, advertiseBonjour: false, localOpenAIAPIEnabled: true)
        defer { Task { await server.stop() } }

        let duplicate = "POST /v1/health HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Length: 0\r\nContent-Length: 5\r\n\r\nhello"
        #expect(await Self.rawStatusLine(port: port, request: duplicate).hasPrefix("HTTP/1.1 400"))
        let chunked = "POST /v1/health HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n"
        #expect(await Self.rawStatusLine(port: port, request: chunked).hasPrefix("HTTP/1.1 400"))
        let wellFormed = "GET /v1/health HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n"
        #expect(await Self.rawStatusLine(port: port, request: wellFormed).hasPrefix("HTTP/1.1 200"))
    }

    @Test func companionRefusesLargeBodiesBeforeAuthorizationWithoutBufferingThem() async throws {
        let server = CompanionServer(engine: StubCompanionEngine(), serverName: "TestMac")
        let port = try await server.start(port: 0, localhostOnly: true)
        defer { Task { await server.stop() } }
        await server.authorizeBearerToken("paired-token")

        // Only headers are sent: an unpaired peer announcing a 10 MiB body is refused at once, not after buffering it.
        let unpaired = "POST /transcribe-bin HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 10485760\r\n\r\n"
        #expect(await Self.rawStatusLine(port: port, request: unpaired, encrypted: true).hasPrefix("HTTP/1.1 401"))
        let wrongToken = "POST /transcribe HTTP/1.1\r\nAuthorization: Bearer nope\r\nContent-Length: 10485760\r\n\r\n"
        #expect(await Self.rawStatusLine(port: port, request: wrongToken, encrypted: true).hasPrefix("HTTP/1.1 401"))
        // A small unauthenticated body is still read and routed (pairing needs it).
        let pair = "POST /pair HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}"
        #expect(await Self.rawStatusLine(port: port, request: pair, encrypted: true).hasPrefix("HTTP/1.1 400"))
        // A paired peer may still announce a large body: the server keeps waiting for it instead of refusing.
        let paired = "POST /transcribe-bin HTTP/1.1\r\nAuthorization: Bearer paired-token\r\nContent-Length: 10485760\r\n\r\n"
        #expect(await Self.rawStatusLine(port: port, request: paired, encrypted: true, receiveTimeoutMs: 500) == "no response")
    }

    /// Sends the text as it is and returns the start of the reply, or "no response" when the server waits for more.
    private static func rawStatusLine(
        port: UInt16, request: String, encrypted: Bool = false, receiveTimeoutMs: Int = 5_000
    ) async -> String {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in complete(true) }, .global())
        let connection = NWConnection(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: encrypted ? NWParameters(tls: tls) : .tcp
        )
        let sendTimeout = Task {
            try await Task.sleep(for: .seconds(5))
            connection.forceCancel()
        }
        defer { connection.cancel() }
        connection.start(queue: .global())
        let sent = await withCheckedContinuation { continuation in
            connection.send(content: Data(request.utf8), completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
        sendTimeout.cancel()
        guard sent else { return "send failed" }
        let expired = Mutex(false)
        let timeout = Task {
            try await Task.sleep(for: .milliseconds(receiveTimeoutMs))
            expired.withLock { $0 = true }
            connection.forceCancel()
        }
        defer { timeout.cancel() }
        return await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 512) { data, _, _, _ in
                let result = data.map { String(decoding: $0, as: UTF8.self) }
                continuation.resume(returning: result ?? (expired.withLock { $0 } ? "no response" : "closed"))
            }
        }
    }

    @MainActor @Test func companionSessionControllerGuardsSaveFailureRoutingWindowAndConcurrentUnpair() async throws {
        let recordA = CompanionPairingRecord(
            host: "10.0.0.1",
            port: 7443,
            certSHA256: "pin-a",
            bearerToken: "token-a",
            serverName: "MacA"
        )
        let recordB = CompanionPairingRecord(
            host: "10.0.0.2",
            port: 7443,
            certSHA256: "pin-b",
            bearerToken: "token-b",
            serverName: "MacB"
        )
        let recordC = CompanionPairingRecord(
            host: "10.0.0.3",
            port: 7443,
            certSHA256: "pin-c",
            bearerToken: "token-c",
            serverName: "MacC"
        )
        let payload = CompanionPairingPayload(host: "10.0.0.2", port: 7443, certSHA256: "pin-b", pairingToken: "pair-tok", deviceName: "MacB")
        enum TestError: Error { case keychainFailed }

        // Case 1: Keychain save failure preserves existing Mac A everywhere.
        let client1 = CompanionClient(record: recordA, timeoutSeconds: 5.0)
        let controller1 = CompanionSessionController(
            client: client1,
            initialRecord: recordA,
            hasConfirmedConsent: true,
            saveRecord: { _ in throw TestError.keychainFailed },
            deleteRecord: {},
            pairAction: { _, _ in recordB }
        )
        let res1 = await controller1.pair(payload: payload, clientDeviceName: "TestiPhone")
        guard case .failure = res1 else {
            Issue.record("Expected failure when Keychain save throws")
            return
        }
        #expect(controller1.pairedRecord == recordA)
        #expect(controller1.syncedRecord == recordA)
        #expect(controller1.canRoute(preference: .auto))
        #expect(await client1.configuredRecord == recordA)

        // Case 2: Routing is disabled while actor reconfigures A -> B, then resumes cleanly on B.
        var savedCount = 0
        let client2 = CompanionClient(record: recordA, timeoutSeconds: 5.0)
        let controller2 = CompanionSessionController(
            client: client2,
            initialRecord: recordA,
            hasConfirmedConsent: true,
            saveRecord: { _ in savedCount += 1 },
            deleteRecord: {},
            pairAction: { _, _ in recordB }
        )
        var configuredAfterPair: CompanionPairingRecord?
        var autoAllowedDuringTransition = true
        var companionOnlyAllowedDuringTransition = true
        var syncedDuringTransition: CompanionPairingRecord?
        var pairedDuringTransition: CompanionPairingRecord?
        let res2 = await controller2.pair(
            payload: payload,
            clientDeviceName: "TestiPhone",
            onBeforeConfigure: {
                autoAllowedDuringTransition = controller2.canRoute(preference: .auto)
                companionOnlyAllowedDuringTransition = controller2.canRoute(preference: .companionOnly)
                syncedDuringTransition = controller2.syncedRecord
                pairedDuringTransition = controller2.pairedRecord
            }
        )
        configuredAfterPair = await client2.configuredRecord
        guard case let .success(paired2) = res2 else {
            Issue.record("Expected successful pairing to Mac B")
            return
        }
        #expect(savedCount == 1)
        #expect(paired2 == recordB)
        #expect(pairedDuringTransition == recordB)
        #expect(syncedDuringTransition == nil)
        #expect(!autoAllowedDuringTransition)
        #expect(!companionOnlyAllowedDuringTransition)
        #expect(controller2.syncedRecord == recordB)
        #expect(controller2.canRoute(preference: .auto))
        #expect(configuredAfterPair == recordB)

        // Case 3: Unpairing during in-flight /pair suppresses save, stale status, and actor config.
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let started = AsyncStream<Void>.makeStream()
        var savedAfterUnpair = false
        let client3 = CompanionClient(record: recordA, timeoutSeconds: 5.0)
        let controller3 = CompanionSessionController(
            client: client3,
            initialRecord: recordA,
            hasConfirmedConsent: true,
            saveRecord: { _ in savedAfterUnpair = true },
            deleteRecord: {},
            pairAction: { _, _ in
                started.continuation.yield()
                for await _ in gate.stream { break }
                return recordC
            }
        )
        let pairTask = Task {
            await controller3.pair(payload: payload, clientDeviceName: "TestiPhone")
        }
        for await _ in started.stream { break }
        #expect(controller3.unpair())
        gate.continuation.finish()
        let res3 = await pairTask.value
        #expect(res3 == nil)
        #expect(!savedAfterUnpair)
        #expect(controller3.pairedRecord == nil)
        #expect(controller3.syncedRecord == nil)
        #expect(!controller3.hasConfirmedConsent)
        #expect(!controller3.canRoute(preference: .auto))
        await controller3.waitForSync()
        #expect(await client3.configuredRecord == nil)

        // Case 4: Unpairing during existing-pairing confirmation keeps actor & routing nil.
        let client4 = CompanionClient(record: nil, timeoutSeconds: 5.0)
        let controller4 = CompanionSessionController(
            client: client4,
            initialRecord: recordA,
            hasConfirmedConsent: false,
            saveRecord: { _ in },
            deleteRecord: {}
        )
        #expect(!controller4.canRoute(preference: .auto))
        let confirmed4 = await controller4.confirmExisting {
            _ = controller4.unpair()
        }
        #expect(!confirmed4)
        #expect(controller4.pairedRecord == nil)
        #expect(controller4.syncedRecord == nil)
        #expect(!controller4.canRoute(preference: .auto))
        await controller4.waitForSync()
        #expect(await client4.configuredRecord == nil)

        // Case 5: Re-pairing A -> B suspends Mac A during /pair handshake and restores A on failure.
        let started5 = AsyncStream<Void>.makeStream()
        let gate5 = AsyncStream<Void>.makeStream()
        defer { gate5.continuation.finish() }
        let client5 = CompanionClient(record: recordA, timeoutSeconds: 5.0)
        let controller5 = CompanionSessionController(
            client: client5,
            initialRecord: recordA,
            hasConfirmedConsent: true,
            initialPreference: .auto,
            saveRecord: { _ in },
            deleteRecord: {},
            pairAction: { _, _ in
                started5.continuation.yield()
                for await _ in gate5.stream { break }
                throw TestError.keychainFailed
            }
        )
        let pairTask5 = Task {
            await controller5.pair(payload: payload, clientDeviceName: "TestiPhone")
        }
        for await _ in started5.stream { break }
        #expect(!controller5.canRoute())
        #expect(await client5.configuredRecord == nil)
        gate5.continuation.finish()
        let res5 = await pairTask5.value
        guard case .failure = res5 else {
            Issue.record("Expected failure in Case 5")
            return
        }
        #expect(controller5.canRoute())
        #expect(controller5.syncedRecord == recordA)
        #expect(await client5.configuredRecord == recordA)

        // Case 6: Switching to .localOnly immediately disables routing & clears client; switching back restores it.
        controller5.setPreference(.localOnly)
        #expect(!controller5.canRoute())
        await controller5.waitForSync()
        #expect(await client5.configuredRecord == nil)
        controller5.setPreference(.auto)
        await controller5.waitForSync()
        #expect(controller5.canRoute())
        #expect(await client5.configuredRecord == recordA)

        // Case 7: Overlapping pair(B) -> pair(C) where C finishes first leaves C active & routable; stale B exit cannot disturb C.
        let startedB7 = AsyncStream<Void>.makeStream()
        let gateB7 = AsyncStream<Void>.makeStream()
        defer { gateB7.continuation.finish() }
        let attemptedCount = Mutex(0)
        let client7 = CompanionClient(record: recordA, timeoutSeconds: 5.0)
        let controller7 = CompanionSessionController(
            client: client7,
            initialRecord: recordA,
            hasConfirmedConsent: true,
            initialPreference: .auto,
            saveRecord: { _ in },
            deleteRecord: {},
            pairAction: { _, _ in
                let idx = attemptedCount.withLock { count -> Int in
                    count += 1
                    return count
                }
                if idx == 1 {
                    startedB7.continuation.yield()
                    for await _ in gateB7.stream { break }
                    return recordB
                }
                return recordC
            }
        )
        let taskB7 = Task {
            await controller7.pair(payload: payload, clientDeviceName: "TestiPhone")
        }
        for await _ in startedB7.stream { break }
        let resC7 = await controller7.pair(payload: payload, clientDeviceName: "TestiPhone")
        guard case let .success(pairedC7) = resC7 else {
            Issue.record("Expected C to pair cleanly while stale B awaited")
            return
        }
        #expect(pairedC7 == recordC)
        #expect(controller7.pairedRecord == recordC)
        #expect(controller7.syncedRecord == recordC)
        #expect(controller7.canRoute())
        #expect(await client7.configuredRecord == recordC)
        gateB7.continuation.finish()
        let resB7 = await taskB7.value
        #expect(resB7 == nil)
        #expect(controller7.pairedRecord == recordC)
        #expect(controller7.syncedRecord == recordC)
        #expect(controller7.canRoute())
        await controller7.waitForSync()
        #expect(await client7.configuredRecord == recordC)

        // Case 8: Rapid synchronous .localOnly -> .auto -> .localOnly settles with client == nil & routing disabled.
        controller7.setPreference(.localOnly)
        controller7.setPreference(.auto)
        controller7.setPreference(.localOnly)
        #expect(!controller7.canRoute())
        await controller7.waitForSync()
        #expect(controller7.syncedRecord == nil)
        #expect(!controller7.canRoute())
        #expect(await client7.configuredRecord == nil)
    }

    private actor GatedCompanionEngine: TranscriptionEngine {
        var callCount = 0
        private let onStart: @Sendable () -> Void
        private let waitRelease: @Sendable () async -> Void

        init(
            onStart: @escaping @Sendable () -> Void,
            waitRelease: @escaping @Sendable () async -> Void
        ) {
            self.onStart = onStart
            self.waitRelease = waitRelease
        }

        func status() async -> EngineStatus { .ready(quantization: .int4, encoder: .gpu) }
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
            callCount += 1
            onStart()
            await waitRelease()
            return TranscriptionResult(
                text: "Done",
                words: [],
                timing: TimingMetrics(audioSeconds: 0.1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1)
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

    private struct TimedOutError: Error {}

    @discardableResult
    private static func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let settled = Mutex(false)
        let sleepTaskBox = Mutex<Task<Void, Never>?>(nil)
        return try await withCheckedThrowingContinuation { continuation in
            let workTask = Task {
                do {
                    let value = try await operation()
                    if settled.withLock({ guard !$0 else { return false }; $0 = true; return true }) {
                        sleepTaskBox.withLock { $0?.cancel() }
                        continuation.resume(returning: value)
                    }
                } catch {
                    if settled.withLock({ guard !$0 else { return false }; $0 = true; return true }) {
                        sleepTaskBox.withLock { $0?.cancel() }
                        continuation.resume(throwing: error)
                    }
                }
            }
            let sleepTask = Task {
                try? await Task.sleep(for: .seconds(seconds))
                if settled.withLock({ guard !$0 else { return false }; $0 = true; return true }) {
                    workTask.cancel()
                    continuation.resume(throwing: TimedOutError())
                }
            }
            sleepTaskBox.withLock { $0 = sleepTask }
        }
    }

    /// Accepts connections like a Mac, but never answers.
    private struct SilentMac {
        let code: CompanionPairingPayload
        /// Connections that already sent something: the request, or the start of TLS when this Mac does not complete it.
        let waiting: AsyncStream<NWConnection>
        private let continuation: AsyncStream<NWConnection>.Continuation
        private let listener: NWListener

        init(completesTLS: Bool = true) async throws {
            let tls = try CompanionTLSCredentials()
            let options = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, try tls.makeIdentity())
            let parameters = completesTLS ? NWParameters(tls: options) : .tcp
            parameters.requiredInterfaceType = .loopback
            let listener = try NWListener(using: parameters)
            let queue = DispatchQueue(label: "silent-mac")
            let (waiting, continuation) = AsyncStream<NWConnection>.makeStream()
            listener.newConnectionHandler = { connection in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in
                    continuation.yield(connection)
                }
                connection.start(queue: queue)
            }
            let port = await withCheckedContinuation { ready in
                listener.stateUpdateHandler = { state in
                    if case .ready = state { ready.resume(returning: listener.port?.rawValue ?? 0) }
                }
                listener.start(queue: queue)
            }
            code = CompanionPairingPayload(
                host: "127.0.0.1", port: port, certSHA256: tls.certSHA256, pairingToken: "once", deviceName: "SilentMac"
            )
            self.waiting = waiting
            self.continuation = continuation
            self.listener = listener
        }

        /// Also ends `waiting`, after the connections it already holds.
        func stop() {
            listener.cancel()
            continuation.finish()
        }
    }

    @Test func companionClientAbortsInFlightTranscribeAndSkipsTailscaleFallbackOnReconfigure() async throws {
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        defer { release.continuation.finish() }
        let gatedEngine = GatedCompanionEngine(
            onStart: { started.continuation.yield() },
            waitRelease: {
                for await _ in release.stream { break }
            }
        )
        let server = CompanionServer(engine: gatedEngine, serverName: "SlowMac")
        let port = try await server.start(port: 0, localhostOnly: true, advertiseBonjour: false)
        defer { Task { await server.stop() } }
        #expect(port > 0)

        let payload = try #require(await server.issuePairingPayload(host: "127.0.0.1"))
        let client = CompanionClient(record: nil, timeoutSeconds: 10.0)
        let paired = try await client.pair(payload: payload, clientDeviceName: "TestiPhone")
        // Use distinct host vs tailscaleHost so Tailscale fallback is reachable if not blocked by configEpoch.
        let recordWithFallback = CompanionPairingRecord(
            host: paired.host,
            port: paired.port,
            tailscaleHost: "localhost",
            certSHA256: paired.certSHA256,
            bearerToken: paired.bearerToken,
            serverName: paired.serverName
        )
        await client.configure(with: recordWithFallback)

        let transcribeTask = Task {
            try await client.transcribe(
                samples: [0.1, 0.2],
                language: .en,
                mode: .clean,
                timestamps: false,
                quantization: .int4,
                encoder: .gpu
            )
        }
        let sawStart = try await Self.withTimeout(seconds: 2.0) {
            for await _ in started.stream { return true }
            return false
        }
        #expect(sawStart)
        // A second device can consume a code while the primary request is still inferencing.
        let code = try #require(await server.issuePairingPayload())
        let other = CompanionClient(record: nil, timeoutSeconds: 5)
        _ = try await other.pair(payload: code, clientDeviceName: "Second")
        await #expect(throws: CompanionClientError.unauthorized) {
            _ = try await other.pair(payload: code, clientDeviceName: "Replay")
        }
        await client.configure(with: nil)

        try await Self.withTimeout(seconds: 2.0) {
            await #expect(throws: CompanionClientError.notConfigured) {
                _ = try await transcribeTask.value
            }
        }
        release.continuation.finish()
        #expect(await gatedEngine.callCount == 1)
    }

    enum UnansweredRequest: CaseIterable {
        case transcribe, pair, pairDuringTLSHandshake
    }

    /// Unpairing must stop every request in flight, including a pairing that has not finished connecting.
    @Test(arguments: UnansweredRequest.allCases)
    func companionClientForceCancelsSilentSocketBeforeResponseAndSkipsTailscaleFallback(
        _ request: UnansweredRequest
    ) async throws {
        let mac = try await SilentMac(completesTLS: request != .pairDuringTLSHandshake)
        defer { mac.stop() }
        let client = CompanionClient(record: Self.record(for: mac), timeoutSeconds: 15.0)
        let requestTask = Task { try await Self.perform(request, on: mac, from: client) }

        let connection = try await Self.withTimeout(seconds: 2.0) {
            for await connection in mac.waiting { return connection }
            throw CompanionClientError.timeout
        }
        defer { connection.cancel() }

        // forceCancel() must abort within well under the 15s timeout without falling back to tailscaleHost.
        await client.configure(with: nil)
        try await Self.withTimeout(seconds: 2.0) {
            await #expect(throws: CompanionClientError.notConfigured) {
                _ = try await requestTask.value
            }
        }
    }

    @MainActor @Test func choosingLocalOnlyCancelsPendingPairing() async throws {
        let mac = try await SilentMac()
        defer { mac.stop() }
        let client = CompanionClient(record: nil, timeoutSeconds: 5)
        let controller = CompanionSessionController(
            client: client, initialRecord: nil, hasConfirmedConsent: false,
            saveRecord: { _ in Issue.record("Cancelled pairing was persisted") }, deleteRecord: {}
        )
        let pending = Task { await controller.pair(payload: mac.code, clientDeviceName: "TestiPhone") }
        let connection = try await Self.withTimeout(seconds: 3) {
            for await connection in mac.waiting { return connection }
            throw CompanionClientError.timeout
        }
        defer { connection.cancel() }
        controller.setPreference(.localOnly)
        let cancelled = try await Self.withTimeout(seconds: 2) { await pending.value == nil }
        #expect(cancelled)
    }

    @Test(arguments: [UnansweredRequest.transcribe, .pairDuringTLSHandshake])
    func cancellingPreviewOrHandshakeStopsTheRequest(_ request: UnansweredRequest) async throws {
        let mac = try await SilentMac(completesTLS: request != .pairDuringTLSHandshake)
        defer { mac.stop() }
        let client = CompanionClient(record: Self.record(for: mac), timeoutSeconds: 5)
        let pending = Task { try await Self.perform(request, on: mac, from: client) }
        let connection = try await Self.withTimeout(seconds: 3) {
            for await connection in mac.waiting { return connection }
            throw CompanionClientError.timeout
        }
        defer { connection.cancel() }
        pending.cancel()
        try await Self.withTimeout(seconds: 2) {
            await #expect(throws: CancellationError.self) { try await pending.value }
        }
    }

    /// A Mac that takes the request and goes silent must not hold a dictation, nor get the audio again over Tailscale.
    @Test(arguments: [UnansweredRequest.transcribe, .pair])
    func companionClientGivesUpOnASilentMac(_ request: UnansweredRequest) async throws {
        let mac = try await SilentMac()
        let client = CompanionClient(record: Self.record(for: mac), timeoutSeconds: 0.5, transcriptionTimeoutSeconds: 0.5)
        try await Self.withTimeout(seconds: 3.0) {
            await #expect(throws: CompanionClientError.replyTimeout) {
                try await Self.perform(request, on: mac, from: client)
            }
        }
        mac.stop()
        var attempts = 0
        for await connection in mac.waiting {
            attempts += 1
            connection.cancel()
        }
        #expect(attempts == 1)
    }

    /// The Tailscale name reaches the same port, so a second attempt would show up in `SilentMac.waiting`.
    private static func record(for mac: SilentMac) -> CompanionPairingRecord {
        CompanionPairingRecord(
            host: mac.code.host,
            port: mac.code.port,
            tailscaleHost: "localhost",
            certSHA256: mac.code.certSHA256,
            bearerToken: "tok",
            serverName: "SilentMac"
        )
    }

    private static func perform(_ request: UnansweredRequest, on mac: SilentMac, from client: CompanionClient) async throws {
        switch request {
        case .transcribe:
            _ = try await client.transcribe(
                samples: [0.1, 0.2],
                language: .en,
                mode: .clean,
                timestamps: false,
                quantization: .int4,
                encoder: .gpu
            )
        case .pair, .pairDuringTLSHandshake:
            _ = try await client.pair(payload: mac.code, clientDeviceName: "TestiPhone", configureOnSuccess: false)
        }
    }

    /// The refusal must come at once and say why, before the one-time secret is sent.
    @Test func companionClientRefusesAnotherCertificate() async throws {
        let server = CompanionServer(engine: StubCompanionEngine(), serverName: "TestMac")
        _ = try await server.start(port: 0, localhostOnly: true)
        defer { Task { await server.stop() } }
        let code = try #require(await server.issuePairingPayload())
        let client = CompanionClient(record: nil, timeoutSeconds: 5.0)
        await #expect(throws: CompanionClientError.certificatePinMismatch) {
            _ = try await client.pair(
                payload: CompanionPairingPayload(
                    host: code.host, port: code.port, certSHA256: String(repeating: "0", count: 64),
                    pairingToken: code.pairingToken, deviceName: code.deviceName
                ),
                clientDeviceName: "TestiPhone"
            )
        }
        _ = try await client.pair(payload: code, clientDeviceName: "TestiPhone")
    }

    /// The consent alert promises that only this Mac's certificate is accepted, so a code without one must not reach it.
    @Test func pairingCodeNeedsACompleteFingerprint() throws {
        func code(_ fingerprint: String?) -> String {
            let field = fingerprint.map { #""certSHA256":"\#($0)","# } ?? ""
            return #"{\#(field)"deviceName":"Mac","host":"mac.local","pairingToken":"once","port":8420}"#
        }
        let valid = String(repeating: "0aF9", count: 16)
        func stored(_ fingerprint: String) throws -> CompanionPairingRecord? {
            let record = CompanionPairingRecord(host: "mac.local", port: 8420, certSHA256: fingerprint,
                                                bearerToken: "example", serverName: "Mac")
            return CompanionKeychainStore.validRecord(in: try JSONEncoder().encode(record))
        }
        #expect(try stored(valid)?.certSHA256 == valid)
        #expect(CompanionPairingPayload.decode(from: code(valid))?.certSHA256 == valid)
        for fingerprint in [nil, "", String(valid.dropLast()), valid + "0", "g" + valid.dropFirst()] {
            #expect(CompanionPairingPayload.decode(from: code(fingerprint)) == nil)
            if let fingerprint { #expect(try stored(fingerprint) == nil) }
        }
    }
}

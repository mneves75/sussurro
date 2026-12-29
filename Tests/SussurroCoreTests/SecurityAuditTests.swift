import Foundation
@testable import SussurroCore
import Testing

struct SecurityAuditTests {
    private actor AuditStubEngine: TranscriptionEngine {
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
            TranscriptionResult(
                text: "ok",
                words: [TimedWord(text: "ok", start: 0, end: 0.5)],
                timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1)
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

    @Test func auditRecordsHaveClosedLabelsAndBoundedRetention() {
        let log = SecurityAuditLog(capacity: 16)
        for i in 0..<20 {
            log.record(.transcriptExport, outcome: .success, actor: .localUser, origin: .macExport,
                       at: Date(timeIntervalSince1970: 1_700_000_000 + Double(i)))
        }
        #expect(log.snapshot().count == 16)
        #expect(log.snapshot().first?.timestamp == Date(timeIntervalSince1970: 1_700_000_004))
        #expect(log.renderedLines().allSatisfy {
            $0.hasSuffix(" action=transcriptExport outcome=success actor=local-user origin=mac-export")
        })
    }

    @MainActor @Test func syntheticPairingRemovalAndExportTrailIsAttributableAndRedacted() async throws {
        let server = CompanionServer(engine: AuditStubEngine(), serverName: "AuditMac")
        let port = try await server.start(port: 0, localhostOnly: true, advertiseBonjour: false)
        #expect(port > 0)
        defer { Task { await server.stop() } }

        let t0 = Date()
        let tag = "T" + String(UUID().uuidString.prefix(8))
        let payload = try #require(await server.issuePairingPayload(host: "127.0.0.1"))
        let wrongPayload = CompanionPairingPayload(
            host: payload.host, port: payload.port, certSHA256: payload.certSHA256,
            pairingToken: "SYNTHWRONGTOKEN1234567890", deviceName: payload.deviceName
        )

        // 1) Denied pairing attempt (bad one-time token).
        let badClient = CompanionClient(record: nil, timeoutSeconds: 5.0)
        await #expect(throws: CompanionClientError.unauthorized) {
            _ = try await badClient.pair(payload: wrongPayload, clientDeviceName: "\(tag)-bad")
        }

        // 2) Approved pairing (real loopback TLS `/pair` exchange).
        let client = CompanionClient(record: nil, timeoutSeconds: 5.0)
        let paired = try await client.pair(payload: payload, clientDeviceName: "\(tag)-phone")
        #expect(!paired.bearerToken.isEmpty)

        // 3) Replay of consumed one-time token -> denied on both server and client.
        let replayClient = CompanionClient(record: nil, timeoutSeconds: 5.0)
        await #expect(throws: CompanionClientError.unauthorized) {
            _ = try await replayClient.pair(payload: payload, clientDeviceName: "\(tag)-replay")
        }

        // 4) Removal/revocation: server revokes tokens, controller records Local Only consent and Unpair.
        await server.revokeAllTokens()
        let controller = CompanionSessionController(
            client: CompanionClient(record: paired, timeoutSeconds: 5.0),
            initialRecord: paired, hasConfirmedConsent: true, initialPreference: .auto,
            saveRecord: { _ in }, deleteRecord: {}
        )
        controller.setPreference(.localOnly)
        #expect(controller.unpair())

        // 5) Relevant export event: only the role and surface are logged.
        let marker = "SYNTHETIC-PRIVATE-TRANSCRIPT-MARKER-\(UUID().uuidString)"
        let entry = HistoryEntry(
            rawText: marker, finalText: marker, language: .pt, mode: .clean, polishMode: .off,
            quantization: .int4, sourceName: "audit-test", words: [],
            timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1)
        )
        let exported = SubtitleFormatter.exportString(entry: entry, format: .txt)
        #expect(exported.contains(marker), "Control: export formatter itself produced the transcript")
        SecurityAuditLog.shared.record(.transcriptExport, outcome: .success, actor: .localUser, origin: .macExport)
        SecurityAuditLog.shared.record(.transcriptExport, outcome: .failure, actor: .localUser, origin: .macExport)

        let events = SecurityAuditLog.shared.snapshot().filter { $0.timestamp >= t0.addingTimeInterval(-2) }
        #expect(!events.isEmpty)
        for pair in zip(events, events.dropFirst()) {
            #expect(pair.0.timestamp <= pair.1.timestamp, "Timestamps must be non-decreasing in insertion order")
        }

        let lines = events.map(\.formattedLine)
        let joined = lines.joined(separator: "\n")
        for required in [
            "action=companionServerPair", "action=companionClientPair", "action=companionServerTokensRevoked",
            "action=companionClientUnpair", "action=companionConsentChanged", "action=transcriptExport",
            "outcome=success", "outcome=denied", "outcome=revoked", "outcome=failure",
            "actor=pairing-client origin=loopback", "actor=local-user origin=companion-settings",
            "origin=companion-server", "origin=mac-export",
        ] {
            #expect(joined.contains(required), "Audit trail missing expected attribution/event element: \(required)")
        }
        for line in lines {
            #expect(line.split(separator: " ").count == 5, "Every event record must carry timestamp, action, outcome, actor, origin")
        }

        let allRendered = SecurityAuditLog.shared.renderedLines().joined(separator: "\n")
        for secret in [payload.pairingToken, paired.bearerToken, "SYNTHWRONGTOKEN1234567890", marker, tag, "AuditMac", "127.0.0.1"] {
            #expect(!allRendered.contains(secret), "Secret/transcript value must never appear in audit records")
        }
    }
}

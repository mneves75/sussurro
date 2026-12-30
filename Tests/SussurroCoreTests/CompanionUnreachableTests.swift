import Darwin
import Foundation
import Network
@testable import SussurroCore
import Testing

/// A Mac that is quit, asleep or away must not hold each dictation for the whole connection limit. Every client here
/// has a 60 second limit and every request must end within 20, so passing does not depend on how fast the machine is.
struct CompanionUnreachableTests {
    private static let limit: TimeInterval = 60
    private static let pin = String(repeating: "a", count: 64)

    @Test(arguments: [nil, "localhost"])
    func aRefusedConnectionEndsTheRequestAtOnce(tailscaleHost: String?) async throws {
        let client = CompanionClient(record: record(port: try closedPort(), tailscaleHost: tailscaleHost), timeoutSeconds: Self.limit)
        let start = ContinuousClock.now
        await #expect(throws: CompanionClientError.unreachable) { _ = try await client.healthCheck() }
        await #expect(throws: CompanionClientError.unreachable) {
            _ = try await client.transcribe(
                samples: [0.1, 0.2], language: .pt, mode: .clean, timestamps: false, quantization: .int4, encoder: .gpu
            )
        }
        #expect(ContinuousClock.now - start < .seconds(20))
    }

    /// Pairing is often the first local network access and the user is watching, so it waits as before.
    @Test func pairingStillWaitsForARefusedMac() async throws {
        let code = CompanionPairingPayload(
            host: "127.0.0.1", port: try closedPort(), certSHA256: Self.pin, pairingToken: "once", deviceName: "Mac"
        )
        let client = CompanionClient(record: nil, timeoutSeconds: 1)
        await #expect(throws: CompanionClientError.timeout) {
            _ = try await client.pair(payload: code, clientDeviceName: "TestiPhone")
        }
    }

    @Test func anotherCertificateIsStillReportedAsSuch() async throws {
        let server = CompanionServer(engine: UnusedEngine(), serverName: "TestMac")
        let port = try await server.start(port: 0, localhostOnly: true, advertiseBonjour: false)
        defer { Task { await server.stop() } }
        let client = CompanionClient(record: record(port: port), timeoutSeconds: Self.limit)
        await #expect(throws: CompanionClientError.certificatePinMismatch) { _ = try await client.healthCheck() }
    }

    @Test func onlyAnAbandonedAttemptEndsEarly() {
        func failure(_ code: POSIXErrorCode, _ reason: NWPath.UnsatisfiedReason? = .notAvailable) -> CompanionClientError? {
            CompanionClient.connectFailure(.posix(code), reason: reason)
        }
        for code: POSIXErrorCode in [.ECONNREFUSED, .EHOSTUNREACH, .ENETUNREACH, .EHOSTDOWN] {
            #expect(failure(code) == .unreachable)
            #expect(failure(code, nil) == .unreachable)
        }
        #expect(failure(.ETIMEDOUT) == .timeout)
        // No network yet, a connection reset and a name not resolved yet can all recover within the limit.
        for code: POSIXErrorCode in [.ENETDOWN, .ECONNRESET, .ECONNABORTED, .EADDRNOTAVAIL, .EPERM] {
            #expect(failure(code) == nil)
        }
        #expect(CompanionClient.connectFailure(.dns(-65_554), reason: .notAvailable) == nil)
        // While iOS asks for Local Network access, and after a refusal, the connection waits whatever the error says.
        for code: POSIXErrorCode in [.ECONNREFUSED, .EHOSTUNREACH, .ENETUNREACH, .EHOSTDOWN, .ETIMEDOUT, .ENETDOWN] {
            #expect(failure(code, .localNetworkDenied) == nil)
        }
    }

    @Test(arguments: [false, true])
    func theUnreachableMessageIsTranslated(portuguese: Bool) {
        let message = CompanionClientError.unreachable.localizedDescription(portuguese: portuguese)
        #expect(message.contains("Sussurro"))
        #expect(message.hasPrefix(portuguese ? "Não foi possível" : "Couldn't"))
    }

    private func record(port: UInt16, tailscaleHost: String? = nil) -> CompanionPairingRecord {
        CompanionPairingRecord(
            host: "127.0.0.1", port: port, tailscaleHost: tailscaleHost, certSHA256: Self.pin,
            bearerToken: "synthetic", serverName: "TestMac"
        )
    }

    /// A loopback port nothing listens on: the system hands one out, and it is released unused.
    private func closedPort() throws -> UInt16 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0
            }
        }
        try #require(bound)
        return UInt16(bigEndian: address.sin_port)
    }

    private struct UnusedEngine: TranscriptionEngine {
        func status() async -> EngineStatus { .ready(quantization: .int4, encoder: .gpu) }
        func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {}
        func keepWarm() async {}
        func unload() async {}
        func transcribe(
            samples: [Float], language: SupportedLanguage, mode: TranscriptMode, timestamps: Bool,
            quantization: QuantizationMode, encoder: EncoderPreference
        ) async throws -> TranscriptionResult {
            throw CancellationError()
        }
        func transcribeFile(
            url: URL, language: SupportedLanguage, mode: TranscriptMode, timestamps: Bool,
            quantization: QuantizationMode, encoder: EncoderPreference
        ) async throws -> TranscriptionResult {
            throw CancellationError()
        }
    }
}

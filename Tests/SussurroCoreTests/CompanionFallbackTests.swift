import Foundation
import Network
@testable import SussurroCore
import Synchronization
import Testing

/// The paired address and the Tailscale address of one Mac, as two loopback listeners on one port. Every client here has
/// a 60 second limit and must finish within 20, so passing does not depend on how fast the machine is.
@Suite(.timeLimit(.minutes(1)))
struct CompanionFallbackTests {
    private static let limit: TimeInterval = 60

    enum Behaviour: Sendable {
        case answers, answersWithAnotherCertificate, dropsTheRequest
        /// Accepts TCP and never speaks: an address that does not get as far as TLS.
        case mute
        /// Nothing listens, so the connection is refused.
        case absent
    }

    /// Away from home the paired address is dead. It must not hold a request that Tailscale can carry.
    @Test(arguments: [Behaviour.mute, .absent])
    func aDeadPairedAddressDoesNotDelayTailscale(_ paired: Behaviour) async throws {
        let mac = try await Mac(paired: paired, tailscale: .answers)
        defer { mac.stop() }
        let client = CompanionClient(record: mac.record, timeoutSeconds: Self.limit)
        let start = ContinuousClock.now
        _ = try await client.healthCheck()
        #expect(try await Self.transcribe(client) == "from the Mac")
        #expect(mac.tailscale?.requests == 2)
        if paired == .mute {
            // The attempt that lost is closed, not left open until the limit.
            var ended = try #require(mac.paired).ended.makeAsyncIterator()
            _ = await ended.next()
            _ = await ended.next()
        }
        #expect(ContinuousClock.now - start < .seconds(20))
    }

    /// With no head start both connections finish at about the same moment, and only one may carry the audio.
    @Test func theRequestIsSentOnOnlyOneOfTwoConnections() async throws {
        let mac = try await Mac(paired: .answers, tailscale: .answers)
        defer { mac.stop() }
        let client = CompanionClient(record: mac.record, timeoutSeconds: Self.limit, tailscaleHeadStart: .zero)
        for _ in 0..<20 {
            #expect(try await Self.transcribe(client) == "from the Mac")
        }
        #expect((mac.paired?.requests ?? 0) + (mac.tailscale?.requests ?? 0) == 20)
        #expect((mac.paired?.connections ?? 0) + (mac.tailscale?.connections ?? 0) > 20, "some rounds must open both")
    }

    @Test func anUploadThatDropsIsSentAgainOverTailscale() async throws {
        let mac = try await Mac(paired: .dropsTheRequest, tailscale: .answers)
        defer { mac.stop() }
        let client = CompanionClient(record: mac.record, timeoutSeconds: Self.limit, tailscaleHeadStart: .seconds(60))
        #expect(try await Self.transcribe(client) == "from the Mac")
        #expect(mac.paired?.requests == 1)
        #expect(mac.tailscale?.requests == 1)
    }

    @Test func anotherCertificateOnThePairedAddressLeavesTailscaleUsable() async throws {
        let mac = try await Mac(paired: .answersWithAnotherCertificate, tailscale: .answers)
        defer { mac.stop() }
        let client = CompanionClient(record: mac.record, timeoutSeconds: Self.limit, tailscaleHeadStart: .seconds(60))
        #expect(try await Self.transcribe(client) == "from the Mac")
        #expect(mac.paired?.requests == 0)
    }

    @Test(arguments: [
        (Behaviour.absent, Behaviour.answersWithAnotherCertificate, CompanionClientError.certificatePinMismatch),
        (.answersWithAnotherCertificate, .absent, .unreachable),
        (.answersWithAnotherCertificate, .answersWithAnotherCertificate, .certificatePinMismatch),
    ])
    func whenBothAddressesFailTheTailscaleErrorIsReported(
        paired: Behaviour, tailscale: Behaviour, expected: CompanionClientError
    ) async throws {
        let mac = try await Mac(paired: paired, tailscale: tailscale)
        defer { mac.stop() }
        let client = CompanionClient(record: mac.record, timeoutSeconds: Self.limit)
        await #expect(throws: expected) { _ = try await Self.transcribe(client) }
        #expect(mac.paired?.requests ?? 0 == 0)
        #expect(mac.tailscale?.requests ?? 0 == 0)
    }

    @Test(arguments: [false, true])
    func bothAttemptsStopWhenTheRequestIsNoLongerWanted(reconfigured: Bool) async throws {
        let mac = try await Mac(paired: .mute, tailscale: .mute)
        defer { mac.stop() }
        let client = CompanionClient(record: mac.record, timeoutSeconds: Self.limit, tailscaleHeadStart: .zero)
        let request = Task { try await Self.transcribe(client) }
        var paired = try #require(mac.paired).started.makeAsyncIterator()
        var tailscale = try #require(mac.tailscale).started.makeAsyncIterator()
        _ = await paired.next()
        _ = await tailscale.next()
        let start = ContinuousClock.now
        if reconfigured {
            await client.configure(with: nil)
            await #expect(throws: CompanionClientError.notConfigured) { _ = try await request.value }
        } else {
            request.cancel()
            await #expect(throws: CancellationError.self) { _ = try await request.value }
        }
        var pairedEnded = try #require(mac.paired).ended.makeAsyncIterator()
        var tailscaleEnded = try #require(mac.tailscale).ended.makeAsyncIterator()
        _ = await pairedEnded.next()
        _ = await tailscaleEnded.next()
        #expect(ContinuousClock.now - start < .seconds(20))
    }

    private static func transcribe(_ client: CompanionClient) async throws -> String {
        try await client.transcribe(
            samples: [0.1, 0.2], language: .en, mode: .clean, timestamps: false, quantization: .int4, encoder: .gpu
        ).text
    }

    private struct Mac {
        let paired: Address?
        let tailscale: Address?
        let record: CompanionPairingRecord

        init(paired: Behaviour, tailscale: Behaviour) async throws {
            let own = try CompanionTLSCredentials()
            let other = try CompanionTLSCredentials()
            func listen(_ host: String, _ port: UInt16, _ behaviour: Behaviour) async throws -> Address? {
                guard behaviour != .absent else { return nil }
                let tls = behaviour == .answersWithAnotherCertificate ? other : own
                return try await Address(host: host, port: port, tls: behaviour == .mute ? nil : tls, behaviour: behaviour)
            }
            let first = try await listen("127.0.0.1", 0, paired)
            let second = try await listen("::1", first?.port ?? 0, tailscale)
            self.paired = first
            self.tailscale = second
            record = CompanionPairingRecord(
                host: "127.0.0.1", port: try #require(first?.port ?? second?.port), tailscaleHost: "::1",
                certSHA256: own.certSHA256, bearerToken: "synthetic", serverName: "TestMac"
            )
        }

        func stop() {
            paired?.stop()
            tailscale?.stop()
        }
    }

    /// One loopback address of the Mac.
    private final class Address: Sendable {
        let port: UInt16
        /// Yields when a connection first sends something: the request, or the start of TLS on a mute address.
        let started: AsyncStream<Void>
        /// Yields when the client has closed a mute connection.
        let ended: AsyncStream<Void>
        private let listener: NWListener
        private let count: Counter
        private let accepted: Counter
        var requests: Int { count.value.withLock { $0 } }
        var connections: Int { accepted.value.withLock { $0 } }

        private final class Counter: Sendable {
            let value = Mutex(0)
        }

        init(host: String, port: UInt16, tls: CompanionTLSCredentials?, behaviour: Behaviour) async throws {
            var parameters = NWParameters.tcp
            if let tls {
                let options = NWProtocolTLS.Options()
                sec_protocol_options_set_local_identity(options.securityProtocolOptions, try tls.makeIdentity())
                parameters = NWParameters(tls: options)
            }
            // The other address of this Mac listens on the same port.
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(
                host: NWEndpoint.Host(host), port: port == 0 ? .any : try #require(NWEndpoint.Port(rawValue: port))
            )
            let listener = try NWListener(using: parameters)
            let queue = DispatchQueue(label: "test-mac-address")
            let (started, startedContinuation) = AsyncStream<Void>.makeStream()
            let (ended, endedContinuation) = AsyncStream<Void>.makeStream()
            let count = Counter()
            let accepted = Counter()
            listener.newConnectionHandler = { connection in
                accepted.value.withLock { $0 += 1 }
                connection.start(queue: queue)
                if behaviour == .mute {
                    Self.drain(connection, started: startedContinuation, ended: endedContinuation, isFirst: true)
                } else {
                    Self.serve(connection, Data(), behaviour: behaviour, count: count)
                }
            }
            self.port = try await withCheckedThrowingContinuation { ready in
                listener.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        listener.stateUpdateHandler = nil
                        ready.resume(returning: listener.port?.rawValue ?? 0)
                    case let .failed(error):
                        listener.stateUpdateHandler = nil
                        ready.resume(throwing: error)
                    default:
                        break
                    }
                }
                listener.start(queue: queue)
            }
            self.started = started
            self.ended = ended
            self.listener = listener
            self.count = count
            self.accepted = accepted
        }

        func stop() { listener.cancel() }

        private static func drain(
            _ connection: NWConnection, started: AsyncStream<Void>.Continuation,
            ended: AsyncStream<Void>.Continuation, isFirst: Bool
        ) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                let sent = data?.isEmpty == false
                if isFirst, sent { started.yield() }
                if isComplete || error != nil {
                    ended.yield()
                    connection.cancel()
                } else {
                    drain(connection, started: started, ended: ended, isFirst: isFirst && !sent)
                }
            }
        }

        private static func serve(_ connection: NWConnection, _ soFar: Data, behaviour: Behaviour, count: Counter) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                var request = soFar
                if let data, !data.isEmpty {
                    if request.isEmpty { count.value.withLock { $0 += 1 } }
                    request.append(data)
                    if behaviour == .dropsTheRequest {
                        connection.forceCancel()
                        return
                    }
                }
                if let reply = reply(to: request) {
                    connection.send(content: reply, completion: .contentProcessed { _ in })
                } else if !isComplete, error == nil {
                    serve(connection, request, behaviour: behaviour, count: count)
                }
            }
        }

        /// Nil until the whole request is here.
        private static func reply(to request: Data) -> Data? {
            guard let separator = request.range(of: Data("\r\n\r\n".utf8)) else { return nil }
            let header = String(decoding: request[..<separator.lowerBound], as: UTF8.self)
            let length = header.components(separatedBy: "\r\n")
                .first { $0.hasPrefix("Content-Length: ") }
                .flatMap { Int($0.dropFirst("Content-Length: ".count)) } ?? 0
            guard request.distance(from: separator.upperBound, to: request.endIndex) >= length else { return nil }
            let body: Data?
            if header.hasPrefix("GET /health") {
                body = try? JSONEncoder().encode(
                    CompanionHealthResponse(status: "ok", serverName: "TestMac", engineReady: true)
                )
            } else {
                let timing = TimingMetrics(
                    audioSeconds: 1, melMs: 0, encoderMs: 0, decoderMs: 0, alignMs: 0, totalMs: 1, tokenCount: 1
                )
                body = try? JSONEncoder().encode(CompanionTranscribeResponse(
                    result: TranscriptionResult(text: "from the Mac", words: [], timing: timing), serverName: "TestMac"
                ))
            }
            guard let body else { return nil }
            var reply = Data("HTTP/1.1 200 OK\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
            reply.append(body)
            return reply
        }
    }
}

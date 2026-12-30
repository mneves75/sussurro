import CryptoKit
import Foundation
import Network
import Security
import Synchronization

public enum CompanionClientError: Error, LocalizedError, Equatable, Sendable {
    case notConfigured
    case invalidEndpoint
    case certificatePinMismatch
    case unauthorized
    case httpError(Int, String)
    case emptyAudio
    case timeout
    case replyTimeout
    case unreachable

    public var errorDescription: String? { localizedDescription(portuguese: false) }

    public func localizedDescription(portuguese: Bool) -> String {
        switch self {
        case .notConfigured:
            portuguese ? "Nenhum Mac pareado." : "Mac Companion is not paired."
        case .invalidEndpoint:
            portuguese ? "Endereço ou porta do Mac inválidos." : "Invalid Mac Companion host or port."
        case .certificatePinMismatch:
            portuguese
                ? "O certificado do Mac não é o deste pareamento. Se você reabriu o Sussurro no Mac, pareie de novo."
                : "The Mac's certificate is not the one in this pairing. If you reopened Sussurro on the Mac, pair again."
        case .unauthorized:
            portuguese ? "O Mac recusou este pareamento. Pareie de novo." : "The Mac refused this pairing. Pair again."
        case let .httpError(code, body):
            portuguese ? "Erro HTTP \(code) do Mac: \(body)" : "Mac Companion error HTTP \(code): \(body)"
        case .emptyAudio:
            portuguese ? "Não há áudio para enviar ao Mac." : "No audio samples to send to Mac Companion."
        case .timeout:
            portuguese ? "O Mac não respondeu a tempo." : "Mac Companion did not respond in time."
        case .replyTimeout:
            portuguese ? "O Mac se conectou, mas não respondeu a tempo." : "Mac Companion connected but did not reply in time."
        case .unreachable:
            portuguese
                ? "Não foi possível conectar ao Mac. Confira a rede e se o Sussurro está aberto no Mac."
                : "Couldn't connect to the Mac. Check the network and that Sussurro is open on the Mac."
        }
    }
}

/// Cross-platform Zero-Trust Mac Companion client conforming to `TranscriptionEngine`.
/// Supports Bonjour `_sussurro._tcp` discovery, TLS that accepts only the certificate in the pairing code,
/// and direct Tailscale/LAN host fallback using strict actor isolation.
public actor CompanionClient: TranscriptionEngine {
    private static let maxHTTPResponseBytes = CompanionBinaryCodec.maxHTTPCompressedPayloadBytes + 64 * 1024

    private var record: CompanionPairingRecord?
    private var configEpoch: UInt64 = 0
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private let queue = DispatchQueue(label: "dev.mneves.Sussurro.companionClient")
    private let timeoutSeconds: TimeInterval
    private let transcriptionTimeoutSeconds: TimeInterval
    private let tailscaleHeadStart: Duration

    /// `timeoutSeconds` limits the connection and each short reply. A transcription reply gets
    /// `transcriptionTimeoutSeconds`, enough for the Mac to load its model, plus the duration of the audio.
    /// `tailscaleHeadStart` is how long the paired address connects alone before the Tailscale address joins it.
    public init(
        record: CompanionPairingRecord? = CompanionKeychainStore().load(),
        timeoutSeconds: TimeInterval = 12.0,
        transcriptionTimeoutSeconds: TimeInterval = 30.0,
        tailscaleHeadStart: Duration = .milliseconds(500)
    ) {
        self.record = record
        self.timeoutSeconds = timeoutSeconds
        self.transcriptionTimeoutSeconds = transcriptionTimeoutSeconds
        self.tailscaleHeadStart = tailscaleHeadStart
    }

    public var configuredRecord: CompanionPairingRecord? {
        record
    }

    public func configure(with record: CompanionPairingRecord?) {
        configEpoch &+= 1
        self.record = record
        let toCancel = Array(activeConnections.values)
        activeConnections.removeAll()
        for connection in toCancel {
            connection.forceCancel()
        }
    }

    private func ensureEpoch(_ expectedEpoch: UInt64, matches expectedRecord: CompanionPairingRecord) throws {
        guard configEpoch == expectedEpoch, record == expectedRecord else {
            throw CompanionClientError.notConfigured
        }
    }

    public func status() async -> EngineStatus {
        guard record != nil else {
            return .failed("Companion not paired")
        }
        do {
            let health = try await healthCheck()
            return health.engineReady
                ? .ready(quantization: .int4, encoder: .gpu)
                : .loading
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    public func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {
        _ = try await healthCheck()
    }

    public func keepWarm() async {}
    public func unload() async {}

    public func pair(
        payload: CompanionPairingPayload,
        clientDeviceName: String,
        configureOnSuccess: Bool = true
    ) async throws -> CompanionPairingRecord {
        // Unpairing or starting another pairing calls `configure(with:)`, which must also stop this request.
        let expectedEpoch = configEpoch
        do {
            let pairReq = CompanionPairRequest(
                pairingToken: payload.pairingToken,
                clientDeviceName: clientDeviceName
            )
            let body = try JSONEncoder().encode(pairReq)
            let connection = try await connect(
                host: payload.host,
                port: payload.port,
                pinnedCertSHA256: payload.certSHA256,
                expectedEpoch: expectedEpoch,
                failsWhenUnreachable: false
            )
            let (code, data) = try await sendHTTP(
                on: connection,
                host: payload.host,
                port: payload.port,
                method: "POST",
                path: "/pair",
                bearerToken: nil,
                body: body,
                expectedEpoch: expectedEpoch,
                replyTimeoutSeconds: timeoutSeconds
            )
            if code == 401 { throw CompanionClientError.unauthorized }
            guard code == 200 else {
                throw CompanionClientError.httpError(code, String(decoding: data, as: UTF8.self))
            }
            let resp = try JSONDecoder().decode(CompanionPairResponse.self, from: data)
            let paired = CompanionPairingRecord(
                host: payload.host,
                port: payload.port,
                tailscaleHost: payload.tailscaleHost,
                certSHA256: payload.certSHA256,
                bearerToken: resp.bearerToken,
                serverName: resp.serverName
            )
            if configureOnSuccess {
                configure(with: paired)
            }
            SecurityAuditLog.shared.record(.companionClientPair, outcome: .success, actor: .localUser, origin: .companionSettings)
            return paired
        } catch {
            let outcome: SecurityAuditOutcome
            if case CompanionClientError.unauthorized = error { outcome = .denied } else { outcome = .failure }
            SecurityAuditLog.shared.record(.companionClientPair, outcome: outcome, actor: .localUser, origin: .companionSettings)
            throw error
        }
    }

    public func healthCheck() async throws -> CompanionHealthResponse {
        guard let record else { throw CompanionClientError.notConfigured }
        let expectedEpoch = configEpoch
        let (code, data) = try await sendWithTailscaleFallback(
            record: record,
            expectedEpoch: expectedEpoch,
            method: "GET",
            path: "/health",
            bearerToken: nil,
            body: Data(),
            replyTimeoutSeconds: timeoutSeconds
        )
        try ensureEpoch(expectedEpoch, matches: record)
        guard code == 200 else {
            throw CompanionClientError.httpError(code, String(decoding: data, as: UTF8.self))
        }
        return try JSONDecoder().decode(CompanionHealthResponse.self, from: data)
    }

    public func transcribe(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        guard !samples.isEmpty else { throw CompanionClientError.emptyAudio }
        guard let record else { throw CompanionClientError.notConfigured }
        let expectedEpoch = configEpoch
        let replyTimeoutSeconds = transcriptionTimeoutSeconds + Double(samples.count) / 16_000

        var code = 404
        var data = Data()
        if samples.count <= CompanionBinaryCodec.maxSampleCount {
            let binBody = try CompanionBinaryCodec.encode(
                samples: samples,
                language: language,
                mode: mode,
                timestamps: timestamps,
                quantization: quantization,
                encoder: encoder
            )
            (code, data) = try await sendWithTailscaleFallback(
                record: record,
                expectedEpoch: expectedEpoch,
                method: "POST",
                path: "/transcribe-bin",
                bearerToken: record.bearerToken,
                contentType: "application/octet-stream",
                body: binBody,
                replyTimeoutSeconds: replyTimeoutSeconds
            )
            try ensureEpoch(expectedEpoch, matches: record)
            if code == 400 || code == 415 {
                let v1Body = try CompanionBinaryCodec.encodeLegacyV1(
                    samples: samples,
                    language: language,
                    mode: mode,
                    timestamps: timestamps,
                    quantization: quantization,
                    encoder: encoder
                )
                (code, data) = try await sendWithTailscaleFallback(
                    record: record,
                    expectedEpoch: expectedEpoch,
                    method: "POST",
                    path: "/transcribe-bin",
                    bearerToken: record.bearerToken,
                    contentType: "application/octet-stream",
                    body: v1Body,
                    replyTimeoutSeconds: replyTimeoutSeconds
                )
                try ensureEpoch(expectedEpoch, matches: record)
            }
        }
        if code == 404 {
            try ensureEpoch(expectedEpoch, matches: record)
            let req = CompanionTranscribeRequest(
                samples: samples,
                language: language,
                mode: mode,
                timestamps: timestamps,
                quantization: quantization,
                encoder: encoder
            )
            let jsonBody = try JSONEncoder().encode(req)
            (code, data) = try await sendWithTailscaleFallback(
                record: record,
                expectedEpoch: expectedEpoch,
                method: "POST",
                path: "/transcribe",
                bearerToken: record.bearerToken,
                contentType: "application/json",
                body: jsonBody,
                replyTimeoutSeconds: replyTimeoutSeconds
            )
            try ensureEpoch(expectedEpoch, matches: record)
        }
        if code == 401 { throw CompanionClientError.unauthorized }
        guard code == 200 else {
            throw CompanionClientError.httpError(code, String(decoding: data, as: UTF8.self))
        }
        if let binResp = CompanionBinaryResponseCodec.decode(data) {
            try ensureEpoch(expectedEpoch, matches: record)
            return binResp.result
        }
        let resp = try JSONDecoder().decode(CompanionTranscribeResponse.self, from: data)
        try ensureEpoch(expectedEpoch, matches: record)
        return resp.result
    }

    public func transcribeFile(
        url: URL,
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url)
        return try await transcribe(
            samples: samples,
            language: language,
            mode: mode,
            timestamps: timestamps,
            quantization: quantization,
            encoder: encoder
        )
    }

    /// Discovers `_sussurro._tcp` Macs advertised on the local network.
    public static func discoverBonjourHosts(timeoutSeconds: TimeInterval = 1.5) async -> [DiscoveredCompanionHost] {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: CompanionAuth.bonjourServiceType, domain: nil), using: params)
        let found = Mutex<[DiscoveredCompanionHost]>([])
        let queue = DispatchQueue(label: "dev.mneves.Sussurro.companionBrowser")

        browser.browseResultsChangedHandler = { results, _ in
            let mapped: [DiscoveredCompanionHost] = results.compactMap { res in
                if case let .service(name, type, domain, _) = res.endpoint {
                    return DiscoveredCompanionHost(name: name, host: "\(name).\(type)\(domain)", port: 0)
                }
                return nil
            }
            found.withLock { $0 = mapped }
        }
        browser.start(queue: queue)
        try? await Task.sleep(for: .milliseconds(Int(timeoutSeconds * 1_000)))
        browser.cancel()
        return found.withLock { $0 }
    }

    private func sendWithTailscaleFallback(
        record: CompanionPairingRecord,
        expectedEpoch: UInt64,
        method: String,
        path: String,
        bearerToken: String?,
        contentType: String = "application/json",
        body: Data,
        replyTimeoutSeconds: TimeInterval
    ) async throws -> (Int, Data) {
        try ensureEpoch(expectedEpoch, matches: record)
        func send(on connection: NWConnection, to host: String) async throws -> (Int, Data) {
            try await sendHTTP(
                on: connection, host: host, port: record.port, method: method, path: path, bearerToken: bearerToken,
                contentType: contentType, body: body, expectedEpoch: expectedEpoch, replyTimeoutSeconds: replyTimeoutSeconds
            )
        }
        func open(_ host: String) async throws -> NWConnection {
            try await connect(
                host: host, port: record.port, pinnedCertSHA256: record.certSHA256, expectedEpoch: expectedEpoch
            )
        }
        guard let tsHost = record.tailscaleHost, !tsHost.isEmpty, tsHost != record.host else {
            return try await send(on: try await open(record.host), to: record.host)
        }
        let first = try await connectEither(
            record.host, or: tsHost, port: record.port, pinnedCertSHA256: record.certSHA256, expectedEpoch: expectedEpoch
        )
        do {
            return try await send(on: first.connection, to: first.isTailscale ? tsHost : record.host)
        } catch let firstError {
            try Task.checkCancellation()
            try ensureEpoch(expectedEpoch, matches: record)
            // `replyTimeout` means the Mac connected and went silent, so another route would only repeat the wait.
            if !first.isTailscale, firstError as? CompanionClientError != .replyTimeout {
                return try await send(on: try await open(tsHost), to: tsHost)
            }
            throw firstError
        }
    }

    /// Connects to `host`, and also to `tailscaleHost` once `host` has failed or has had its head start, so an
    /// address that does not answer no longer delays the other. Only the first connection to finish its handshake is
    /// kept, and nothing is sent before that, so the request still goes out once. When both fail, the Tailscale error
    /// is reported.
    private func connectEither(
        _ host: String, or tailscaleHost: String, port: UInt16, pinnedCertSHA256: String, expectedEpoch: UInt64
    ) async throws -> (connection: NWConnection, isTailscale: Bool) {
        // A nil outcome means the head start is over.
        typealias Attempt = (isTailscale: Bool, outcome: Result<NWConnection, any Error>?)
        @Sendable func attempt(_ host: String, isTailscale: Bool) async -> Attempt {
            do {
                let connection = try await connect(
                    host: host, port: port, pinnedCertSHA256: pinnedCertSHA256, expectedEpoch: expectedEpoch
                )
                return (isTailscale, .success(connection))
            } catch {
                return (isTailscale, .failure(error))
            }
        }
        var winner: (connection: NWConnection, isTailscale: Bool)?
        var hostError: (any Error)?
        var tailscaleError: (any Error)?
        let headStart = tailscaleHeadStart
        await withTaskGroup(of: Attempt.self) { group in
            group.addTask { await attempt(host, isTailscale: false) }
            group.addTask {
                try? await Task.sleep(for: headStart)
                return (true, nil)
            }
            var triedTailscale = false
            while let next = await group.next() {
                switch next.outcome {
                case let .success(connection):
                    if winner == nil {
                        winner = (connection, next.isTailscale)
                        group.cancelAll()
                    } else {
                        close(connection, openedIn: expectedEpoch)
                    }
                    continue
                case let .failure(error):
                    if next.isTailscale { tailscaleError = error } else { hostError = error }
                case nil:
                    break
                }
                guard winner == nil else { continue }
                if !triedTailscale {
                    triedTailscale = true
                    group.addTask { await attempt(tailscaleHost, isTailscale: true) }
                } else if hostError != nil, tailscaleError != nil {
                    group.cancelAll() // ends the head start if both failed within it
                }
            }
        }
        if let winner {
            return winner
        }
        try Task.checkCancellation()
        guard expectedEpoch == configEpoch else { throw CompanionClientError.notConfigured }
        throw tailscaleError ?? hostError ?? CompanionClientError.timeout
    }

    /// Opens a connection to the Mac that holds the pinned certificate. Nothing has been sent on it.
    private func connect(
        host: String,
        port: UInt16,
        pinnedCertSHA256: String,
        expectedEpoch: UInt64,
        failsWhenUnreachable: Bool = true
    ) async throws -> NWConnection {
        try Task.checkCancellation()
        guard expectedEpoch == configEpoch else { throw CompanionClientError.notConfigured }
        guard !host.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw CompanionClientError.invalidEndpoint
        }
        // The pin replaces the system's trust check, so even a certificate from a public authority is refused.
        let expectedPin = pinnedCertSHA256.lowercased()
        let pinMismatch = Mutex(false)
        let tlsOpts = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tlsOpts.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_verify_block(tlsOpts.securityProtocolOptions, { _, trust, complete in
            let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate],
                  let leaf = chain.first else {
                pinMismatch.withLock { $0 = true }
                complete(false)
                return
            }
            let der = SecCertificateCopyData(leaf) as Data
            let actual = CompanionAuth.sha256Hex(of: der)
            let ok = CompanionAuth.constantTimeEquals(actual, expectedPin)
            if !ok {
                pinMismatch.withLock { $0 = true }
            }
            complete(ok)
        }, queue)

        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: NWParameters(tls: tlsOpts))
        activeConnections[ObjectIdentifier(connection)] = connection
        let settled = Mutex(false)
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    let settle: @Sendable (Result<Void, Error>) -> Void = { result in
                        let isFirst = settled.withLock { flag -> Bool in
                            defer { flag = true }
                            return !flag
                        }
                        if isFirst { continuation.resume(with: result) }
                    }
                    connection.stateUpdateHandler = { [weak connection] state in
                        switch state {
                        case .ready:
                            settle(.success(()))
                        case .failed, .waiting:
                            // After refusing the certificate, the connection waits for another network instead of failing.
                            if pinMismatch.withLock({ $0 }) {
                                settle(.failure(CompanionClientError.certificatePinMismatch))
                            } else if case let .failed(error) = state {
                                settle(.failure(error))
                            } else if failsWhenUnreachable, case let .waiting(error) = state,
                                      let failure = Self.connectFailure(error, reason: connection?.currentPath?.unsatisfiedReason) {
                                settle(.failure(failure))
                            }
                        case .cancelled:
                            settle(.failure(CompanionClientError.timeout))
                        default:
                            break
                        }
                    }
                    connection.start(queue: queue)
                    // A connection cancelled before `start` reports no state at all.
                    if Task.isCancelled { settle(.failure(CancellationError())) }
                    queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                        settle(.failure(CompanionClientError.timeout))
                    }
                }
            } onCancel: {
                connection.forceCancel()
            }
            try Task.checkCancellation()
            guard expectedEpoch == configEpoch else { throw CompanionClientError.notConfigured }
        } catch {
            close(connection, openedIn: expectedEpoch)
            try Task.checkCancellation()
            guard expectedEpoch == configEpoch else { throw CompanionClientError.notConfigured }
            throw error
        }
        return connection
    }

    private func close(_ connection: NWConnection, openedIn epoch: UInt64) {
        activeConnections.removeValue(forKey: ObjectIdentifier(connection))
        if epoch != configEpoch {
            connection.forceCancel()
        } else {
            connection.cancel()
        }
    }

    /// Sends one request on a connection from `connect` and closes it.
    private func sendHTTP(
        on connection: NWConnection,
        host: String,
        port: UInt16,
        method: String,
        path: String,
        bearerToken: String?,
        contentType: String = "application/json",
        body: Data,
        expectedEpoch: UInt64,
        replyTimeoutSeconds: TimeInterval
    ) async throws -> (Int, Data) {
        defer { close(connection, openedIn: expectedEpoch) }

        var header = "\(method) \(path) HTTP/1.1\r\nHost: \(host):\(port)\r\nAccept: \(CompanionBinaryResponseCodec.contentType), application/json\r\nAccept-Encoding: lzfse\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        if let bearerToken {
            header += "Authorization: Bearer \(bearerToken)\r\n"
        }
        header += "\r\n"
        var packet = Data(header.utf8)
        packet.append(body)

        let responseData = try await withTaskCancellationHandler {
            try await exchange(packet, on: connection, expectedEpoch: expectedEpoch,
                               replyTimeoutSeconds: replyTimeoutSeconds)
        } onCancel: {
            connection.forceCancel()
        }
        return try Self.parseResponse(responseData)
    }

    private func exchange(
        _ packet: Data, on connection: NWConnection, expectedEpoch: UInt64, replyTimeoutSeconds: TimeInterval
    ) async throws -> Data {
        let replyTimedOut = Mutex(false)
        func checkStillWanted() throws {
            try Task.checkCancellation()
            guard expectedEpoch == configEpoch else { throw CompanionClientError.notConfigured }
            guard !replyTimedOut.withLock({ $0 }) else { throw CompanionClientError.replyTimeout }
        }
        try checkStillWanted()

        // A Mac that takes the request and then goes silent must not hold the dictation.
        let watchdog = Task {
            try await Task.sleep(for: .seconds(replyTimeoutSeconds))
            replyTimedOut.withLock { $0 = true }
            connection.forceCancel()
        }
        defer { watchdog.cancel() }

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.send(content: packet, completion: .contentProcessed { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                })
            }
        } catch {
            try checkStillWanted()
            throw error
        }
        try checkStillWanted()

        var responseData = Data()
        while true {
            let chunk: Data
            do {
                chunk = try await withCheckedThrowingContinuation { continuation in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                        if let data, !data.isEmpty {
                            continuation.resume(returning: data)
                        } else if let error {
                            continuation.resume(throwing: error)
                        } else if isComplete {
                            continuation.resume(returning: Data())
                        } else {
                            continuation.resume(returning: Data())
                        }
                    }
                }
            } catch {
                try checkStillWanted()
                if Self.hasCompleteHTTPResponse(responseData) {
                    break
                }
                throw error
            }
            try checkStillWanted()
            if chunk.isEmpty { break }
            guard chunk.count <= Self.maxHTTPResponseBytes - responseData.count else {
                throw CompanionClientError.httpError(413, "HTTP response exceeded maximum size")
            }
            responseData.append(chunk)
            if Self.responseBodyLength(in: responseData).declaredLength.map({ $0 > Self.maxHTTPResponseBytes }) == true {
                throw CompanionClientError.httpError(413, "HTTP response exceeded maximum size")
            }
            if Self.hasCompleteHTTPResponse(responseData) {
                break
            }
        }

        try checkStillWanted()

        return responseData
    }

    /// The error that ends a connection attempt parked in `.waiting`, or nil to keep waiting. These errors mean the
    /// system gave up on the attempt: it does not try again unless the network path changes. Local Network privacy also
    /// parks a connection here, while iOS asks the user, and retries it once they allow it.
    static func connectFailure(_ error: NWError, reason: NWPath.UnsatisfiedReason?) -> CompanionClientError? {
        guard reason != .localNetworkDenied, case let .posix(code) = error else { return nil }
        switch code {
        case .ECONNREFUSED, .EHOSTUNREACH, .ENETUNREACH, .EHOSTDOWN: return .unreachable
        case .ETIMEDOUT: return .timeout
        default: return nil
        }
    }

    private static func parseResponse(_ responseData: Data) throws -> (Int, Data) {
        guard let sep = responseData.range(of: Data("\r\n\r\n".utf8)) else {
            throw CompanionClientError.httpError(0, "Malformed HTTP response")
        }
        let headerStr = String(decoding: responseData[..<sep.lowerBound], as: UTF8.self)
        let lines = headerStr.components(separatedBy: "\r\n")
        let statusLine = lines.first ?? ""
        let parts = statusLine.split(separator: " ")
        let statusCode = parts.count >= 2 ? (Int(parts[1]) ?? 0) : 0
        var contentEncoding: String?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == "content-encoding" {
                contentEncoding = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces).lowercased()
                break
            }
        }
        var respBody = Data(responseData[sep.upperBound...])
        if contentEncoding == "lzfse" {
            guard let decoded = CompanionBinaryCodec.decompressLZFSEStream(respBody) else {
                throw CompanionClientError.httpError(statusCode, "Invalid LZFSE response payload")
            }
            respBody = decoded
        }
        return (statusCode, respBody)
    }

    private static func responseBodyLength(in data: Data) -> (declaredLength: Int?, receivedLength: Int) {
        guard let sep = data.range(of: Data("\r\n\r\n".utf8)) else { return (nil, 0) }
        let received = data.distance(from: sep.upperBound, to: data.endIndex)
        let headerStr = String(decoding: data[..<sep.lowerBound], as: UTF8.self)
        for line in headerStr.components(separatedBy: "\r\n").dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if name == "content-length" {
                    let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if let expectedLen = Int(value), expectedLen >= 0 {
                        return (expectedLen, received)
                    }
                }
            }
        }
        return (nil, received)
    }

    private static func hasCompleteHTTPResponse(_ data: Data) -> Bool {
        let info = responseBodyLength(in: data)
        guard let expectedLen = info.declaredLength else { return false }
        return info.receivedLength >= expectedLen
    }
}

/// Keeps `CompanionClient` set to the Mac the user is paired with and agreed to use. All of that can change faster than the
/// client is reconfigured, so routing closes on every change and opens again when the newest configuration has finished.
/// `Specs/CompanionRouting.tla` is the model, and its tests replay this class against it.
@MainActor
public final class CompanionSessionController {
    public let client: CompanionClient
    private let saveRecord: @MainActor (CompanionPairingRecord) throws -> Void
    private let deleteRecord: @MainActor () throws -> Void
    private let pairAction: @Sendable (CompanionPairingPayload, String) async throws -> CompanionPairingRecord

    public private(set) var pairedRecord: CompanionPairingRecord?
    /// The Mac the client is known to be set to.
    public private(set) var syncedRecord: CompanionPairingRecord?
    public private(set) var hasConfirmedConsent: Bool
    public private(set) var preference: CompanionEnginePreference
    /// Runs after every step, including a configuration that a newer one already replaced.
    public var onStateChange: (@MainActor () -> Void)?
    private var isPairing = false
    /// The newest pairing, confirmation or unpairing. An older one still under way must not change anything.
    private var newestOperation = 0
    private var newestSync = 0
    private var syncTask: Task<Void, Never>?

    /// The Mac the client should be set to now.
    private var wantedRecord: CompanionPairingRecord? {
        hasConfirmedConsent && preference != .localOnly && !isPairing ? pairedRecord : nil
    }

    public init(
        client: CompanionClient,
        initialRecord: CompanionPairingRecord?,
        hasConfirmedConsent: Bool,
        initialPreference: CompanionEnginePreference = .auto,
        saveRecord: @escaping @MainActor (CompanionPairingRecord) throws -> Void,
        deleteRecord: @escaping @MainActor () throws -> Void,
        pairAction: (@Sendable (CompanionPairingPayload, String) async throws -> CompanionPairingRecord)? = nil
    ) {
        self.client = client
        self.pairedRecord = initialRecord
        self.preference = initialPreference
        self.hasConfirmedConsent = hasConfirmedConsent
        self.saveRecord = saveRecord
        self.deleteRecord = deleteRecord
        self.pairAction = pairAction ?? { [client] payload, deviceName in
            try await client.pair(
                payload: payload,
                clientDeviceName: deviceName,
                configureOnSuccess: false
            )
        }
        syncedRecord = wantedRecord
    }

    public func canRoute(preference overridePreference: CompanionEnginePreference? = nil) -> Bool {
        guard overridePreference != .localOnly, let wantedRecord else { return false }
        return syncedRecord == wantedRecord
    }

    /// Configurations finish in order, and each one cuts the client's open connections.
    @discardableResult
    private func syncClient() -> Task<Void, Never> {
        syncedRecord = nil
        newestSync &+= 1
        let sync = newestSync, target = wantedRecord, previous = syncTask
        let task = Task { @MainActor [weak self, client] in
            await previous?.value
            await client.configure(with: target)
            guard let self else { return }
            if sync == newestSync { syncedRecord = target }
            onStateChange?()
        }
        syncTask = task
        return task
    }

    public func setPreference(_ newPreference: CompanionEnginePreference) {
        guard preference != newPreference else { return }
        let previouslyWanted = wantedRecord
        preference = newPreference
        SecurityAuditLog.shared.record(.companionConsentChanged, outcome: newPreference == .localOnly ? .revoked : .success, actor: .localUser, origin: .companionSettings)
        if newPreference == .localOnly && isPairing {
            newestOperation &+= 1
            isPairing = false
            syncClient()
        } else if wantedRecord != previouslyWanted {
            syncClient()
        }
        onStateChange?()
    }

    /// Returns nil when a newer pairing, confirmation or unpairing took over.
    public func pair(
        payload: CompanionPairingPayload,
        clientDeviceName: String,
        onBeforeConfigure: (@MainActor () -> Void)? = nil
    ) async -> Result<CompanionPairingRecord, Error>? {
        newestOperation &+= 1
        let operation = newestOperation
        isPairing = true
        let oldMacLeft = syncClient()
        onStateChange?()
        await oldMacLeft.value
        guard operation == newestOperation else { return nil }

        do {
            let record = try await pairAction(payload, clientDeviceName)
            guard operation == newestOperation else { return nil }
            try saveRecord(record)
            isPairing = false
            pairedRecord = record
            hasConfirmedConsent = true
            onBeforeConfigure?()
            guard operation == newestOperation else { return nil }
            await syncClient().value
            return operation == newestOperation ? .success(record) : nil
        } catch {
            guard operation == newestOperation else { return nil }
            isPairing = false
            if wantedRecord != nil { await syncClient().value }
            return operation == newestOperation ? .failure(error) : nil
        }
    }

    public func confirmExisting(
        onBeforeConfigure: (@MainActor () -> Void)? = nil
    ) async -> Bool {
        guard pairedRecord != nil else { return false }
        newestOperation &+= 1
        let operation = newestOperation
        isPairing = false
        syncedRecord = nil
        hasConfirmedConsent = true
        onBeforeConfigure?()
        guard operation == newestOperation else { return false }
        await syncClient().value
        return operation == newestOperation
    }

    /// Nothing is sent without consent, so the routing preference stays as the user left it. Returns false when the Keychain
    /// kept the pairing.
    @discardableResult
    public func unpair() -> Bool {
        newestOperation &+= 1
        isPairing = false
        hasConfirmedConsent = false
        let deleted = (try? deleteRecord()) != nil
        if deleted { pairedRecord = nil }
        SecurityAuditLog.shared.record(.companionClientUnpair, outcome: deleted ? .revoked : .failure, actor: .localUser, origin: .companionSettings)
        syncClient()
        onStateChange?()
        return deleted
    }

    public func waitForSync() async {
        await syncTask?.value
    }
}

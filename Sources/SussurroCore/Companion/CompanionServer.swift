#if os(macOS)
import Foundation
import Network
import Security
import Synchronization

public enum CompanionServerError: Error, LocalizedError, Sendable {
    case invalidPort
    case tlsIdentityRequired
    case failedToStart(String)
    case payloadTooLarge
    case badRequest(String)
    case unauthorized

    public var errorDescription: String? {
        switch self {
        case .invalidPort: "Invalid companion listener port."
        case .tlsIdentityRequired: "TLS identity required when enabling encrypted companion mode."
        case let .failedToStart(msg): "Companion server failed to start: \(msg)"
        case .payloadTooLarge: "HTTP request payload exceeds maximum allowed size."
        case let .badRequest(msg): "Invalid HTTP request: \(msg)"
        case .unauthorized: "HTTP request is not authorized."
        }
    }
}

/// Opt-in Mac Companion, or the optional hardened loopback OpenAI-compatible transcription server (both off by default).
/// The two need an instance each, because only the first one is encrypted.
///
/// The Companion speaks TLS with this Mac's own certificate, advertises `_sussurro._tcp` via Bonjour and requires
/// one-time pairing secret exchange followed by per-device Bearer token authentication on `/transcribe`.
/// With `localOpenAIAPIEnabled`, the server speaks plain HTTP on the loopback interface only and serves `/v1/health` and
/// `/v1/audio/transcriptions` to verified requests (`isLoopbackPeer`, `Origin` absent, loopback `Host` header).
public actor CompanionServer {
    private let engine: any TranscriptionEngine
    private let serverName: String
    private var listener: NWListener?
    private var activePort: UInt16 = 0
    private var localOpenAIAPIEnabled = false
    /// Only the newest code pairs. Issuing another one or stopping the server cancels it.
    private var pendingPairingToken: String?
    private var issuedBearerTokens: Set<String> = []
    /// Kept as long as the tokens, so a paired iPhone still recognizes this Mac after the server is turned off and on.
    private var tls: CompanionTLSCredentials?
    private var sessionMachine = CompanionSessionMachine()
    private let queue = DispatchQueue(label: "dev.mneves.Sussurro.companionServer")
    private let requestReceiveTimeout: Duration

    public init(
        engine: any TranscriptionEngine,
        serverName: String = Host.current().localizedName ?? "Sussurro Mac",
        requestReceiveTimeout: Duration = .seconds(15)
    ) {
        self.engine = engine
        self.serverName = serverName
        self.requestReceiveTimeout = requestReceiveTimeout
    }

    public var isRunning: Bool {
        listener != nil && activePort != 0
    }

    public var listeningPort: UInt16 {
        activePort
    }

    /// Returns nil unless the encrypted listener is running: the code carries its port and certificate.
    public func issuePairingPayload(
        host: String = "127.0.0.1",
        tailscaleHost: String? = nil
    ) -> CompanionPairingPayload? {
        guard let tls, isRunning, !localOpenAIAPIEnabled else { return nil }
        let secret = CompanionAuth.generateSecretToken()
        pendingPairingToken = secret
        sessionMachine.apply(.issuePairingToken)
        assert(sessionMachine.holdsAllInvariants)
        return CompanionPairingPayload(
            host: host,
            port: activePort,
            tailscaleHost: tailscaleHost,
            certSHA256: tls.certSHA256,
            pairingToken: secret,
            deviceName: serverName
        )
    }

    public func authorizeBearerToken(_ token: String) {
        issuedBearerTokens.insert(token)
    }

    public func revokeAllTokens() {
        revokePairingToken()
        issuedBearerTokens.removeAll()
        SecurityAuditLog.shared.record(.companionServerTokensRevoked, outcome: .revoked, actor: .localUser, origin: .companionServer)
    }

    private func revokePairingToken() {
        pendingPairingToken = nil
        sessionMachine.apply(.revokePairingToken)
        assert(sessionMachine.holdsAllInvariants)
    }

    @discardableResult
    public func start(
        port: UInt16 = 0,
        localhostOnly: Bool = false,
        advertiseBonjour: Bool = true,
        localOpenAIAPIEnabled: Bool = false
    ) async throws -> UInt16 {
        stop()
        self.localOpenAIAPIEnabled = localOpenAIAPIEnabled

        // Without encryption nothing may leave this Mac.
        let loopbackOnly = localhostOnly || localOpenAIAPIEnabled
        let params = try localOpenAIAPIEnabled ? NWParameters.tcp : encryptedParameters()
        if loopbackOnly {
            params.requiredInterfaceType = .loopback
        }

        let newListener: NWListener
        if port == 0 {
            newListener = try NWListener(using: params)
        } else {
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                throw CompanionServerError.invalidPort
            }
            newListener = try NWListener(using: params, on: nwPort)
        }

        if advertiseBonjour && !loopbackOnly {
            newListener.service = NWListener.Service(name: serverName, type: CompanionAuth.bonjourServiceType)
        }

        // Register before suspension so a simultaneous stop also cancels a pending bind.
        listener = newListener
        defer {
            if listener === newListener && activePort == 0 { stop() }
        }
        let resumed = Mutex(false)
        let readyPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            newListener.stateUpdateHandler = { [weak newListener] state in
                let result: Result<UInt16, CompanionServerError>
                switch state {
                case .ready:
                    guard let port = newListener?.port else { return }
                    result = .success(port.rawValue)
                case let .failed(error):
                    result = .failure(.failedToStart(error.localizedDescription))
                case .cancelled:
                    result = .failure(.failedToStart("Listener cancelled"))
                default:
                    return
                }
                if !resumed.withLock({ flag in defer { flag = true }; return flag }) {
                    continuation.resume(with: result)
                }
            }
            newListener.newConnectionHandler = { [weak self, weak newListener] connection in
                guard let self, let newListener else {
                    connection.cancel()
                    return
                }
                Task { await self.handleConnection(connection, from: newListener) }
            }
            newListener.start(queue: queue)
        }

        guard listener === newListener else { throw CancellationError() }
        activePort = readyPort
        return readyPort
    }

    private func encryptedParameters() throws -> NWParameters {
        let tls = try self.tls ?? CompanionTLSCredentials()
        self.tls = tls
        let options = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(options.securityProtocolOptions, try tls.makeIdentity())
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv13)
        return NWParameters(tls: options)
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        for connection in openConnections.values { connection.forceCancel() }
        activePort = 0
        localOpenAIAPIEnabled = false
        revokePairingToken()
    }

    /// Bodies larger than this are read only after the headers already authorize the route.
    static let maxUnauthenticatedBodyBytes = 64 * 1024
    static let maxAuthenticatedBodyBytes = 64 * 1024 * 1024
    /// Bounds aggregate buffering: at most this many requests are being received or served at once.
    static let maxConcurrentConnections = 8
    private var openConnections: [ObjectIdentifier: NWConnection] = [:]

    private func handleConnection(_ connection: NWConnection, from source: NWListener) {
        guard listener === source, openConnections.count < Self.maxConcurrentConnections else {
            connection.cancel()
            return
        }
        openConnections[ObjectIdentifier(connection)] = connection
        let isPrimarySession = (sessionMachine.connPhase == .idle)
        if isPrimarySession {
            sessionMachine.apply(.acceptConnection)
        } else {
            sessionMachine.apply(.peerArriveConcurrent)
        }
        assert(sessionMachine.holdsAllInvariants)
        connection.start(queue: queue)
        let isLoopbackPeer = Self.isLoopbackEndpoint(connection.endpoint)
        let bearerTokens = issuedBearerTokens
        let localAPIEnabled = localOpenAIAPIEnabled
        let port = activePort
        let bodyLimit: @Sendable (String, [String: String]) -> Int = { path, headers in
            Self.allowedBodyBytes(
                path: path, headers: headers, bearerTokens: bearerTokens,
                isLoopbackPeer: isLoopbackPeer, localAPIEnabled: localAPIEnabled, port: port
            )
        }
        // The watchdog bounds only request receipt (slowloris / idle peers). Once the request is fully read it is
        // disarmed, so a long transcription is answered instead of being cut off mid-inference.
        let receiveTimeout = requestReceiveTimeout
        let watchdog = Task {
            try await Task.sleep(for: receiveTimeout)
            connection.cancel()
        }
        Task {
            defer {
                watchdog.cancel()
                connection.cancel()
                self.openConnections.removeValue(forKey: ObjectIdentifier(connection))
                if isPrimarySession {
                    self.sessionMachine.apply(.rejectOrCloseConnection)
                } else {
                    self.sessionMachine.apply(.peerLeaveConcurrent)
                }
                assert(self.sessionMachine.holdsAllInvariants)
            }
            do {
                let request = try await Self.receiveHTTPRequest(on: connection, bodyLimit: bodyLimit)
                watchdog.cancel()
                guard listener === source else { return }
                if isPrimarySession {
                    let isAuth = bodyLimit(request.path, request.headers) == Self.maxAuthenticatedBodyBytes
                    let exceedsUnauthCap = isAuth && (request.body.count > Self.maxUnauthenticatedBodyBytes)
                    self.sessionMachine.apply(.validateHeaders(authenticated: isAuth, bodyExceedsUnauthCap: exceedsUnauthCap))
                    assert(self.sessionMachine.holdsAllInvariants)
                }
                let response = await routeRequest(request, isLoopbackPeer: isLoopbackPeer, isPrimarySession: isPrimarySession)
                guard listener === source else { return }
                prepareSendResponse(isPrimarySession: isPrimarySession)
                // A peer that stops reading must not pin the connection: bound delivery separately.
                let sendWatchdog = Task {
                    try await Task.sleep(for: receiveTimeout)
                    connection.cancel()
                }
                defer { sendWatchdog.cancel() }
                try await Self.sendHTTPResponse(response, acceptEncoding: request.headers["accept-encoding"], on: connection)
            } catch CompanionServerError.unauthorized {
                prepareSendResponse(isPrimarySession: isPrimarySession)
                try? await Self.sendHTTPResponse((401, "Unauthorized", "application/json", Self.jsonError("unauthorized")), on: connection)
            } catch CompanionServerError.payloadTooLarge {
                prepareSendResponse(isPrimarySession: isPrimarySession)
                try? await Self.sendHTTPResponse((413, "Payload Too Large", "application/json", Self.jsonError("payload_too_large")), on: connection)
            } catch {
                prepareSendResponse(isPrimarySession: isPrimarySession)
                try? await Self.sendHTTPResponse((400, "Bad Request", "application/json", Self.jsonError("bad_request")), on: connection)
            }
        }
    }

    private func prepareSendResponse(isPrimarySession: Bool) {
        guard isPrimarySession else { return }
        if sessionMachine.connPhase == .inferencing {
            sessionMachine.apply(.finishInferenceStartSend)
        } else {
            sessionMachine.apply(.startDirectSend)
        }
        assert(sessionMachine.holdsAllInvariants)
    }

    // A remote client may use a different language from the Mac hosting the engine.
    static func apiErrorMessage(_ error: any Error) -> String {
        guard let failure = error as? any TranscriptionFailure else { return error.localizedDescription }
        let english = Bundle.main.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))
        return String(localized: failure.message, bundle: english ?? .main)
    }

    private static func jsonError(_ message: String) -> Data {
        struct ErrorBody: Encodable { let error: String }
        return (try? JSONEncoder().encode(ErrorBody(error: message))) ?? Data("{\"error\":\"internal_error\"}".utf8)
    }

    private static func isLoopbackEndpoint(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = endpoint else { return false }
        switch host {
        case let .ipv4(addr):
            let raw = addr.rawValue
            return raw.count == 4 && raw[raw.startIndex] == 127
        case let .ipv6(addr):
            let bytes = Array(addr.rawValue)
            if bytes.count == 16 {
                let isV6Loopback = bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
                let isMappedV4Loopback = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xff && bytes[11] == 0xff && bytes[12] == 127
                return isV6Loopback || isMappedV4Loopback
            }
            return false
        case let .name(name, _):
            let lower = name.lowercased()
            return lower == "localhost" || lower == "127.0.0.1" || lower == "::1"
        @unknown default:
            return false
        }
    }

    private func routeRequest(_ req: HTTPRequest, isLoopbackPeer: Bool, isPrimarySession: Bool) async -> (Int, String, String, Data) {
        let pathOnly = req.path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? req.path
        // Each server answers only its own routes, so nothing of the Companion is ever served without encryption.
        guard pathOnly.hasPrefix("/v1/") == localOpenAIAPIEnabled else {
            return (404, "Not Found", "application/json", Self.jsonError("not_found"))
        }

        switch (req.method, pathOnly) {
        case ("GET", "/health"):
            let st = await engine.status()
            let payload = CompanionHealthResponse(status: "ok", serverName: serverName, engineReady: st.isReady)
            let data = (try? JSONEncoder().encode(payload)) ?? Data()
            return (200, "OK", "application/json", data)

        case ("POST", "/pair"):
            let pairOrigin: SecurityAuditOrigin = isLoopbackPeer ? .loopback : .lanTLS
            guard let pairReq = try? JSONDecoder().decode(CompanionPairRequest.self, from: req.body) else {
                SecurityAuditLog.shared.record(.companionServerPair, outcome: .failure, actor: .pairingClient, origin: pairOrigin)
                return (400, "Bad Request", "application/json", Data("{\"error\":\"invalid_pair_request\"}".utf8))
            }
            guard let expected = pendingPairingToken, CompanionAuth.constantTimeEquals(expected, pairReq.pairingToken) else {
                SecurityAuditLog.shared.record(.companionServerPair, outcome: .denied, actor: .pairingClient, origin: pairOrigin)
                return (401, "Unauthorized", "application/json", Data("{\"error\":\"invalid_pairing_token\"}".utf8))
            }
            // One-time secret: consume immediately so replay fails.
            pendingPairingToken = nil
            sessionMachine.apply(.consumePairingToken)
            assert(sessionMachine.pairingTokenState == .consumed && sessionMachine.holdsAllInvariants)
            let bearer = CompanionAuth.generateSecretToken()
            issuedBearerTokens.insert(bearer)
            let resp = CompanionPairResponse(bearerToken: bearer, serverName: serverName)
            let data = (try? JSONEncoder().encode(resp)) ?? Data()
            SecurityAuditLog.shared.record(.companionServerPair, outcome: .success, actor: .pairingClient, origin: pairOrigin)
            return (200, "OK", "application/json", data)

        case ("POST", "/transcribe"):
            guard hasValidBearerAuth(req.headers) else {
                return (401, "Unauthorized", "application/json", Data("{\"error\":\"unauthorized\"}".utf8))
            }
            guard let transReq = try? JSONDecoder().decode(CompanionTranscribeRequest.self, from: req.body),
                  let samples = transReq.decodedSamples(), !samples.isEmpty else {
                return (400, "Bad Request", "application/json", Data("{\"error\":\"invalid_audio_payload\"}".utf8))
            }
            do {
                if isPrimarySession {
                    sessionMachine.apply(.finishBodyStartInference(codec: .json))
                    assert(sessionMachine.holdsAllInvariants)
                }
                let result = try await engine.transcribe(
                    samples: samples,
                    language: transReq.language,
                    mode: transReq.mode,
                    timestamps: transReq.timestamps,
                    quantization: transReq.quantization,
                    encoder: transReq.encoder
                )
                let resp = CompanionTranscribeResponse(result: result, serverName: serverName)
                if Self.acceptsMediaType(req.headers["accept"], target: CompanionBinaryResponseCodec.contentType) {
                    return (200, "OK", CompanionBinaryResponseCodec.contentType, CompanionBinaryResponseCodec.encode(resp))
                }
                let data = try JSONEncoder().encode(resp)
                return (200, "OK", "application/json", data)
            } catch {
                return (500, "Internal Server Error", "application/json", Self.jsonError(Self.apiErrorMessage(error)))
            }

        case ("POST", "/transcribe-bin"):
            guard hasValidBearerAuth(req.headers) else {
                return (401, "Unauthorized", "application/json", Data("{\"error\":\"unauthorized\"}".utf8))
            }
            guard let (header, samples) = CompanionBinaryCodec.decode(req.body), !samples.isEmpty else {
                return (400, "Bad Request", "application/json", Data("{\"error\":\"invalid_binary_audio_payload\"}".utf8))
            }
            do {
                if isPrimarySession {
                    let codec: CompanionSessionMachine.CodecKind = req.body.starts(with: CompanionBinaryCodec.magicV2) ? .srb2 : .srb1
                    sessionMachine.apply(.finishBodyStartInference(codec: codec))
                    assert(sessionMachine.holdsAllInvariants)
                }
                let result = try await engine.transcribe(
                    samples: samples,
                    language: header.language,
                    mode: header.mode,
                    timestamps: header.timestamps,
                    quantization: header.quantization,
                    encoder: header.encoder
                )
                let resp = CompanionTranscribeResponse(result: result, serverName: serverName)
                if Self.acceptsMediaType(req.headers["accept"], target: CompanionBinaryResponseCodec.contentType) {
                    return (200, "OK", CompanionBinaryResponseCodec.contentType, CompanionBinaryResponseCodec.encode(resp))
                }
                let data = try JSONEncoder().encode(resp)
                return (200, "OK", "application/json", data)
            } catch {
                return (500, "Internal Server Error", "application/json", Self.jsonError(Self.apiErrorMessage(error)))
            }

        case ("GET", "/v1/health"):
            if let rejection = authorizeOpenAIRoute(req, isLoopbackPeer: isLoopbackPeer) {
                return rejection
            }
            let st = await engine.status()
            let payload = CompanionHealthResponse(status: "ok", serverName: serverName, engineReady: st.isReady)
            let data = (try? JSONEncoder().encode(payload)) ?? Data()
            return (200, "OK", "application/json", data)

        case ("POST", "/v1/audio/transcriptions"):
            if let rejection = authorizeOpenAIRoute(req, isLoopbackPeer: isLoopbackPeer) {
                return rejection
            }
            return await handleOpenAITranscription(req, isPrimarySession: isPrimarySession)

        default:
            return (404, "Not Found", "application/json", Self.jsonError("not_found"))
        }
    }

    private func authorizeOpenAIRoute(_ req: HTTPRequest, isLoopbackPeer: Bool) -> (Int, String, String, Data)? {
        guard isLoopbackPeer else {
            return (403, "Forbidden", "application/json", Self.jsonError("loopback_only_endpoint"))
        }
        if let headerFailure = LocalAPIRequestGuard.validateLoopbackHeaders(
            host: req.headers["host"],
            origin: req.headers["origin"],
            port: activePort
        ) {
            return (403, "Forbidden", "application/json", Self.jsonError(headerFailure))
        }
        return nil
    }

    /// Parses an RFC 9110 §12.4.2 `Accept` header and returns true only when `target` matches
    /// an exact media type with a syntactically valid quality weight `q > 0`.
    static func acceptsMediaType(_ header: String?, target: String) -> Bool {
        guard let header, !header.isEmpty else { return false }
        let normalizedTarget = target.lowercased()
        for entry in header.split(separator: ",", omittingEmptySubsequences: false) {
            let parts = entry.split(separator: ";", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let mediaType = parts.first?.lowercased(), mediaType == normalizedTarget else {
                continue
            }
            var qValue = 1.0
            var seenQ = false
            var valid = true
            for param in parts.dropFirst() {
                let kv = param.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard let key = kv.first?.lowercased() else { continue }
                if key == "q" {
                    guard kv.count == 2, !seenQ, let parsed = parseRFC9110QValue(kv[1]) else {
                        valid = false
                        break
                    }
                    seenQ = true
                    qValue = parsed
                }
            }
            return valid && qValue > 0.0
        }
        return false
    }

    private static func parseRFC9110QValue(_ raw: String) -> Double? {
        guard !raw.isEmpty else { return nil }
        if raw == "0" { return 0.0 }
        if raw == "1" { return 1.0 }
        if raw.hasPrefix("0.") {
            let frac = raw.dropFirst(2)
            guard frac.count <= 3, frac.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Double(raw)
        }
        if raw.hasPrefix("1.") {
            let frac = raw.dropFirst(2)
            guard frac.count <= 3, frac.allSatisfy({ $0 == "0" }) else { return nil }
            return 1.0
        }
        return nil
    }

    private func hasValidBearerAuth(_ headers: [String: String]) -> Bool {
        Self.bearerMatches(headers, tokens: issuedBearerTokens)
    }

    private static func bearerMatches(_ headers: [String: String], tokens: Set<String>) -> Bool {
        guard let auth = headers["authorization"],
              auth.lowercased().hasPrefix("bearer ") else {
            return false
        }
        let token = String(auth.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        return tokens.contains(where: { CompanionAuth.constantTimeEquals($0, token) })
    }

    /// Decided from the headers alone, before any body byte is buffered: only an authorized audio route may send
    /// a large body; everything else (pairing, health, unauthenticated peers) is capped at 64 KiB.
    static func allowedBodyBytes(
        path: String, headers: [String: String], bearerTokens: Set<String>,
        isLoopbackPeer: Bool, localAPIEnabled: Bool, port: UInt16
    ) -> Int {
        let pathOnly = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? path
        switch pathOnly {
        case "/transcribe", "/transcribe-bin":
            if bearerMatches(headers, tokens: bearerTokens) { return maxAuthenticatedBodyBytes }
        case "/v1/audio/transcriptions":
            let headersOK = LocalAPIRequestGuard.validateLoopbackHeaders(
                host: headers["host"], origin: headers["origin"], port: port
            ) == nil
            if localAPIEnabled, isLoopbackPeer, headersOK { return maxAuthenticatedBodyBytes }
        default:
            break
        }
        return maxUnauthenticatedBodyBytes
    }

    private func handleOpenAITranscription(_ req: HTTPRequest, isPrimarySession: Bool) async -> (Int, String, String, Data) {
        guard let boundary = LocalAPIRequestGuard.extractMultipartBoundary(from: req.headers["content-type"]) else {
            return (400, "Bad Request", "application/json", Data("{\"error\":\"multipart_boundary_required\"}".utf8))
        }
        let fields = LocalAPIRequestGuard.parseMultipartFormData(body: req.body, boundary: boundary)
        guard let fileField = fields.first(where: { $0.name == "file" }), !fileField.data.isEmpty else {
            return (400, "Bad Request", "application/json", Data("{\"error\":\"missing_file_field\"}".utf8))
        }

        let languageRaw = fields.first(where: { $0.name == "language" })
            .flatMap { String(data: $0.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let language = languageRaw.flatMap(SupportedLanguage.init(rawValue:)) ?? .auto

        let responseFormat = fields.first(where: { $0.name == "response_format" })
            .flatMap { String(data: $0.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            ?? "json"

        let ext = sanitizeAudioExtension(from: fileField.filename)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-api-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        do {
            try fileField.data.write(to: tempURL, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)

            let samples = try await AudioFileDecoder.decode16kMonoFloat(url: tempURL)
            if isPrimarySession {
                sessionMachine.apply(.finishBodyStartInference(codec: .json))
                assert(sessionMachine.holdsAllInvariants)
            }
            let wantTimestamps = responseFormat == "verbose_json" || responseFormat == "srt" || responseFormat == "vtt"
            let result = try await engine.transcribe(
                samples: samples,
                language: language,
                mode: .clean,
                timestamps: wantTimestamps && language.supportsWordTimestamps,
                quantization: .int4,
                encoder: .gpu
            )

            switch responseFormat {
            case "text":
                return (200, "OK", "text/plain; charset=utf-8", Data(result.text.utf8))
            case "srt":
                let srt = SubtitleFormatter.formatSRT(words: result.words, fallbackText: result.text)
                return (200, "OK", "text/plain; charset=utf-8", Data(srt.utf8))
            case "vtt":
                let vtt = SubtitleFormatter.formatVTT(words: result.words, fallbackText: result.text)
                return (200, "OK", "text/vtt; charset=utf-8", Data(vtt.utf8))
            case "verbose_json":
                struct VerbosePayload: Encodable {
                    let task: String
                    let language: String
                    let duration: Double
                    let text: String
                    let words: [TimedWord]
                }
                let payload = VerbosePayload(
                    task: "transcribe",
                    language: language.rawValue,
                    duration: result.timing.audioSeconds,
                    text: result.text,
                    words: result.words
                )
                let data = try JSONEncoder().encode(payload)
                return (200, "OK", "application/json", data)
            default:
                struct SimplePayload: Encodable { let text: String }
                let data = try JSONEncoder().encode(SimplePayload(text: result.text))
                return (200, "OK", "application/json", data)
            }
        } catch {
            return (400, "Bad Request", "application/json", Self.jsonError(Self.apiErrorMessage(error)))
        }
    }

    private func sanitizeAudioExtension(from filename: String?) -> String {
        guard let filename else { return "wav" }
        let ext = (filename as NSString).pathExtension.lowercased()
        let allowed: Set<String> = ["wav", "m4a", "mp3", "flac", "aiff", "aif", "aac", "mp4", "mov", "caf"]
        return allowed.contains(ext) ? ext : "wav"
    }

    private struct HTTPRequest: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
    }

    private static func receiveHTTPRequest(
        on connection: NWConnection,
        bodyLimit: @Sendable (String, [String: String]) -> Int
    ) async throws -> HTTPRequest {
        let maxHeaderBytes = 64 * 1024
        var maxBytes = maxHeaderBytes + maxAuthenticatedBodyBytes
        var buffer = Data()
        var headerEndIndex: Int?
        var expectedBodyLength = 0

        while true {
            try Task.checkCancellation()
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(returning: Data())
                    } else {
                        continuation.resume(throwing: CompanionServerError.failedToStart("Incomplete HTTP read"))
                    }
                }
            }
            if chunk.isEmpty { break }
            buffer.append(chunk)
            if headerEndIndex == nil && buffer.count > maxHeaderBytes {
                throw CompanionServerError.payloadTooLarge
            }
            if buffer.count > maxBytes {
                throw CompanionServerError.payloadTooLarge
            }

            if headerEndIndex == nil, let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                headerEndIndex = range.upperBound
                let headerText = String(decoding: buffer[..<range.lowerBound], as: UTF8.self)
                let lines = headerText.components(separatedBy: "\r\n")
                var sawContentLength = false
                for line in lines.dropFirst() {
                    if let colon = line.firstIndex(of: ":") {
                        let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                        if k == "transfer-encoding" {
                            throw CompanionServerError.badRequest("Transfer-Encoding not supported")
                        }
                        if k == "content-length" {
                            // Duplicate Content-Length is ambiguous framing (RFC 9112 §6.3): refuse instead of guessing.
                            guard !sawContentLength else {
                                throw CompanionServerError.badRequest("Duplicate Content-Length")
                            }
                            sawContentLength = true
                            let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                            guard let parsed = Int(v), parsed >= 0 else {
                                throw CompanionServerError.badRequest("Invalid Content-Length")
                            }
                            if parsed > maxBytes || (range.upperBound + parsed) > maxBytes {
                                throw CompanionServerError.payloadTooLarge
                            }
                            expectedBodyLength = parsed
                        }
                    }
                }
                let path = (lines.first ?? "").split(separator: " ").dropFirst().first.map(String.init) ?? ""
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
                        line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
                let limit = bodyLimit(path, headers)
                if expectedBodyLength > limit {
                    // Refused from the headers alone: an unauthorized peer never gets to make us buffer its body.
                    throw limit < maxAuthenticatedBodyBytes && path.hasPrefix("/transcribe")
                        ? CompanionServerError.unauthorized
                        : CompanionServerError.payloadTooLarge
                }
                maxBytes = range.upperBound + limit
            }

            if let hEnd = headerEndIndex, buffer.count >= hEnd + expectedBodyLength {
                break
            }
        }

        guard let hEnd = headerEndIndex else {
            throw CompanionServerError.badRequest("Malformed HTTP headers")
        }
        let headerText = String(decoding: buffer[..<(hEnd - 4)], as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        let requestLineParts = (lines.first ?? "").split(separator: " ")
        guard requestLineParts.count >= 2 else {
            throw CompanionServerError.badRequest("Malformed request line")
        }
        let method = String(requestLineParts[0])
        let path = String(requestLineParts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }
        guard buffer.count >= hEnd + expectedBodyLength else {
            throw CompanionServerError.badRequest("Truncated HTTP body")
        }
        let body = buffer[hEnd..<(hEnd + expectedBodyLength)]
        return HTTPRequest(method: method, path: path, headers: headers, body: Data(body))
    }

    private static func sendHTTPResponse(
        _ response: (Int, String, String, Data),
        acceptEncoding: String? = nil,
        on connection: NWConnection
    ) async throws {
        let (code, reason, contentType, rawBody) = response
        var body = rawBody
        var encodingHeader = ""
        if rawBody.count >= 256,
           let acceptEncoding,
           acceptEncoding.split(separator: ",").contains(where: { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("lzfse") }),
           let compressed = CompanionBinaryCodec.compressLZFSE(rawBody) {
            body = compressed
            encodingHeader = "Content-Encoding: lzfse\r\nVary: Accept-Encoding\r\n"
        }
        let header = "HTTP/1.1 \(code) \(reason)\r\nContent-Type: \(contentType)\r\n\(encodingHeader)Cache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var packet = Data(header.utf8)
        packet.append(body)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: packet, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }
}
#endif

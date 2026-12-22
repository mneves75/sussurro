import Foundation

/// Explicit state machine aligned 1-for-1 with `Specs/CompanionSession.tla`.
/// Proves one-time pairing token consumption, pre-auth body-size caps,
/// inference watchdog disarmament, concurrency cap, and TLS pin gating.
public struct CompanionSessionMachine: Sendable, Equatable {
    public enum PairingTokenState: String, Sendable, Equatable {
        case none
        case issued
        case consumed
    }

    public enum ConnPhase: String, Sendable, Equatable {
        case idle
        case readingHeaders
        case readingBody
        case inferencing
        case sending
    }

    public enum CodecKind: String, Sendable, Equatable {
        case srb2
        case srb1
        case json
    }

    public enum Event: Sendable, Equatable {
        case toggleTLSPin(valid: Bool)
        case issuePairingToken
        case revokePairingToken
        case acceptConnection
        case validateHeaders(authenticated: Bool, bodyExceedsUnauthCap: Bool)
        case consumePairingToken
        case finishBodyStartInference(codec: CodecKind)
        case finishInferenceStartSend
        case startDirectSend
        case rejectOrCloseConnection
        case peerArriveConcurrent
        case peerLeaveConcurrent
    }

    public struct TraceObservation: Encodable, Sendable, Equatable {
        public let pairingTokenState: String
        public let issuedForToken: Int
        public let openConnections: Int
        public let connPhase: String
        public let authenticated: Bool
        public let bodyExceedsUnauthCap: Bool
        public let receiveWatchdogArmed: Bool
        public let sendWatchdogArmed: Bool
        public let codec: String
        public let tlsPinValid: Bool
    }

    public static let maxModelConnections = 8

    public private(set) var pairingTokenState: PairingTokenState = .none
    public private(set) var issuedForToken = 0
    public private(set) var openConnections = 0
    public private(set) var connPhase: ConnPhase = .idle
    public private(set) var authenticated = false
    public private(set) var bodyExceedsUnauthCap = false
    public private(set) var receiveWatchdogArmed = false
    public private(set) var sendWatchdogArmed = false
    public private(set) var codec: CodecKind = .srb2
    public private(set) var tlsPinValid = true
    public private(set) var trace: [TraceObservation] = []

    public init(recordTrace: Bool = false) {
        if recordTrace {
            trace.append(currentObservation())
        }
    }

    private func currentObservation() -> TraceObservation {
        TraceObservation(
            pairingTokenState: pairingTokenState.rawValue,
            issuedForToken: issuedForToken,
            openConnections: openConnections,
            connPhase: connPhase.rawValue,
            authenticated: authenticated,
            bodyExceedsUnauthCap: bodyExceedsUnauthCap,
            receiveWatchdogArmed: receiveWatchdogArmed,
            sendWatchdogArmed: sendWatchdogArmed,
            codec: codec.rawValue,
            tlsPinValid: tlsPinValid
        )
    }

    public var holdsAllInvariants: Bool {
        let tokenOnce = issuedForToken <= 1
        let largeBodyAuth = !bodyExceedsUnauthCap || authenticated
        let rxDisarmedDuringInfer = (connPhase != .inferencing) || !receiveWatchdogArmed
        let bounded = (0...Self.maxModelConnections).contains(openConnections)
        let txOnlyWhenSending = !sendWatchdogArmed || (connPhase == .sending)
        let pinRequired = (connPhase == .idle) || tlsPinValid
        return tokenOnce && largeBodyAuth && rxDisarmedDuringInfer && bounded && txOnlyWhenSending && pinRequired
    }

    @discardableResult
    public mutating func apply(_ event: Event, recordTrace: Bool = false) -> ConnPhase {
        switch event {
        case let .toggleTLSPin(valid):
            guard connPhase == .idle, openConnections == 0 else { break }
            tlsPinValid = valid

        case .issuePairingToken:
            pairingTokenState = .issued
            issuedForToken = 0

        case .revokePairingToken:
            guard pairingTokenState == .issued else { break }
            pairingTokenState = .none

        case .acceptConnection:
            guard connPhase == .idle, openConnections < Self.maxModelConnections, tlsPinValid else { break }
            openConnections += 1
            connPhase = .readingHeaders
            receiveWatchdogArmed = true
            sendWatchdogArmed = false
            authenticated = false
            bodyExceedsUnauthCap = false

        case let .validateHeaders(auth, large):
            guard connPhase == .readingHeaders, (!large || auth) else { break }
            connPhase = .readingBody
            authenticated = auth
            bodyExceedsUnauthCap = large

        case .consumePairingToken:
            // A peer can pair while the primary request is busy. Its bearer only authorizes future requests.
            let hasPeer = openConnections > (connPhase == .idle ? 0 : 1)
            guard connPhase == .readingBody || hasPeer, pairingTokenState == .issued, issuedForToken == 0 else { break }
            pairingTokenState = .consumed
            issuedForToken = 1

        case let .finishBodyStartInference(selectedCodec):
            guard connPhase == .readingBody, authenticated else { break }
            connPhase = .inferencing
            receiveWatchdogArmed = false
            codec = selectedCodec

        case .finishInferenceStartSend:
            guard connPhase == .inferencing else { break }
            connPhase = .sending
            sendWatchdogArmed = true

        case .startDirectSend:
            guard connPhase == .readingHeaders || connPhase == .readingBody else { break }
            connPhase = .sending
            receiveWatchdogArmed = false
            sendWatchdogArmed = true

        case .rejectOrCloseConnection:
            guard connPhase != .idle, openConnections > 0 else { break }
            openConnections -= 1
            connPhase = .idle
            authenticated = false
            bodyExceedsUnauthCap = false
            receiveWatchdogArmed = false
            sendWatchdogArmed = false

        case .peerArriveConcurrent:
            guard connPhase != .idle, openConnections < Self.maxModelConnections else { break }
            openConnections += 1

        case .peerLeaveConcurrent:
            guard openConnections > 0, (connPhase == .idle || openConnections > 1) else { break }
            openConnections -= 1
        }

        if recordTrace {
            trace.append(currentObservation())
        }
        return connPhase
    }
}

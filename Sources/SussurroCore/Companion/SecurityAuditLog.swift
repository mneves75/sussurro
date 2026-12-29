import Foundation
#if canImport(OSLog)
import OSLog
#endif
import Synchronization

public enum SecurityAuditAction: String, Codable, CaseIterable, Sendable {
    case companionServerPair
    case companionServerTokensRevoked
    case companionClientPair
    case companionClientUnpair
    case companionConsentChanged
    case transcriptExport
}

public enum SecurityAuditOutcome: String, Codable, CaseIterable, Sendable {
    case success
    case denied
    case failure
    case cancelled
    case revoked
}

/// Only closed labels are eligible for persistence. The app has no user accounts.
public enum SecurityAuditActor: String, Sendable {
    case localUser = "local-user"
    case pairingClient = "pairing-client"
}

public enum SecurityAuditOrigin: String, Sendable {
    case loopback
    case lanTLS = "lan-tls"
    case companionServer = "companion-server"
    case companionSettings = "companion-settings"
    case macExport = "mac-export"
    case iosHome = "ios-home"
    case iosHistory = "ios-history"
}

public struct SecurityAuditEvent: Equatable, Sendable {
    public let timestamp: Date
    public let action: SecurityAuditAction
    public let outcome: SecurityAuditOutcome
    public let actor: SecurityAuditActor
    public let origin: SecurityAuditOrigin

    public var formattedLine: String {
        "\(timestamp.ISO8601Format()) action=\(action.rawValue) outcome=\(outcome.rawValue) actor=\(actor.rawValue) origin=\(origin.rawValue)"
    }
}

/// Bounded, thread-safe, local-only audit trail for security-relevant Companion pairing/removal/consent
/// and transcript export actions. Never persists to iCloud or sends telemetry off-device.
/// The OS controls retention of the local unified log.
public final class SecurityAuditLog: Sendable {
    public static let shared = SecurityAuditLog()

    private struct State: Sendable {
        var events: [SecurityAuditEvent] = []
    }

    private let capacity: Int
    private let state: Mutex<State>

    public init(capacity: Int = 500) {
        self.capacity = max(16, capacity)
        self.state = Mutex(State())
    }

    public func record(
        _ action: SecurityAuditAction,
        outcome: SecurityAuditOutcome,
        actor: SecurityAuditActor,
        origin: SecurityAuditOrigin,
        at timestamp: Date = Date()
    ) {
        let event = SecurityAuditEvent(
            timestamp: timestamp,
            action: action,
            outcome: outcome,
            actor: actor,
            origin: origin
        )
        state.withLock { st in
            st.events.append(event)
            if st.events.count > capacity {
                st.events.removeFirst(st.events.count - capacity)
            }
        }
        #if canImport(OSLog)
        let logger = Logger(subsystem: "com.mneves.sussurro", category: "security-audit")
        logger.notice(
            "action=\(event.action.rawValue, privacy: .public) outcome=\(event.outcome.rawValue, privacy: .public) actor=\(event.actor.rawValue, privacy: .public) origin=\(event.origin.rawValue, privacy: .public)"
        )
        #endif
    }

    public func snapshot() -> [SecurityAuditEvent] {
        state.withLock { $0.events }
    }

    public func renderedLines() -> [String] {
        snapshot().map(\.formattedLine)
    }
}

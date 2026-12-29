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
    case revoked
}

/// One local security-relevant audit record (who, what, when, from where, outcome).
/// All free-form labels are reduced to bounded ASCII tokens with long token-like runs redacted;
/// secrets, bearer tokens, pairing codes and transcript/field text are never accepted by the API.
public struct SecurityAuditEvent: Equatable, Sendable {
    public let timestamp: Date
    public let action: SecurityAuditAction
    public let outcome: SecurityAuditOutcome
    public let actor: String
    public let origin: String

    public var formattedLine: String {
        "\(timestamp.ISO8601Format()) action=\(action.rawValue) outcome=\(outcome.rawValue) actor=\(actor) origin=\(origin)"
    }
}

/// Bounded, thread-safe, local-only audit trail for security-relevant Companion pairing/removal/consent
/// and transcript export actions. Never persists to iCloud or sends telemetry off-device.
/// Unified log entries redact actor/origin as `.private` while keeping action/outcome public.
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
        actor: String,
        origin: String,
        at timestamp: Date = Date()
    ) {
        let event = SecurityAuditEvent(
            timestamp: timestamp,
            action: action,
            outcome: outcome,
            actor: Self.sanitize(actor),
            origin: Self.sanitize(origin)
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
            "action=\(event.action.rawValue, privacy: .public) outcome=\(event.outcome.rawValue, privacy: .public) actor=\(event.actor, privacy: .private) origin=\(event.origin, privacy: .private)"
        )
        #endif
    }

    public func snapshot() -> [SecurityAuditEvent] {
        state.withLock { $0.events }
    }

    public func renderedLines() -> [String] {
        snapshot().map(\.formattedLine)
    }

    static func sanitize(_ input: String, maxLength: Int = 40) -> String {
        var mapped: [Unicode.Scalar] = []
        mapped.reserveCapacity(maxLength)
        for ch in input.unicodeScalars.prefix(512) {
            guard mapped.count < maxLength else { break }
            let v = ch.value
            let allowed = (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
                || ch == "." || ch == "_" || ch == "-" || ch == ":"
            mapped.append(allowed ? ch : Unicode.Scalar(95))
        }
        // Redact long unbroken alphanumeric runs (token/secret-shaped values) defensively.
        var i = 0
        while i < mapped.count {
            if isAlphaNum(mapped[i]) {
                var j = i
                while j < mapped.count, isAlphaNum(mapped[j]) { j += 1 }
                if j - i > 24 {
                    let replacement: [Unicode.Scalar] = Array("redacted".unicodeScalars)
                    mapped.replaceSubrange(i..<j, with: replacement)
                    i += replacement.count
                    continue
                }
                i = j
            } else {
                i += 1
            }
        }
        var uv = String.UnicodeScalarView()
        for ch in mapped where uv.count < maxLength { uv.append(ch) }
        let s = String(uv)
        return s.isEmpty ? "unknown" : s
    }

    private static func isAlphaNum(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
    }
}

import Foundation

/// Deterministic state machine mirroring `Specs/IOSCaptureHandoff.tla`.
/// Tracks cross-process capture, Write-Ahead Log (WAL) audio recovery across Jetsam kills,
/// Zero-Vanishing-Text ordering, and warm-session handoff generations.
public struct IOSCaptureHandoffMachine: Equatable, Sendable {
    public enum ExtensionState: String, Codable, Equatable, Sendable {
        case idle
        case recording
        case killed
        case transcribing
        case inserting
    }

    public enum HostState: String, Codable, Equatable, Sendable {
        case inactive
        case warm
        case recording
        case transcribing
    }

    public enum TransitionError: Error, Equatable, Sendable {
        case invalidState
        case cohereDisallowedInKeyboard
        case staleGeneration
        case historyNotPersisted
        case walNotPersisted
    }

    public private(set) var extensionState: ExtensionState = .idle
    public private(set) var hostState: HostState = .inactive
    public private(set) var walPersisted: Bool = false
    public private(set) var historyPersisted: Bool = false
    public private(set) var inserted: Bool = false
    public private(set) var killCount: Int = 0
    public private(set) var cohereAllowedInKeyboard: Bool = true
    public private(set) var generation: UInt64 = 0
    public private(set) var activeJobGeneration: UInt64 = 0
    public private(set) var handoffExpired: Bool = false
    public private(set) var metalActive: Bool = false

    public init(killCount: Int = 0) {
        self.killCount = max(0, killCount)
        self.cohereAllowedInKeyboard = self.killCount < 2
    }

    @discardableResult
    public mutating func startExtensionRecording() throws -> UInt64 {
        guard extensionState == .idle,
              hostState == .inactive || hostState == .warm else {
            throw TransitionError.invalidState
        }
        generation &+= 1
        activeJobGeneration = generation
        extensionState = .recording
        walPersisted = true
        historyPersisted = false
        inserted = false
        handoffExpired = false
        return generation
    }

    public mutating func markJetsamKilled() throws {
        guard extensionState == .recording || extensionState == .transcribing else {
            throw TransitionError.invalidState
        }
        extensionState = .killed
        killCount += 1
        if killCount >= 2 {
            cohereAllowedInKeyboard = false
        }
        metalActive = false
    }

    public mutating func recoverWALInHost() throws {
        guard extensionState == .killed,
              hostState == .inactive || hostState == .warm else {
            throw TransitionError.invalidState
        }
        guard walPersisted else {
            throw TransitionError.walNotPersisted
        }
        extensionState = .idle
        hostState = .transcribing
        metalActive = true
    }

    public mutating func finishExtensionRecordingToANE(jobGeneration: UInt64) throws {
        guard extensionState == .recording else {
            throw TransitionError.invalidState
        }
        guard cohereAllowedInKeyboard else {
            throw TransitionError.cohereDisallowedInKeyboard
        }
        guard jobGeneration == generation else {
            throw TransitionError.staleGeneration
        }
        extensionState = .transcribing
        metalActive = false
    }

    public mutating func finishExtensionTranscribeAndPersist(jobGeneration: UInt64) throws {
        guard extensionState == .transcribing else {
            throw TransitionError.invalidState
        }
        guard jobGeneration == generation, activeJobGeneration == generation else {
            throw TransitionError.staleGeneration
        }
        historyPersisted = true
        extensionState = .inserting
    }

    public mutating func insertTextFromExtension(jobGeneration: UInt64) throws {
        guard extensionState == .inserting else {
            throw TransitionError.invalidState
        }
        guard historyPersisted else {
            throw TransitionError.historyNotPersisted
        }
        guard jobGeneration == generation, activeJobGeneration == generation else {
            throw TransitionError.staleGeneration
        }
        inserted = true
        extensionState = .idle
    }

    @discardableResult
    public mutating func startHostAppHop() throws -> UInt64 {
        guard extensionState == .idle,
              hostState == .inactive || hostState == .warm else {
            throw TransitionError.invalidState
        }
        generation &+= 1
        activeJobGeneration = generation
        hostState = .recording
        walPersisted = true
        historyPersisted = false
        inserted = false
        handoffExpired = false
        metalActive = false
        return generation
    }

    public mutating func beginHostTranscription(useMetal: Bool) throws {
        guard hostState == .recording else {
            throw TransitionError.invalidState
        }
        hostState = .transcribing
        metalActive = useMetal
    }

    public mutating func finishHostPersistAndDeliver(jobGeneration: UInt64) throws {
        guard hostState == .transcribing else {
            throw TransitionError.invalidState
        }
        guard jobGeneration == generation, activeJobGeneration == generation else {
            throw TransitionError.staleGeneration
        }
        historyPersisted = true
        hostState = .inactive
        metalActive = false
    }

    public mutating func warmHost() throws {
        guard hostState == .inactive, extensionState == .idle else {
            throw TransitionError.invalidState
        }
        hostState = .warm
        metalActive = false
    }

    public mutating func expireWarmHost() throws {
        guard hostState == .warm else {
            throw TransitionError.invalidState
        }
        hostState = .inactive
        handoffExpired = true
        metalActive = false
    }

    public mutating func resetKillGuard() {
        killCount = 0
        cohereAllowedInKeyboard = true
    }
}

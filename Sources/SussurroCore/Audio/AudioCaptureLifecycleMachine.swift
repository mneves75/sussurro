import Foundation

/// Explicit state machine aligned 1-for-1 with `Specs/AudioCaptureLifecycle.tla`.
/// Proves Hard Invariant #5 (engine closed when idle, bounded warm pre-roll, no start during drain).
public struct AudioCaptureLifecycleMachine: Sendable, Equatable {
    public enum Phase: String, Sendable, Equatable {
        case idle
        case capturing
        case warmIdle
        case draining
    }

    public enum BufferedState: String, Sendable, Equatable {
        case empty
        case bounded
        case unbounded
    }

    public enum Event: Sendable, Equatable {
        case startCapture
        case startFailedRollback
        case appendSamples
        case enableWarmIdleLimit
        case promoteWarmToCapture
        case discardBufferedSamples
        case stopOrCancelToDrain
        case completeOneRetirement
    }

    public struct TraceObservation: Encodable, Sendable, Equatable {
        public let phase: String
        public let engineOpen: Bool
        public let observerAttached: Bool
        public let pendingRetirements: Int
        public let bufferedSamples: String
        public let preRollLimitActive: Bool
    }

    public private(set) var phase: Phase = .idle
    public private(set) var engineOpen = false
    public private(set) var observerAttached = false
    public private(set) var pendingRetirements = 0
    public private(set) var bufferedSamples: BufferedState = .empty
    public private(set) var preRollLimitActive = false
    public private(set) var trace: [TraceObservation] = []

    public init(recordTrace: Bool = false) {
        if recordTrace {
            trace.append(currentObservation())
        }
    }

    private func currentObservation() -> TraceObservation {
        TraceObservation(
            phase: phase.rawValue,
            engineOpen: engineOpen,
            observerAttached: observerAttached,
            pendingRetirements: pendingRetirements,
            bufferedSamples: bufferedSamples.rawValue,
            preRollLimitActive: preRollLimitActive
        )
    }

    public var holdsAllInvariants: Bool {
        let idleClosed = (phase != .idle) || (!engineOpen && !observerAttached && bufferedSamples == .empty)
        let warmBounded = (phase != .warmIdle) || (engineOpen && preRollLimitActive && bufferedSamples != .unbounded)
        let captureClean = (phase != .capturing) || (engineOpen && pendingRetirements == 0 && !preRollLimitActive)
        let drainClean = (phase != .draining) || (!engineOpen && !observerAttached && pendingRetirements > 0)
        return idleClosed && warmBounded && captureClean && drainClean && (0...2).contains(pendingRetirements)
    }

    @discardableResult
    public mutating func apply(_ event: Event, recordTrace: Bool = false) -> Phase {
        switch event {
        case .startCapture:
            guard phase == .idle, pendingRetirements == 0 else { break }
            phase = .capturing
            engineOpen = true
            observerAttached = true
            bufferedSamples = .empty
            preRollLimitActive = false

        case .startFailedRollback:
            guard phase == .capturing, pendingRetirements < 2 else { break }
            phase = .draining
            engineOpen = false
            observerAttached = false
            pendingRetirements += 1
            bufferedSamples = .empty
            preRollLimitActive = false

        case .appendSamples:
            if phase == .capturing {
                bufferedSamples = .unbounded
            } else if phase == .warmIdle {
                bufferedSamples = .bounded
            }

        case .enableWarmIdleLimit:
            guard phase == .capturing || phase == .warmIdle else { break }
            phase = .warmIdle
            preRollLimitActive = true
            bufferedSamples = (bufferedSamples == .empty) ? .empty : .bounded

        case .promoteWarmToCapture:
            guard phase == .warmIdle, pendingRetirements == 0 else { break }
            phase = .capturing
            preRollLimitActive = false
            bufferedSamples = .empty

        case .discardBufferedSamples:
            guard phase == .capturing || phase == .warmIdle else { break }
            bufferedSamples = .empty

        case .stopOrCancelToDrain:
            guard (phase == .capturing || phase == .warmIdle), pendingRetirements < 2 else { break }
            phase = .draining
            engineOpen = false
            observerAttached = false
            pendingRetirements += 1
            bufferedSamples = .empty
            preRollLimitActive = false

        case .completeOneRetirement:
            guard pendingRetirements > 0 else { break }
            let wasLast = (pendingRetirements == 1)
            pendingRetirements -= 1
            if phase == .draining && wasLast {
                phase = .idle
            }
        }

        if recordTrace {
            trace.append(currentObservation())
        }
        return phase
    }
}

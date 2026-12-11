import Foundation

/// Explicit value-type state machine aligned 1-for-1 with `Specs/KeyboardInteraction.tla`.
/// Guarantees App Review 4.4.1 (no mic/capture without Full Access), slide-to-menu mic safety,
/// memory ceiling enforcement, and Zero-Vanishing-Text ordering.
public struct KeyboardInteractionMachine: Sendable, Equatable {
    public enum State: String, Sendable, Equatable {
        case idle
        case touchDown
        case styleMenu
        case fullAccessHint
        case startingCapture
        case recordingInKeyboard
        case recordingWarmHost
        case transcribing
        case undoReady
    }

    public enum Event: Sendable, Equatable {
        case updateEnv(hasFullAccess: Bool, availableMemOK: Bool, warmHostActive: Bool)
        case hexTouchDown
        case hexSlidePastThreshold
        case closeStyleMenu
        case hexHoldFired
        case hexTapReleased
        case firstAudioChunkArrived
        case stopDictation
        case cancel
        case transcriptionSucceeded(persistedBeforeInsert: Bool)
        case transcriptionFailed
        case clearUndoOrDismissHint
    }

    public struct TraceObservation: Encodable, Sendable, Equatable {
        public let state: String
        public let hasFullAccess: Bool
        public let availableMemOK: Bool
        public let warmHostActive: Bool
        public let micOpen: Bool
        public let persistedBeforeInsert: Bool
    }

    public private(set) var state: State = .idle
    public private(set) var hasFullAccess: Bool
    public private(set) var availableMemOK: Bool
    public private(set) var warmHostActive: Bool
    public private(set) var micOpen: Bool = false
    public private(set) var persistedBeforeInsert: Bool = false
    public private(set) var trace: [TraceObservation] = []

    public init(
        hasFullAccess: Bool = false,
        availableMemOK: Bool = true,
        warmHostActive: Bool = false,
        recordTrace: Bool = false
    ) {
        self.hasFullAccess = hasFullAccess
        self.availableMemOK = availableMemOK
        self.warmHostActive = warmHostActive
        if recordTrace {
            trace.append(currentObservation())
        }
    }

    public var currentObservationValue: TraceObservation {
        currentObservation()
    }

    private func currentObservation() -> TraceObservation {
        TraceObservation(
            state: state.rawValue,
            hasFullAccess: hasFullAccess,
            availableMemOK: availableMemOK,
            warmHostActive: warmHostActive,
            micOpen: micOpen,
            persistedBeforeInsert: persistedBeforeInsert
        )
    }

    public var holdsAllInvariants: Bool {
        let fullAccessGate = hasFullAccess || !([State.startingCapture, .recordingInKeyboard, .recordingWarmHost, .transcribing].contains(state))
        let slideNeverOpensMic = !([State.touchDown, .styleMenu, .fullAccessHint, .idle, .transcribing, .undoReady].contains(state)) || !micOpen
        let zeroVanishingOrder = (state != .undoReady) || persistedBeforeInsert
        return fullAccessGate && slideNeverOpensMic && zeroVanishingOrder
    }

    @discardableResult
    public mutating func apply(_ event: Event, recordTrace: Bool = false) -> State {
        switch event {
        case let .updateEnv(fullAccess, memOK, warmHost):
            if state == .idle || state == .fullAccessHint {
                hasFullAccess = fullAccess
                availableMemOK = memOK
                warmHostActive = warmHost
            }

        case .hexTouchDown:
            if state == .idle || state == .undoReady {
                state = .touchDown
                micOpen = false
                persistedBeforeInsert = false
            }

        case .hexSlidePastThreshold:
            if state == .touchDown {
                state = hasFullAccess ? .styleMenu : .fullAccessHint
                micOpen = false
            }

        case .closeStyleMenu:
            if state == .styleMenu {
                state = .idle
                micOpen = false
            }

        case .hexHoldFired, .hexTapReleased:
            guard state == .touchDown else { break }
            if !hasFullAccess {
                state = .fullAccessHint
                micOpen = false
            } else if warmHostActive {
                state = .recordingWarmHost
                micOpen = true
            } else if availableMemOK {
                state = .startingCapture
                micOpen = false
            } else {
                state = .idle
                micOpen = false
            }

        case .firstAudioChunkArrived:
            if state == .startingCapture {
                state = .recordingInKeyboard
                micOpen = true
            }

        case .stopDictation:
            if state == .recordingInKeyboard || state == .recordingWarmHost {
                state = .transcribing
                micOpen = false
                persistedBeforeInsert = false
            }

        case .cancel:
            if [.touchDown, .startingCapture, .recordingInKeyboard, .recordingWarmHost, .styleMenu, .fullAccessHint].contains(state) {
                state = .idle
                micOpen = false
            }

        case let .transcriptionSucceeded(persisted):
            if state == .transcribing && persisted {
                state = .undoReady
                micOpen = false
                persistedBeforeInsert = true
            } else if state == .transcribing {
                state = .idle
                micOpen = false
            }

        case .transcriptionFailed:
            if state == .transcribing {
                state = .idle
                micOpen = false
            }

        case .clearUndoOrDismissHint:
            if state == .undoReady || state == .fullAccessHint {
                state = .idle
                micOpen = false
            }
        }

        if recordTrace {
            trace.append(currentObservation())
        }
        return state
    }
}

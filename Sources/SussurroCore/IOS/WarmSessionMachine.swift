import Foundation

/// Explicit state machine aligned 1-for-1 with `Specs/WarmSession.tla`.
/// Proves AirPods safety (`state == .off => !audioEngineOpen` and no warm mic without authorization).
public struct WarmSessionMachine: Sendable, Equatable {
    public enum State: String, Sendable, Equatable {
        case off
        case warmIdle
        case warmRecording
        case warmTranscribing
    }

    public enum Event: Sendable, Equatable {
        case updateMicAuthorization(Bool)
        case enableWarm
        case disableOrExpireWarm
        case keyboardStart
        case keyboardStop
        case keyboardCancel
        case finishTranscribe(stayWarm: Bool)
    }

    public struct TraceObservation: Encodable, Sendable, Equatable {
        public let state: String
        public let micAuthorized: Bool
        public let audioEngineOpen: Bool
    }

    public private(set) var state: State = .off
    public private(set) var micAuthorized: Bool
    public private(set) var audioEngineOpen: Bool = false
    public private(set) var trace: [TraceObservation] = []

    public init(micAuthorized: Bool = false, recordTrace: Bool = false) {
        self.micAuthorized = micAuthorized
        if recordTrace {
            trace.append(currentObservation())
        }
    }

    private func currentObservation() -> TraceObservation {
        TraceObservation(
            state: state.rawValue,
            micAuthorized: micAuthorized,
            audioEngineOpen: audioEngineOpen
        )
    }

    public var holdsAllInvariants: Bool {
        let engineClosedWhenOff = (state != .off) || !audioEngineOpen
        let noUnauthorizedWarm = micAuthorized || (state == .off && !audioEngineOpen)
        return engineClosedWhenOff && noUnauthorizedWarm
    }

    @discardableResult
    public mutating func apply(_ event: Event, recordTrace: Bool = false) -> State {
        switch event {
        case let .updateMicAuthorization(authorized):
            micAuthorized = authorized
            if !authorized {
                state = .off
                audioEngineOpen = false
            }

        case .enableWarm:
            if state == .off && micAuthorized {
                state = .warmIdle
                audioEngineOpen = true
            }

        case .disableOrExpireWarm:
            if state == .warmIdle || state == .warmRecording {
                state = .off
                audioEngineOpen = false
            }

        case .keyboardStart:
            if state == .warmIdle && micAuthorized {
                state = .warmRecording
                audioEngineOpen = true
            }

        case .keyboardStop:
            if state == .warmRecording {
                state = .warmTranscribing
                audioEngineOpen = false
            }

        case .keyboardCancel:
            if state == .warmRecording && micAuthorized {
                state = .warmIdle
                audioEngineOpen = true
            }

        case let .finishTranscribe(stayWarm):
            if state == .warmTranscribing {
                if stayWarm && micAuthorized {
                    state = .warmIdle
                    audioEngineOpen = true
                } else {
                    state = .off
                    audioEngineOpen = false
                }
            }
        }

        if recordTrace {
            trace.append(currentObservation())
        }
        return state
    }
}

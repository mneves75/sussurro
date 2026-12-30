import Foundation

/// Pure, deterministic lifecycle reducer matching `Specs/DictationLifecycle.tla`.
/// Isolates every concurrent state transition and invariant from AppKit/AVFoundation side effects.
public struct DictationLifecycleMachine: Sendable {
    public enum PhaseKind: String, Equatable, Sendable {
        case idle
        case recording
        case transcribing
        case polishing
        case result
        case error

        public var isBusy: Bool {
            switch self {
            case .recording, .transcribing, .polishing: true
            case .idle, .result, .error: false
            }
        }
    }

    public enum EngineLoadState: String, Equatable, Sendable {
        case unloaded
        case loading
        case ready
    }

    public struct State: Equatable, Sendable {
        public var phase: PhaseKind = .idle
        public var micTestActive: Bool = false
        public var captureActive: Bool = false
        public var engineState: EngineLoadState = .unloaded
        public var pendingReload: Bool = false
        public var generation: UInt64 = 0
        public var historyPersisted: Bool = false
        public var pasted: Bool = false
        public var livePreviewInFlight: Bool = false

        public init() {}

        public struct TLCSnapshot: Codable, Sendable {
            public let phase: String
            public let micTestActive: Bool
            public let captureActive: Bool
            public let engineState: String
            public let pendingReload: Bool
            public let generation: UInt64
            public let historyPersisted: Bool
            public let pasted: Bool
            public let livePreviewInFlight: Bool
        }

        public var tlcSnapshot: TLCSnapshot {
            TLCSnapshot(
                phase: phase.rawValue,
                micTestActive: micTestActive,
                captureActive: captureActive,
                engineState: engineState.rawValue,
                pendingReload: pendingReload,
                generation: generation,
                historyPersisted: historyPersisted,
                pasted: pasted,
                livePreviewInFlight: livePreviewInFlight
            )
        }
    }

    public struct TraceStep: Sendable, Codable {
        public let action: String?
        public let state: State.TLCSnapshot

        public init(action: String?, state: State.TLCSnapshot) {
            self.action = action
            self.state = state
        }
    }

    public enum Event: Equatable, Sendable {
        case startRecording
        case stopRecordingSilent
        case stopRecordingSpeech
        case cancelRecording
        case cancelTranscription
        case startFileTranscribe
        case launchLivePreview
        case finishLivePreview(generation: UInt64)
        case finishTranscribeToPolish(generation: UInt64)
        case finishTranscribeDirect(generation: UInt64)
        case finishHistoryOnly(generation: UInt64)
        case finishTranscribeError(generation: UInt64)
        case finishPolish(generation: UInt64)
        case startMicTest
        case stopMicTest
        case requestEngineReload
        case completeEngineReload
        case runDeferredReload
        case dismissHUD
    }

    public enum Effect: Equatable, Sendable {
        case cancelReloadTask
        case cancelLivePreviewAndKeepWarm
        case startCapture
        case stopCapture
        case cancelCapture
        case cancelTranscription
        case runLivePreview(generation: UInt64)
        case runTranscription(generation: UInt64)
        case runPolish(generation: UInt64)
        case persistHistoryAndPaste(generation: UInt64)
        case reloadEngine
        case scheduleHUDDismiss
    }

    public private(set) var state = State()

    public init() {}

    public mutating func send(_ event: Event) -> [Effect] {
        switch event {
        case .startRecording:
            guard !state.phase.isBusy else { return [] }
            var effects: [Effect] = []
            if state.micTestActive {
                state.micTestActive = false
                state.captureActive = false
                effects.append(.stopCapture)
            }
            if state.engineState == .loading {
                state.engineState = .unloaded
                effects.append(.cancelReloadTask)
            }
            state.phase = .recording
            state.captureActive = true
            state.generation &+= 1
            state.historyPersisted = false
            state.pasted = false
            state.livePreviewInFlight = false
            effects.append(.startCapture)
            return effects

        case .stopRecordingSilent:
            guard state.phase == .recording else { return [] }
            state.phase = .idle
            state.captureActive = false
            state.livePreviewInFlight = false
            return [.cancelLivePreviewAndKeepWarm, .stopCapture]

        case .stopRecordingSpeech:
            guard state.phase == .recording else { return [] }
            state.phase = .transcribing
            state.captureActive = false
            state.livePreviewInFlight = false
            return [.cancelLivePreviewAndKeepWarm, .stopCapture, .runTranscription(generation: state.generation)]

        case .cancelRecording:
            guard state.phase == .recording else { return [] }
            state.phase = .idle
            state.captureActive = false
            state.livePreviewInFlight = false
            state.generation &+= 1
            return [.cancelLivePreviewAndKeepWarm, .cancelCapture]

        case .cancelTranscription:
            guard state.phase == .transcribing || state.phase == .polishing else { return [] }
            state.phase = .idle
            state.generation &+= 1
            return [.cancelTranscription]

        case .startFileTranscribe:
            guard !state.phase.isBusy, !state.micTestActive else { return [] }
            var effects: [Effect] = []
            if state.engineState == .loading {
                state.engineState = .unloaded
                effects.append(.cancelReloadTask)
            }
            state.phase = .transcribing
            state.generation &+= 1
            state.historyPersisted = false
            state.pasted = false
            state.livePreviewInFlight = false
            effects.append(.runTranscription(generation: state.generation))
            return effects

        case .launchLivePreview:
            guard state.phase == .recording, !state.livePreviewInFlight else { return [] }
            state.livePreviewInFlight = true
            return [.runLivePreview(generation: state.generation)]

        case let .finishLivePreview(gen):
            guard gen == state.generation, state.livePreviewInFlight else { return [] }
            state.livePreviewInFlight = false
            return []

        case let .finishTranscribeToPolish(gen):
            guard gen == state.generation, state.phase == .transcribing else { return [] }
            state.phase = .polishing
            return [.runPolish(generation: gen)]

        case let .finishTranscribeDirect(gen):
            guard gen == state.generation, state.phase == .transcribing else { return [] }
            state.phase = .result
            state.historyPersisted = true
            state.pasted = true
            return [.persistHistoryAndPaste(generation: gen), .scheduleHUDDismiss]

        case let .finishHistoryOnly(gen):
            guard gen == state.generation, state.phase == .transcribing || state.phase == .polishing else { return [] }
            state.phase = .result
            state.historyPersisted = true
            state.pasted = false
            return [.scheduleHUDDismiss]

        case let .finishTranscribeError(gen):
            guard gen == state.generation, state.phase == .transcribing || state.phase == .polishing else { return [] }
            state.phase = .error
            return [.scheduleHUDDismiss]

        case let .finishPolish(gen):
            guard gen == state.generation, state.phase == .polishing else { return [] }
            state.phase = .result
            state.historyPersisted = true
            state.pasted = true
            return [.persistHistoryAndPaste(generation: gen), .scheduleHUDDismiss]

        case .startMicTest:
            guard !state.phase.isBusy, !state.micTestActive else { return [] }
            state.micTestActive = true
            state.captureActive = true
            return [.startCapture]

        case .stopMicTest:
            guard state.micTestActive else { return [] }
            state.micTestActive = false
            state.captureActive = false
            return [.cancelCapture]

        case .requestEngineReload:
            if state.phase.isBusy {
                state.pendingReload = true
                return []
            }
            state.engineState = .loading
            state.pendingReload = false
            return [.reloadEngine]

        case .completeEngineReload:
            guard state.engineState == .loading, !state.phase.isBusy else { return [] }
            state.engineState = .ready
            return []

        case .runDeferredReload:
            return deferredReloadEffectsIfReady()

        case .dismissHUD:
            guard state.phase == .result || state.phase == .error else { return [] }
            state.phase = .idle
            state.historyPersisted = false
            state.pasted = false
            return []
        }
    }

    /// Runtime invariant check matching `Specs/DictationLifecycle.cfg`.
    public func checkInvariants() -> Bool {
        let captureOK = !state.captureActive || state.phase == .recording || state.micTestActive
        let micMutexOK = !(state.micTestActive && state.phase.isBusy)
        let loadSafeOK = state.engineState != .loading || (state.phase != .transcribing && state.phase != .polishing)
        let zeroVanishingOK = !state.pasted || state.historyPersisted
        return captureOK && micMutexOK && loadSafeOK && zeroVanishingOK
    }

    private mutating func deferredReloadEffectsIfReady() -> [Effect] {
        guard state.pendingReload, !state.phase.isBusy else { return [] }
        state.pendingReload = false
        state.engineState = .loading
        return [.reloadEngine]
    }
}

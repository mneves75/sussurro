import Foundation

/// Explicit lifecycle state machine guarding model archive download, verification,
/// extraction, optional compilation, atomic publish, removal, and read-only overrides.
/// Aligned 1:1 with `Specs/ModelInstallLifecycle.tla`.
public struct ModelInstallLifecycleMachine: Equatable, Sendable {
    public enum Phase: String, Codable, Equatable, Sendable {
        case idle
        case downloading
        case verifying
        case unpacking
        case compiling
        case publishing
        case removing
    }

    public struct TraceObservation: Encodable, Equatable, Sendable {
        public let phase: String
        public let activeOp: Int
        public let overrideReadOnly: Bool
        public let dictationActive: Bool
        public let verified: Bool
        public let markerWritten: Bool
    }

    public struct TraceStep: Encodable, Equatable, Sendable {
        public let action: String?
        public let state: TraceObservation
    }

    public enum Event: Equatable, Sendable {
        case beginDownload(op: Int)
        case beginLocalVerify(op: Int)
        case startVerify
        case markVerifiedAndUnpack
        case startCompile
        case startPublish
        case writeMarker
        case beginRemoval(op: Int)
        case finish
        case setOverrideReadOnly(Bool)
        case setDictationActive(Bool)
    }

    public private(set) var phase: Phase
    public private(set) var activeOp: Int
    public private(set) var overrideReadOnly: Bool
    public private(set) var dictationActive: Bool
    public private(set) var verified: Bool
    public private(set) var markerWritten: Bool
    public private(set) var trace: [TraceStep] = []

    public init(
        phase: Phase = .idle,
        activeOp: Int = 0,
        overrideReadOnly: Bool = false,
        dictationActive: Bool = false,
        verified: Bool = false,
        markerWritten: Bool = false,
        recordTrace: Bool = false
    ) {
        self.phase = phase
        self.activeOp = activeOp
        self.overrideReadOnly = overrideReadOnly
        self.dictationActive = dictationActive
        self.verified = verified
        self.markerWritten = markerWritten
        if recordTrace {
            trace.append(TraceStep(action: nil, state: observation))
        }
    }

    public var observation: TraceObservation {
        TraceObservation(
            phase: phase.rawValue,
            activeOp: activeOp,
            overrideReadOnly: overrideReadOnly,
            dictationActive: dictationActive,
            verified: verified,
            markerWritten: markerWritten
        )
    }

    public var holdsAllInvariants: Bool {
        let overrideSafe = !overrideReadOnly || phase == .idle
        let removalSafe = !dictationActive || phase != .removing
        let opMatches = (phase == .idle) == (activeOp == 0)
        let markerSafe = !markerWritten || verified
        let opBounds = (0...2).contains(activeOp)
        return overrideSafe && removalSafe && opMatches && markerSafe && opBounds
    }

    @discardableResult
    public mutating func apply(_ event: Event, recordTrace: Bool = false) -> Bool {
        let actionName: String
        switch event {
        case let .beginDownload(op):
            guard phase == .idle, !overrideReadOnly, op == 1 || op == 2 else { return false }
            phase = .downloading
            activeOp = op
            verified = false
            markerWritten = false
            actionName = "BeginDownload"
        case let .beginLocalVerify(op):
            guard phase == .idle, !overrideReadOnly, op == 1 || op == 2 else { return false }
            phase = .verifying
            activeOp = op
            verified = false
            markerWritten = false
            actionName = "BeginLocalVerify"
        case .startVerify:
            guard phase == .downloading else { return false }
            phase = .verifying
            actionName = "StartVerify"
        case .markVerifiedAndUnpack:
            guard phase == .verifying else { return false }
            verified = true
            phase = .unpacking
            actionName = "MarkVerifiedAndUnpack"
        case .startCompile:
            guard phase == .unpacking, verified else { return false }
            phase = .compiling
            actionName = "StartCompile"
        case .startPublish:
            guard phase == .unpacking || phase == .compiling, verified else { return false }
            phase = .publishing
            actionName = "StartPublish"
        case .writeMarker:
            guard phase == .publishing, verified else { return false }
            markerWritten = true
            actionName = "WriteMarker"
        case let .beginRemoval(op):
            guard phase == .idle, !overrideReadOnly, !dictationActive, op == 1 || op == 2 else { return false }
            phase = .removing
            activeOp = op
            verified = false
            markerWritten = false
            actionName = "BeginRemoval"
        case .finish:
            guard phase != .idle else { return false }
            phase = .idle
            activeOp = 0
            verified = false
            markerWritten = false
            actionName = "Finish"
        case let .setOverrideReadOnly(value):
            guard phase == .idle else { return false }
            overrideReadOnly = value
            actionName = "SetOverrideReadOnly"
        case let .setDictationActive(value):
            guard !value || phase != .removing else { return false }
            dictationActive = value
            actionName = "SetDictationActive"
        }
        if recordTrace {
            trace.append(TraceStep(action: actionName, state: observation))
        }
        return true
    }
}

import Foundation

/// Explicit value-type state machine aligned 1-for-1 with `Specs/PasteDelivery.tla`.
/// Proves zero double-paste, Secure Input exclusion, auto-submit focus/receipt gating,
/// and clean clipboard restoration per pasteboard slot.
public struct PasteDeliveryMachine: Sendable, Equatable {
    public enum Phase: String, Sendable, Equatable {
        case idle
        case copiedOnly
        case copiedSecureInput
        case copiedFocusChanged
        case copiedNoAccessibility
        case copiedNotEditable
        case directAXDone
        case pastedWaitingRead
        case readGrace
        case restored
        case abortedModified
        case failed
    }

    public enum Event: Sendable, Equatable {
        case copyOnly
        case copySecureInput
        case copyFocusChanged
        case copyNoAccessibility
        case copyNotEditable
        case directAXInsert(autoSubmit: Bool)
        case postClipboardPaste
        case postClipboardPasteFailed
        case receiveReadReceipt
        case focusLostDuringGrace
        case secureInputDuringGrace
        case autoSubmitAfterGrace
        case restoreClipboard
        case abortRestoreModified
        case resetSlot
    }

    public struct TraceObservation: Encodable, Sendable, Equatable {
        public let phase: String
        public let cmdVPosted: Bool
        public let directAXSucceeded: Bool
        public let readReceipt: Bool
        public let autoSubmitFired: Bool
        public let clipboardRestored: Bool
        public let clipboardDirty: Bool
        public let focusMatches: Bool
        public let changeCountMatches: Bool
        public let secureInput: Bool
    }

    public private(set) var phase: Phase = .idle
    public private(set) var cmdVPosted = false
    public private(set) var directAXSucceeded = false
    public private(set) var readReceipt = false
    public private(set) var autoSubmitFired = false
    public private(set) var clipboardRestored = false
    public private(set) var clipboardDirty = false
    public private(set) var focusMatches = true
    public private(set) var changeCountMatches = true
    public private(set) var secureInput = false
    public private(set) var trace: [TraceObservation] = []

    public init(recordTrace: Bool = false) {
        if recordTrace {
            trace.append(currentObservation())
        }
    }

    private func currentObservation() -> TraceObservation {
        TraceObservation(
            phase: phase.rawValue,
            cmdVPosted: cmdVPosted,
            directAXSucceeded: directAXSucceeded,
            readReceipt: readReceipt,
            autoSubmitFired: autoSubmitFired,
            clipboardRestored: clipboardRestored,
            clipboardDirty: clipboardDirty,
            focusMatches: focusMatches,
            changeCountMatches: changeCountMatches,
            secureInput: secureInput
        )
    }

    public var holdsAllInvariants: Bool {
        let noDoublePaste = !(directAXSucceeded && cmdVPosted)
        let graceOrPostClipboard = (phase == .readGrace || phase == .restored || phase == .abortedModified)
        let secureGuard = !secureInput || ((!cmdVPosted || graceOrPostClipboard) && !autoSubmitFired)
        let submitGuard = !autoSubmitFired || ((directAXSucceeded || readReceipt) && focusMatches && !secureInput)
        let restoreGuard = !clipboardRestored || changeCountMatches
        let terminalClean = (phase != .restored) || !clipboardDirty
        return noDoublePaste && secureGuard && submitGuard && restoreGuard && terminalClean
    }

    @discardableResult
    public mutating func apply(_ event: Event, recordTrace: Bool = false) -> Phase {
        switch event {
        case .copyOnly:
            guard phase == .idle else { break }
            phase = .copiedOnly

        case .copySecureInput:
            guard phase == .idle else { break }
            phase = .copiedSecureInput
            secureInput = true

        case .copyFocusChanged:
            guard phase == .idle else { break }
            phase = .copiedFocusChanged
            focusMatches = false

        case .copyNoAccessibility:
            guard phase == .idle else { break }
            phase = .copiedNoAccessibility

        case .copyNotEditable:
            guard phase == .idle else { break }
            phase = .copiedNotEditable

        case let .directAXInsert(autoSubmit):
            guard phase == .idle, !secureInput, focusMatches else { break }
            phase = .directAXDone
            directAXSucceeded = true
            autoSubmitFired = autoSubmit

        case .postClipboardPaste:
            guard phase == .idle, !secureInput, focusMatches else { break }
            phase = .pastedWaitingRead
            cmdVPosted = true
            clipboardDirty = true
            changeCountMatches = true

        case .postClipboardPasteFailed:
            guard phase == .idle, !secureInput else { break }
            phase = .failed

        case .receiveReadReceipt:
            guard phase == .pastedWaitingRead else { break }
            phase = .readGrace
            readReceipt = true

        case .focusLostDuringGrace:
            guard phase == .readGrace, !autoSubmitFired else { break }
            focusMatches = false

        case .secureInputDuringGrace:
            guard phase == .readGrace, !autoSubmitFired else { break }
            secureInput = true

        case .autoSubmitAfterGrace:
            guard phase == .readGrace, !autoSubmitFired, !secureInput, focusMatches, readReceipt else { break }
            autoSubmitFired = true

        case .restoreClipboard:
            guard (phase == .pastedWaitingRead || phase == .readGrace), changeCountMatches else { break }
            phase = .restored
            clipboardRestored = true
            clipboardDirty = false

        case .abortRestoreModified:
            guard phase == .pastedWaitingRead || phase == .readGrace else { break }
            phase = .abortedModified
            changeCountMatches = false
            clipboardRestored = false
            clipboardDirty = false

        case .resetSlot:
            guard phase != .idle else { break }
            phase = .idle
            cmdVPosted = false
            directAXSucceeded = false
            readReceipt = false
            autoSubmitFired = false
            clipboardRestored = false
            clipboardDirty = false
            focusMatches = true
            changeCountMatches = true
            secureInput = false
        }

        if recordTrace {
            trace.append(currentObservation())
        }
        return phase
    }
}

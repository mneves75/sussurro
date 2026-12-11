#if os(macOS)
import ApplicationServices
import Carbon.HIToolbox
#endif
import Foundation

public enum PTTAction: Equatable, Sendable {
    case none
    case startPTT
    case stopPTT
    case cancelPTT
    case startHandsFree
    case stopHandsFree
}

/// Pure, deterministic state machine for modifier Push-to-Talk & double-tap hands-free toggling.
public struct PTTStateMachine: Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case pressing(start: TimeInterval)
        case chordedHold
        case awaitingSecondTap(releasedAt: TimeInterval)
        case handsFreeActive
        case handsFreeStoppingPress(chorded: Bool)
    }

    public var phase: Phase = .idle
    public var holdThresholdSeconds: TimeInterval = 0.28
    public var doubleTapWindowSeconds: TimeInterval = 0.36
    public var doubleTapEnabled: Bool = true

    public init(
        holdThresholdSeconds: TimeInterval = 0.28,
        doubleTapWindowSeconds: TimeInterval = 0.36,
        doubleTapEnabled: Bool = true
    ) {
        self.holdThresholdSeconds = holdThresholdSeconds
        self.doubleTapWindowSeconds = doubleTapWindowSeconds
        self.doubleTapEnabled = doubleTapEnabled
    }

    public mutating func handleModifierDown(at timestamp: TimeInterval) -> PTTAction {
        switch phase {
        case .idle:
            phase = .pressing(start: timestamp)
            return .startPTT

        case let .awaitingSecondTap(releasedAt):
            if doubleTapEnabled, timestamp - releasedAt <= doubleTapWindowSeconds {
                phase = .handsFreeActive
                return .startHandsFree
            }
            phase = .pressing(start: timestamp)
            return .startPTT

        case .handsFreeActive:
            phase = .handsFreeStoppingPress(chorded: false)
            return .none

        case .pressing, .chordedHold, .handsFreeStoppingPress:
            return .none
        }
    }

    public mutating func handleModifierUp(at timestamp: TimeInterval) -> PTTAction {
        switch phase {
        case let .pressing(start):
            let elapsed = timestamp - start
            if elapsed >= holdThresholdSeconds {
                phase = .idle
                return .stopPTT
            }
            if doubleTapEnabled {
                phase = .awaitingSecondTap(releasedAt: timestamp)
            } else {
                phase = .idle
            }
            return .cancelPTT

        case .chordedHold:
            phase = .idle
            return .none

        case let .handsFreeStoppingPress(chorded):
            if chorded {
                phase = .handsFreeActive
                return .none
            }
            phase = .idle
            return .stopHandsFree

        case .idle, .awaitingSecondTap, .handsFreeActive:
            return .none
        }
    }

    public mutating func handleOtherKeyDown() -> PTTAction {
        switch phase {
        case .pressing:
            phase = .chordedHold
            return .cancelPTT

        case .awaitingSecondTap:
            phase = .idle
            return .none

        case .handsFreeStoppingPress:
            phase = .handsFreeStoppingPress(chorded: true)
            return .none

        case .idle, .chordedHold, .handsFreeActive:
            return .none
        }
    }

    public mutating func reset() {
        phase = .idle
    }
}

#if os(macOS)
@MainActor
public final class ModifierPTTMonitor {
    // IOLLEvent.h device-dependent modifier masks prevent stuck state when left/right modifiers overlap.
    private static let rightOptionMask: UInt64 = 0x0000_0040  // NX_DEVICERALTKEYMASK
    private static let rightCommandMask: UInt64 = 0x0000_0010 // NX_DEVICERCMDKEYMASK
    private static let rightControlMask: UInt64 = 0x0000_2000 // NX_DEVICERCTLKEYMASK

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var targetKey: ModifierPTTKey = .rightOption
    private var stateMachine = PTTStateMachine()
    private var isModifierPressed = false
    private var escapeCancelsRecording = true
    private var onAction: ((PTTAction) -> Void)?
    private var onEscapeCancel: (() -> Void)?

    public init() {}

    isolated deinit {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CFMachPortInvalidate(tap)
        }
    }

    public var isActive: Bool { eventTap != nil }

    public func configure(
        key: ModifierPTTKey,
        doubleTapHandsFree: Bool,
        escapeCancelsRecording: Bool = true,
        onEscapeCancel: (() -> Void)? = nil,
        onAction: @escaping (PTTAction) -> Void
    ) {
        stop()
        self.targetKey = key
        self.stateMachine = PTTStateMachine(doubleTapEnabled: doubleTapHandsFree)
        self.isModifierPressed = false
        self.escapeCancelsRecording = escapeCancelsRecording
        self.onEscapeCancel = onEscapeCancel
        self.onAction = onAction

        guard (key != .disabled || (escapeCancelsRecording && onEscapeCancel != nil)), AXIsProcessTrusted() else { return }

        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                MainActor.assumeIsolated {
                    let monitor = Unmanaged<ModifierPTTMonitor>.fromOpaque(refcon).takeUnretainedValue()
                    monitor.handleEvent(type: type, event: event)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: selfPtr
        ) else {
            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    public func resetState() {
        stateMachine.reset()
        isModifierPressed = false
    }

    public func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CFMachPortInvalidate(tap)
        }
        eventTap = nil
        runLoopSource = nil
        onAction = nil
        onEscapeCancel = nil
        isModifierPressed = false
        stateMachine.reset()
    }

    private func handleEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            isModifierPressed = false
            stateMachine.reset()
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if type == .keyDown {
            // Ignore synthetic ⌘V / Return emitted by TextInjector so rapid dictation doesn't self-cancel.
            if event.getIntegerValueField(.eventSourceUserData) == TextInjector.syntheticEventUserData {
                return
            }
            if escapeCancelsRecording,
               Int(event.getIntegerValueField(.keyboardEventKeycode)) == kVK_Escape {
                let modifierFlags = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
                if modifierFlags.isEmpty {
                    stateMachine.reset()
                    isModifierPressed = false
                    onEscapeCancel?()
                    return
                }
            }
            let action = stateMachine.handleOtherKeyDown()
            if action != .none {
                onAction?(action)
            }
            return
        }

        guard type == .flagsChanged else { return }
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        guard Self.matchesTargetKey(key: targetKey, keyCode: keyCode) else {
            if isModifierPressed {
                let action = stateMachine.handleOtherKeyDown()
                if action != .none { onAction?(action) }
            }
            return
        }

        let nowPressed = Self.isKeyDown(key: targetKey, flags: flags)
        guard nowPressed != isModifierPressed else { return }
        isModifierPressed = nowPressed

        let action = nowPressed
            ? stateMachine.handleModifierDown(at: now)
            : stateMachine.handleModifierUp(at: now)

        if action != .none {
            onAction?(action)
        }
    }

    private static func matchesTargetKey(key: ModifierPTTKey, keyCode: Int) -> Bool {
        switch key {
        case .rightOption: keyCode == kVK_RightOption
        case .fnGlobe: keyCode == kVK_Function
        case .rightCommand: keyCode == kVK_RightCommand
        case .rightControl: keyCode == kVK_RightControl
        case .disabled: false
        }
    }

    private static func isKeyDown(key: ModifierPTTKey, flags: CGEventFlags) -> Bool {
        switch key {
        case .rightOption: (flags.rawValue & rightOptionMask) != 0
        case .fnGlobe: flags.contains(.maskSecondaryFn)
        case .rightCommand: (flags.rawValue & rightCommandMask) != 0
        case .rightControl: (flags.rawValue & rightControlMask) != 0
        case .disabled: false
        }
    }
}
#endif

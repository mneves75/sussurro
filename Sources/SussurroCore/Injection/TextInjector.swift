#if os(macOS)
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

public enum TextInjector {
    public static let syntheticEventUserData: Int64 = 0x5355_5352_5041_5354

    /// Pending clipboard work is scoped per pasteboard: an injection into one pasteboard must never
    /// cancel the restore/submit task of another (concurrent previews, tests, second dictation).
    private struct PasteboardSlot {
        var restore: Task<Void, Never>?
        var verify: Task<Void, Never>?
        var snapshot: ClipboardSnapshot?
        var transientChangeCount: Int?
        var deliveryMachine = PasteDeliveryMachine()
    }

    @MainActor private static var slots: [String: PasteboardSlot] = [:]

    @MainActor
    public static func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    @MainActor
    public static func requestAccessibilityPrompt() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: kCFBooleanTrue!] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    @MainActor
    public static func isSecureInputActive() -> Bool {
        IsSecureEventInputEnabled()
    }

    /// Normalizes line breaks for terminal emulators/TUIs when configured so bullet lists do not prematurely trigger Return.
    public static func preparePayloadText(_ text: String, singleLineForTerminal: Bool) -> String {
        guard singleLineForTerminal else { return text }
        return text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Inserts text directly via macOS Accessibility (`kAXSelectedTextAttribute`) when safe and verified,
    /// falling back transparently to transient clipboard + layout-resolved ⌘V with automatic clipboard restore.
    @MainActor
    public static func inject(
        _ text: String,
        autoPaste: Bool,
        restoreDelayMs: Int,
        expectedAppPID: pid_t? = nil,
        expectedFocus: DeliveryFocus? = nil,
        terminalSingleLinePaste: Bool = false,
        directAXInsertion: Bool = true,
        autoSubmitKey: AutoSubmitKey = .off,
        pasteboard: NSPasteboard = .general,
        onVerification: (@MainActor @Sendable (PasteVerificationVerdict) -> Void)? = nil
    ) -> PasteOutcome {
        let focus = expectedFocus ?? (autoPaste ? DeliveryFocus.capture(expectedPID: expectedAppPID) : nil)
        return inject(
            text,
            autoPaste: autoPaste,
            restoreDelayMs: restoreDelayMs,
            expectedAppPID: expectedAppPID,
            expectedFocus: focus,
            terminalSingleLinePaste: terminalSingleLinePaste,
            directAXInsertion: directAXInsertion,
            autoSubmitKey: focus?.field == nil ? .off : autoSubmitKey,
            pasteboard: pasteboard,
            onVerification: onVerification,
            isAccessibilityTrusted: { isAccessibilityTrusted() },
            isSecureInputActive: { isSecureInputActive() },
            frontmostPIDProvider: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            assessTarget: { DeliveryTargetAssessment.assessFocusedElement(expectedPID: $0) },
            directInserter: { AccessibilityTextInserter.tryInsert($0, expectedPID: $1, expectedFocus: focus) },
            postPasteEvent: { postCommandV(keyCode: $0) },
            postSubmitEvent: { postAutoSubmit($0) }
        )
    }

    @MainActor
    internal static func inject(
        _ text: String,
        autoPaste: Bool,
        restoreDelayMs: Int,
        expectedAppPID: pid_t? = nil,
        expectedFocus: DeliveryFocus? = nil,
        terminalSingleLinePaste: Bool = false,
        directAXInsertion: Bool = true,
        autoSubmitKey: AutoSubmitKey = .off,
        pasteboard: NSPasteboard = .general,
        onVerification: (@MainActor @Sendable (PasteVerificationVerdict) -> Void)? = nil,
        isAccessibilityTrusted: () -> Bool,
        isSecureInputActive: @escaping @MainActor () -> Bool,
        frontmostPIDProvider: @escaping @MainActor () -> pid_t?,
        focusProvider: @escaping @MainActor (pid_t?) -> DeliveryFocus? = DeliveryFocus.capture,
        assessTarget: (pid_t?) -> DeliveryTargetAssessment,
        directInserter: (String, pid_t?) -> DirectAXInsertionResult,
        postPasteEvent: (CGKeyCode) -> Bool,
        postSubmitEvent: @escaping @MainActor (AutoSubmitKey) -> Bool = { postAutoSubmit($0) },
        postReadGraceOverrideMs: Int? = nil,
        onRestoreCompleted: (@MainActor @Sendable () -> Void)? = nil
    ) -> PasteOutcome {
        guard !text.isEmpty else { return .copiedOnly }
        let payload = preparePayloadText(text, singleLineForTerminal: terminalSingleLinePaste)
        let slotKey = pasteboard.name.rawValue

        @MainActor func finishCopyFallback(_ event: PasteDeliveryMachine.Event, outcome: PasteOutcome) -> PasteOutcome {
            clearPendingTasksAndSnapshot(slotKey)
            var machine = PasteDeliveryMachine()
            machine.apply(event)
            assert(machine.holdsAllInvariants)
            ClipboardManager.writeText(payload, transient: false, to: pasteboard)
            return outcome
        }

        if !autoPaste {
            return finishCopyFallback(.copyOnly, outcome: .copiedOnly)
        }

        let targetPID = expectedAppPID ?? expectedFocus?.pid ?? frontmostPIDProvider()
        @MainActor func stillFocused() -> Bool {
            guard let targetPID, frontmostPIDProvider() == targetPID else { return false }
            return expectedFocus?.matches(focusProvider(targetPID)) ?? true
        }

        if isSecureInputActive() || expectedFocus?.secure == true {
            return finishCopyFallback(.copySecureInput, outcome: .copiedSecureInput)
        }

        if !stillFocused() {
            return finishCopyFallback(.copyFocusChanged, outcome: .copiedFocusChanged)
        }

        guard isAccessibilityTrusted() else {
            return finishCopyFallback(.copyNoAccessibility, outcome: .copiedNoAccessibility)
        }

        let targetAssessment = assessTarget(targetPID)
        if targetAssessment == .editable(role: "AXSecureTextField") {
            return finishCopyFallback(.copySecureInput, outcome: .copiedSecureInput)
        }
        if targetAssessment.isCertainlyNotEditable {
            return finishCopyFallback(.copyNotEditable, outcome: .copiedNotEditableTarget)
        }

        if directAXInsertion && !terminalSingleLinePaste {
            switch directInserter(payload, targetPID) {
            case .inserted(let method):
                slots[slotKey]?.verify?.cancel()
                slots[slotKey]?.verify = nil
                let unchanged = stillFocused() && !isSecureInputActive()
                let canSubmit = autoSubmitKey != .off && unchanged
                let didSubmit = canSubmit ? postSubmitEvent(autoSubmitKey) : false
                var machine = PasteDeliveryMachine()
                machine.apply(.directAXInsert(autoSubmit: didSubmit))
                assert(machine.holdsAllInvariants)
                onVerification?(unchanged ? .confirmed(method: method) : .unknown(reason: "focus_changed"))
                return .insertedDirectly
            case .unverifiableAfterWrite(let reason):
                slots[slotKey]?.verify?.cancel()
                slots[slotKey]?.verify = nil
                var machine = PasteDeliveryMachine()
                machine.apply(.directAXInsert(autoSubmit: false))
                assert(machine.holdsAllInvariants)
                onVerification?(.unknown(reason: reason))
                return .insertedDirectly
            case .ineligible, .failed, .silentDrop:
                break
            }
        }

        let beforeSnapshot = onVerification != nil
            ? PasteVerifier.captureFocusedSnapshot(expectedPID: targetPID, expectedFocus: expectedFocus)
            : nil

        let snapshot: ClipboardSnapshot
        if let activeSnapshot = slots[slotKey]?.snapshot,
           let activeChangeCount = slots[slotKey]?.transientChangeCount,
           pasteboard.changeCount == activeChangeCount {
            // Preserve the user's pre-dictation clipboard if an overlapping paste fires before restore completes.
            slots[slotKey]?.restore?.cancel()
            slots[slotKey]?.verify?.cancel()
            snapshot = activeSnapshot
        } else {
            guard let captured = ClipboardManager.captureSnapshotIfWithinBudget(from: pasteboard) else {
                return .failed(String(localized: "The clipboard exceeds 25 MB. Find your transcript in History."))
            }
            snapshot = captured
        }

        let (writtenChangeCount, receipt) = ClipboardManager.writeTransientTextWithReceipt(
            payload,
            requirePostInjection: true,
            to: pasteboard
        )
        var machine = PasteDeliveryMachine()
        slots[slotKey, default: PasteboardSlot()].snapshot = snapshot
        slots[slotKey, default: PasteboardSlot()].transientChangeCount = writtenChangeCount

        let pasteKeyCode = PasteKeyCodeResolver.currentKeyCode()
        let unchanged = stillFocused()
        guard pasteboard.changeCount == writtenChangeCount else {
            clearPendingTasksAndSnapshot(slotKey)
            return .failed(String(localized: "The clipboard changed before pasting. Find your transcript in History."))
        }
        guard unchanged else {
            return finishCopyFallback(.copyFocusChanged, outcome: .copiedFocusChanged)
        }
        guard !isSecureInputActive() else {
            return finishCopyFallback(.copySecureInput, outcome: .copiedSecureInput)
        }
        receipt.markInjectionStarted()
        guard postPasteEvent(pasteKeyCode) else {
            machine.apply(.postClipboardPasteFailed)
            assert(machine.holdsAllInvariants)
            clearPendingTasksAndSnapshot(slotKey)
            ClipboardManager.writeText(payload, transient: false, to: pasteboard)
            return .failed(String(localized: "Couldn’t send the paste shortcut."))
        }
        machine.apply(.postClipboardPaste)
        assert(machine.holdsAllInvariants)
        slots[slotKey]?.deliveryMachine = machine

        let minRestoreWindowMs = max(120, min(restoreDelayMs, 2_000))
        let maxWaitMs = postReadGraceOverrideMs ?? max(minRestoreWindowMs, 650)
        slots[slotKey]?.restore?.cancel()
        slots[slotKey]?.restore = Task { @MainActor in
            let wasRead = await receipt.waitForFirstRead(timeout: .milliseconds(maxWaitMs))
            guard !Task.isCancelled else { return }
            if wasRead {
                slots[slotKey]?.deliveryMachine.apply(.receiveReadReceipt)
                // Honor the user's configured delay floor even if a background clipboard manager eagerly read `.string`.
                let postReadGraceMs = postReadGraceOverrideMs ?? max(120, min(restoreDelayMs, 500))
                try? await Task.sleep(for: .milliseconds(postReadGraceMs))
                guard !Task.isCancelled else { return }
                // Revalidate focus and Secure Input after the wait: a Cmd-Tab or password prompt must never receive Return.
                let stillOnTarget = stillFocused()
                let secureNow = isSecureInputActive()
                if secureNow {
                    slots[slotKey]?.deliveryMachine.apply(.secureInputDuringGrace)
                }
                if !stillOnTarget {
                    slots[slotKey]?.deliveryMachine.apply(.focusLostDuringGrace)
                } else if !secureNow, autoSubmitKey != .off, pasteboard.changeCount == writtenChangeCount {
                    if postSubmitEvent(autoSubmitKey) {
                        slots[slotKey]?.deliveryMachine.apply(.autoSubmitAfterGrace)
                    }
                }
            }
            if pasteboard.changeCount == writtenChangeCount {
                slots[slotKey]?.deliveryMachine.apply(.restoreClipboard)
                ClipboardManager.restore(snapshot, ifChangeCountMatches: writtenChangeCount, to: pasteboard)
            } else {
                slots[slotKey]?.deliveryMachine.apply(.abortRestoreModified)
            }
            assert(slots[slotKey]?.deliveryMachine.holdsAllInvariants ?? true)
            if slots[slotKey]?.transientChangeCount == writtenChangeCount {
                slots[slotKey]?.snapshot = nil
                slots[slotKey]?.transientChangeCount = nil
                slots[slotKey]?.restore = nil
                releaseSlotIfIdle(slotKey)
            }
            onRestoreCompleted?()
        }

        if let onVerification, let beforeSnapshot {
            let pasteInstant = ContinuousClock.now
            slots[slotKey]?.verify?.cancel()
            slots[slotKey]?.verify = Task { @MainActor in
                defer {
                    slots[slotKey]?.verify = nil
                    releaseSlotIfIdle(slotKey)
                }
                let delaysMs = [150, 350, 800]
                var finalVerdict: PasteVerificationVerdict = .unknown(reason: "pending")
                for delayMs in delaysMs {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled else { return }
                    let elapsedSincePaste = pasteInstant.duration(to: ContinuousClock.now)
                    let elapsedSec = Double(elapsedSincePaste.components.seconds)
                        + Double(elapsedSincePaste.components.attoseconds) / 1e18
                    let userActed = PasteVerifier.userActedAfterPaste(
                        secondsSinceLastInput: PasteVerifier.secondsSinceLastUserInput(),
                        secondsSincePaste: elapsedSec
                    )
                    guard stillFocused(), !isSecureInputActive() else {
                        onVerification(.unknown(reason: "focus_changed"))
                        return
                    }
                    let afterSnapshot = PasteVerifier.captureFocusedSnapshot(
                        expectedPID: beforeSnapshot.pid, expectedFocus: expectedFocus
                    )
                    finalVerdict = PasteVerifier.evaluate(
                        before: beforeSnapshot,
                        after: afterSnapshot,
                        userActedAfterPaste: userActed
                    )
                    switch finalVerdict {
                    case .confirmed, .unknown("user_acted"), .unknown("focus_changed"):
                        onVerification(finalVerdict)
                        return
                    case .notLanded, .unknown:
                        continue
                    }
                }
                onVerification(finalVerdict)
            }
        }

        return .pasted
    }

    @MainActor
    private static func clearPendingTasksAndSnapshot(_ pasteboardName: String) {
        guard let slot = slots.removeValue(forKey: pasteboardName) else { return }
        slot.restore?.cancel()
        slot.verify?.cancel()
    }

    @MainActor
    private static func releaseSlotIfIdle(_ pasteboardName: String) {
        guard let slot = slots[pasteboardName], slot.restore == nil, slot.verify == nil, slot.snapshot == nil else {
            return
        }
        slots[pasteboardName] = nil
    }

    @MainActor
    private static func postCommandV(keyCode: CGKeyCode) -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return false
        }
        // Explicit .maskCommand prevents bleed from recently released PTT modifiers (e.g. Right Option).
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.setIntegerValueField(.eventSourceUserData, value: syntheticEventUserData)
        keyUp.setIntegerValueField(.eventSourceUserData, value: syntheticEventUserData)
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    @MainActor
    private static func postAutoSubmit(_ key: AutoSubmitKey) -> Bool {
        guard key != .off,
              let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: false) else {
            return false
        }
        let flags: CGEventFlags = switch key {
        case .off, .returnKey: []
        case .commandReturn: .maskCommand
        case .shiftReturn: .maskShift
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.setIntegerValueField(.eventSourceUserData, value: syntheticEventUserData)
        keyUp.setIntegerValueField(.eventSourceUserData, value: syntheticEventUserData)
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
#endif

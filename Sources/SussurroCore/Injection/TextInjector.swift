#if os(macOS)
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

public enum TextInjector {
    public static let syntheticEventUserData: Int64 = 0x5355_5352_5041_5354

    @MainActor private static var pendingRestoreTask: Task<Void, Never>?
    @MainActor private static var pendingVerifyTask: Task<Void, Never>?
    @MainActor private static var activeOriginalSnapshot: ClipboardSnapshot?
    @MainActor private static var activeTransientChangeCount: Int?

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

    /// Writes text safely to the clipboard and optionally simulates a layout-resolved modifier-clean ⌘V, restoring the original clipboard afterwards.
    @MainActor
    public static func inject(
        _ text: String,
        autoPaste: Bool,
        restoreDelayMs: Int,
        expectedAppPID: pid_t? = nil,
        terminalSingleLinePaste: Bool = false,
        pasteboard: NSPasteboard = .general,
        onVerification: (@MainActor @Sendable (PasteVerificationVerdict) -> Void)? = nil
    ) -> PasteOutcome {
        guard !text.isEmpty else { return .copiedOnly }
        let payload = preparePayloadText(text, singleLineForTerminal: terminalSingleLinePaste)

        if !autoPaste {
            clearPendingTasksAndSnapshot()
            ClipboardManager.writeText(payload, transient: false, to: pasteboard)
            return .copiedOnly
        }

        if isSecureInputActive() {
            clearPendingTasksAndSnapshot()
            ClipboardManager.writeText(payload, transient: false, to: pasteboard)
            return .copiedSecureInput
        }

        if let expectedAppPID,
           let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           frontmostPID != expectedAppPID {
            clearPendingTasksAndSnapshot()
            ClipboardManager.writeText(payload, transient: false, to: pasteboard)
            return .copiedFocusChanged
        }

        guard isAccessibilityTrusted() else {
            clearPendingTasksAndSnapshot()
            ClipboardManager.writeText(payload, transient: false, to: pasteboard)
            return .copiedNoAccessibility
        }

        let targetAssessment = DeliveryTargetAssessment.assessFocusedElement(expectedPID: expectedAppPID)
        if targetAssessment.isCertainlyNotEditable {
            clearPendingTasksAndSnapshot()
            ClipboardManager.writeText(payload, transient: false, to: pasteboard)
            return .copiedNotEditableTarget
        }

        let beforeSnapshot = onVerification != nil
            ? PasteVerifier.captureFocusedSnapshot(expectedPID: expectedAppPID)
            : nil

        let snapshot: ClipboardSnapshot
        if let activeOriginalSnapshot,
           let activeTransientChangeCount,
           pasteboard.changeCount == activeTransientChangeCount {
            // Preserve the user's pre-dictation clipboard if an overlapping paste fires before restore completes.
            pendingRestoreTask?.cancel()
            pendingVerifyTask?.cancel()
            snapshot = activeOriginalSnapshot
        } else {
            guard let captured = ClipboardManager.captureSnapshotIfWithinBudget(from: pasteboard) else {
                return .failed("Clipboard > 25 MB preserved; saved in History")
            }
            snapshot = captured
        }

        let (writtenChangeCount, receipt) = ClipboardManager.writeTransientTextWithReceipt(payload, to: pasteboard)
        activeOriginalSnapshot = snapshot
        activeTransientChangeCount = writtenChangeCount

        let pasteKeyCode = PasteKeyCodeResolver.currentKeyCode()
        guard postCommandV(keyCode: pasteKeyCode) else {
            clearPendingTasksAndSnapshot()
            ClipboardManager.writeText(payload, transient: false, to: pasteboard)
            return .failed("CGEvent synthesis failed")
        }

        let minRestoreWindowMs = max(120, min(restoreDelayMs, 2_000))
        let maxWaitMs = max(minRestoreWindowMs, 650)
        pendingRestoreTask?.cancel()
        pendingRestoreTask = Task { @MainActor in
            let wasRead = await receipt.waitForFirstRead(timeout: .milliseconds(maxWaitMs))
            guard !Task.isCancelled else { return }
            if wasRead {
                // Honor the user's configured delay floor even if a background clipboard manager eagerly read `.string`.
                let postReadGraceMs = max(120, min(restoreDelayMs, 500))
                try? await Task.sleep(for: .milliseconds(postReadGraceMs))
                guard !Task.isCancelled else { return }
            }
            ClipboardManager.restore(snapshot, ifChangeCountMatches: writtenChangeCount, to: pasteboard)
            if activeTransientChangeCount == writtenChangeCount {
                activeOriginalSnapshot = nil
                activeTransientChangeCount = nil
                pendingRestoreTask = nil
            }
        }

        if let onVerification, let beforeSnapshot {
            let pasteInstant = ContinuousClock.now
            pendingVerifyTask?.cancel()
            pendingVerifyTask = Task { @MainActor in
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
                    let afterSnapshot = PasteVerifier.captureFocusedSnapshot(expectedPID: beforeSnapshot.pid)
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
    private static func clearPendingTasksAndSnapshot() {
        pendingRestoreTask?.cancel()
        pendingRestoreTask = nil
        pendingVerifyTask?.cancel()
        pendingVerifyTask = nil
        activeOriginalSnapshot = nil
        activeTransientChangeCount = nil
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
}
#endif

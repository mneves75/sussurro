import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

public enum TextInjector {
    public static let syntheticEventUserData: Int64 = 0x5355_5352_5041_5354

    @MainActor private static var pendingRestoreTask: Task<Void, Never>?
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

    /// Writes text safely to the clipboard and optionally simulates a modifier-clean ⌘V, restoring the original clipboard afterwards.
    @MainActor
    public static func inject(
        _ text: String,
        autoPaste: Bool,
        restoreDelayMs: Int,
        expectedAppPID: pid_t? = nil,
        pasteboard: NSPasteboard = .general
    ) -> PasteOutcome {
        guard !text.isEmpty else { return .copiedOnly }

        if !autoPaste {
            clearPendingRestoreState()
            ClipboardManager.writeText(text, transient: false, to: pasteboard)
            return .copiedOnly
        }

        if isSecureInputActive() {
            clearPendingRestoreState()
            ClipboardManager.writeText(text, transient: false, to: pasteboard)
            return .copiedSecureInput
        }

        if let expectedAppPID,
           let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           frontmostPID != expectedAppPID {
            clearPendingRestoreState()
            ClipboardManager.writeText(text, transient: false, to: pasteboard)
            return .copiedFocusChanged
        }

        guard isAccessibilityTrusted() else {
            clearPendingRestoreState()
            ClipboardManager.writeText(text, transient: false, to: pasteboard)
            return .copiedNoAccessibility
        }

        let snapshot: ClipboardSnapshot
        if let activeOriginalSnapshot,
           let activeTransientChangeCount,
           pasteboard.changeCount == activeTransientChangeCount {
            // Preserve the user's pre-dictation clipboard if an overlapping paste fires before restore completes.
            pendingRestoreTask?.cancel()
            snapshot = activeOriginalSnapshot
        } else {
            guard let captured = ClipboardManager.captureSnapshotIfWithinBudget(from: pasteboard) else {
                return .failed("Clipboard > 25 MB preserved; saved in History")
            }
            snapshot = captured
        }

        let writtenChangeCount = ClipboardManager.writeText(text, transient: true, to: pasteboard)
        activeOriginalSnapshot = snapshot
        activeTransientChangeCount = writtenChangeCount

        guard postCommandV() else {
            clearPendingRestoreState()
            ClipboardManager.writeText(text, transient: false, to: pasteboard)
            return .failed("CGEvent synthesis failed")
        }

        let delay = max(80, min(restoreDelayMs, 2_000))
        pendingRestoreTask?.cancel()
        pendingRestoreTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled else { return }
            ClipboardManager.restore(snapshot, ifChangeCountMatches: writtenChangeCount, to: pasteboard)
            if activeTransientChangeCount == writtenChangeCount {
                activeOriginalSnapshot = nil
                activeTransientChangeCount = nil
                pendingRestoreTask = nil
            }
        }

        return .pasted
    }

    @MainActor
    private static func clearPendingRestoreState() {
        pendingRestoreTask?.cancel()
        pendingRestoreTask = nil
        activeOriginalSnapshot = nil
        activeTransientChangeCount = nil
    }

    @MainActor
    private static func postCommandV() -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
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

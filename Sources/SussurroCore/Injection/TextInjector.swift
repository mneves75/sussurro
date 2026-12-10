import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

public enum TextInjector {
    public static let syntheticEventUserData: Int64 = 0x5355_5352_5041_5354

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
        restoreDelayMs: Int
    ) -> PasteOutcome {
        guard !text.isEmpty else { return .copiedOnly }

        if !autoPaste {
            ClipboardManager.writeText(text, transient: false)
            return .copiedOnly
        }

        if isSecureInputActive() {
            ClipboardManager.writeText(text, transient: false)
            return .copiedSecureInput
        }

        guard isAccessibilityTrusted() else {
            ClipboardManager.writeText(text, transient: false)
            return .copiedNoAccessibility
        }

        guard let snapshot = ClipboardManager.captureSnapshotIfWithinBudget() else {
            return .failed("Clipboard > 25 MB preserved; saved in History")
        }
        let writtenChangeCount = ClipboardManager.writeText(text, transient: true)

        guard postCommandV() else {
            ClipboardManager.writeText(text, transient: false)
            return .failed("CGEvent synthesis failed")
        }

        let delay = max(80, min(restoreDelayMs, 2_000))
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delay))
            ClipboardManager.restore(snapshot, ifChangeCountMatches: writtenChangeCount)
        }

        return .pasted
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

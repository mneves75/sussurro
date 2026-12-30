#if os(macOS)
import AppKit
import ApplicationServices
import Foundation

public enum PasteVerificationVerdict: Equatable, Sendable {
    case confirmed(method: String)
    case notLanded(reason: String)
    case unknown(reason: String)

    public var isConfirmed: Bool {
        if case .confirmed = self { return true }
        return false
    }
}

/// Privacy-safe Accessibility snapshot of a focused non-secure text control. Never captures passwords.
public struct FocusedTextSnapshot: Equatable, Sendable {
    public let pid: pid_t
    public let role: String
    public let characterCount: Int?
    public let caretLocation: Int?
    public let caretLength: Int?
    public let valueHash: Int?

    public init(
        pid: pid_t,
        role: String,
        characterCount: Int?,
        caretLocation: Int?,
        caretLength: Int?,
        valueHash: Int?
    ) {
        self.pid = pid
        self.role = role
        self.characterCount = characterCount
        self.caretLocation = caretLocation
        self.caretLength = caretLength
        self.valueHash = valueHash
    }
}

/// Non-blocking read-back verifier that distinguishes confirmed paste insertion from probable no-op drops without re-pasting.
public enum PasteVerifier {
    public static let maxReadableCharacters = 60_000
    public static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]

    public static func evaluate(
        before: FocusedTextSnapshot?,
        after: FocusedTextSnapshot?,
        userActedAfterPaste: Bool
    ) -> PasteVerificationVerdict {
        guard let before else { return .unknown(reason: "no_before_snapshot") }
        guard let after else { return .unknown(reason: "no_after_snapshot") }
        guard before.pid == after.pid else { return .unknown(reason: "focus_changed") }
        guard before.role == after.role else { return .unknown(reason: "target_role_changed") }
        if userActedAfterPaste { return .unknown(reason: "user_acted") }
        if after.characterCount == nil && after.valueHash == nil && after.caretLocation == nil {
            return .unknown(reason: "after_unreadable")
        }

        if let bCount = before.characterCount, let aCount = after.characterCount, bCount != aCount {
            return .confirmed(method: "character_count")
        }
        if let bHash = before.valueHash, let aHash = after.valueHash, bHash != aHash {
            return .confirmed(method: "value_changed")
        }

        let hasComparableTextMetric =
            (before.characterCount != nil && after.characterCount != nil) ||
            (before.valueHash != nil && after.valueHash != nil)

        if let bCaret = before.caretLocation, let aCaret = after.caretLocation, bCaret != aCaret {
            if !hasComparableTextMetric {
                return .confirmed(method: "caret_moved")
            }
            return .unknown(reason: "caret_moved_text_unchanged")
        }
        if hasComparableTextMetric {
            return .notLanded(reason: "unchanged_target_\(after.role)")
        }
        return .unknown(reason: "unreadable_target_\(after.role)")
    }

    public static func userActedAfterPaste(secondsSinceLastInput: TimeInterval, secondsSincePaste: TimeInterval) -> Bool {
        secondsSinceLastInput < max(0, secondsSincePaste - 0.05)
    }

    public static func secondsSinceLastUserInput() -> TimeInterval {
        let keyDown = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let mouseDown = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        return min(keyDown, mouseDown)
    }

    @MainActor
    public static func captureFocusedSnapshot(expectedPID: pid_t? = nil, expectedFocus: DeliveryFocus? = nil) -> FocusedTextSnapshot? {
        guard AXIsProcessTrusted(), !TextInjector.isSecureInputActive() else { return nil }
        let system = AXUIElementCreateSystemWide()

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef,
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = unsafeDowncast(focusedRef, to: AXUIElement.self)
        if let expectedFocus, !expectedFocus.contains(element) { return nil }
        AccessibilityTimeoutGuard.applyProbeTimeout(element)

        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else { return nil }
        if let expectedPID, pid != expectedPID { return nil }

        let role = stringAttr(element, kAXRoleAttribute as CFString)
        guard let role, textRoles.contains(role) else {
            return nil
        }
        let subrole = stringAttr(element, kAXSubroleAttribute as CFString)
        if subrole == (kAXSecureTextFieldSubrole as String) {
            return nil
        }

        return captureSnapshot(for: element, pid: pid, role: role)
    }

    internal static func captureSnapshot(for element: AXUIElement, pid: pid_t, role: String) -> FocusedTextSnapshot {
        let charCount = intAttr(element, kAXNumberOfCharactersAttribute as CFString)
        let caret = rangeAttr(element, kAXSelectedTextRangeAttribute as CFString)
        let valueHash: Int? = if (charCount ?? 0) <= maxReadableCharacters,
                                 let text = stringAttr(element, kAXValueAttribute as CFString) {
            stableFNV1aHash(text)
        } else {
            nil
        }

        return FocusedTextSnapshot(
            pid: pid,
            role: role,
            characterCount: charCount,
            caretLocation: caret?.location,
            caretLength: caret?.length,
            valueHash: valueHash
        )
    }

    /// Reads the non-secure focused element's plain string value (bounded) when safe for post-paste correction tracking.
    @MainActor
    public static func readFocusedTextAndSelection(expectedPID: pid_t, expectedFocus: DeliveryFocus? = nil) -> (text: String, selection: NSRange)? {
        guard AXIsProcessTrusted(), !TextInjector.isSecureInputActive() else { return nil }
        let system = AXUIElementCreateSystemWide()

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef,
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = unsafeDowncast(focusedRef, to: AXUIElement.self)
        if let expectedFocus, !expectedFocus.contains(element) { return nil }
        AccessibilityTimeoutGuard.applyProbeTimeout(element)

        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == expectedPID else { return nil }
        guard let role = stringAttr(element, kAXRoleAttribute as CFString), textRoles.contains(role) else { return nil }
        if stringAttr(element, kAXSubroleAttribute as CFString) == (kAXSecureTextFieldSubrole as String) { return nil }

        let charCount = intAttr(element, kAXNumberOfCharactersAttribute as CFString) ?? 0
        guard charCount <= maxReadableCharacters,
              let text = stringAttr(element, kAXValueAttribute as CFString),
              let sel = rangeAttr(element, kAXSelectedTextRangeAttribute as CFString) else {
            return nil
        }
        return (text, NSRange(location: sel.location, length: sel.length))
    }

    internal static func stableFNV1aHash(_ text: String) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return Int(truncatingIfNeeded: hash)
    }

    internal static func stringAttr(_ element: AXUIElement, _ attr: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &value) == .success else { return nil }
        return value as? String
    }

    internal static func intAttr(_ element: AXUIElement, _ attr: CFString) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &value) == .success,
              let number = value as? NSNumber else { return nil }
        return number.intValue
    }

    internal static func boolAttr(_ element: AXUIElement, _ attr: CFString) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &value) == .success,
              let value else { return nil }
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    internal static func rangeAttr(_ element: AXUIElement, _ attr: CFString) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else { return nil }
        var range = CFRange()
        return AXValueGetValue(axValue, .cfRange, &range) ? range : nil
    }
}
#endif

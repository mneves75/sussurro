#if os(macOS)
import AppKit
import ApplicationServices

/// Ephemeral AX references only. Neither window titles nor field contents are identifiers.
@MainActor
public final class DeliveryFocus {
    let pid: pid_t
    let field: AXUIElement?
    let window: AXUIElement?
    let secure: Bool

    init(pid: pid_t, field: AXUIElement?, window: AXUIElement?, secure: Bool) {
        self.pid = pid
        self.field = field
        self.window = window
        self.secure = secure
    }

    func matches(_ current: DeliveryFocus?) -> Bool {
        guard let current, pid == current.pid, !secure, !current.secure else { return false }
        if let field, !current.contains(field) { return false }
        guard let window else { return field != nil }
        guard let currentWindow = current.window else { return false }
        return CFEqual(window, currentWindow)
    }

    func contains(_ element: AXUIElement) -> Bool {
        guard let field else { return false }
        return CFEqual(field, element)
    }

    static func capture(expectedPID: pid_t?) -> DeliveryFocus? {
        guard AXIsProcessTrusted(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              expectedPID == nil || expectedPID == pid else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AccessibilityTimeoutGuard.applyProbeTimeout(app)
        guard let field = element(app, kAXFocusedUIElementAttribute) else {
            guard let window = element(app, kAXFocusedWindowAttribute) else { return nil }
            return DeliveryFocus(pid: pid, field: nil, window: window, secure: false)
        }
        AccessibilityTimeoutGuard.applyProbeTimeout(field)
        guard belongsToProcess(field, pid) else { return nil }
        let window = element(field, kAXWindowAttribute) ?? element(app, kAXFocusedWindowAttribute)
        let secure = PasteVerifier.stringAttr(field, kAXSubroleAttribute as CFString) == (kAXSecureTextFieldSubrole as String)
            || PasteVerifier.stringAttr(field, kAXRoleAttribute as CFString) == "AXSecureTextField"
        return DeliveryFocus(pid: pid, field: field, window: window, secure: secure)
    }

    private static func belongsToProcess(_ element: AXUIElement, _ pid: pid_t) -> Bool {
        var actual: pid_t = 0
        return AXUIElementGetPid(element, &actual) == .success && actual == pid
    }

    private static func element(_ owner: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(owner, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }
}
#endif

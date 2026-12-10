#if os(macOS)
import AppKit
import ApplicationServices
import Foundation

/// Pre-paste check identifying controls guaranteed NOT to accept text while preserving `.unknown` for Electron, web editors, and GPU terminals.
public enum DeliveryTargetAssessment: Equatable, Sendable {
    case editable(role: String)
    case notEditable(role: String)
    case unknown(reason: String)

    public var isCertainlyNotEditable: Bool {
        if case .notEditable = self { return true }
        return false
    }

    private static let editableRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXComboBox",
        "AXSecureTextField",
    ]

    /// Intentionally excludes containers/custom surfaces (`AXGroup`, `AXWebArea`, `AXWindow`, `AXApplication`, `AXCell`, `AXTable`).
    private static let nonEditableRoles: Set<String> = [
        "AXButton",
        "AXCheckBox",
        "AXRadioButton",
        "AXPopUpButton",
        "AXMenuButton",
        "AXMenuItem",
        "AXMenu",
        "AXMenuBar",
        "AXMenuBarItem",
        "AXStaticText",
        "AXImage",
        "AXLink",
        "AXDisclosureTriangle",
        "AXScrollBar",
        "AXSlider",
        "AXIncrementor",
        "AXTabGroup",
        "AXToolbar",
        "AXSplitter",
        "AXDockItem",
    ]

    public static func classify(role: String, subrole: String? = nil, valueSettable: Bool) -> DeliveryTargetAssessment {
        if subrole == (kAXSecureTextFieldSubrole as String) || role == "AXSecureTextField" {
            return .editable(role: "AXSecureTextField")
        }
        if editableRoles.contains(role) || valueSettable {
            return .editable(role: role)
        }
        if nonEditableRoles.contains(role) {
            return .notEditable(role: role)
        }
        return .unknown(reason: "role_\(role)")
    }

    @MainActor
    public static func assessFocusedElement(expectedPID: pid_t? = nil) -> DeliveryTargetAssessment {
        guard AXIsProcessTrusted() else {
            return .unknown(reason: "accessibility_not_trusted")
        }
        let system = AXUIElementCreateSystemWide()

        var focusedRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard status == .success, let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return .unknown(reason: "focused_element_\(status.rawValue)")
        }
        let element = unsafeDowncast(focusedRef, to: AXUIElement.self)
        AccessibilityTimeoutGuard.applyProbeTimeout(element)

        if let expectedPID {
            var elementPID: pid_t = 0
            if AXUIElementGetPid(element, &elementPID) == .success, elementPID != expectedPID {
                return .unknown(reason: "pid_mismatch")
            }
        }

        var roleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
              let role = roleRef as? String else {
            return .unknown(reason: "role_unreadable")
        }

        var subroleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef)
        let subrole = subroleRef as? String

        var settable = DarwinBoolean(false)
        let settableStatus = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable)
        return classify(role: role, subrole: subrole, valueSettable: settableStatus == .success && settable.boolValue)
    }
}
#endif

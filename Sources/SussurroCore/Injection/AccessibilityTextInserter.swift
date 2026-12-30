#if os(macOS)
import AppKit
import ApplicationServices
import Foundation

public enum DirectAXEligibility: Equatable, Sendable {
    case eligible
    case ineligible(reason: String)
}

public enum DirectAXVerification: Equatable, Sendable {
    case confirmed(method: String)
    case silentDrop(reason: String)
    case unverifiableAfterWrite(reason: String)
}

public enum DirectAXInsertionResult: Equatable, Sendable {
    case inserted(verificationMethod: String)
    case unverifiableAfterWrite(reason: String)
    case ineligible(reason: String)
    case failed(reason: String)
    case silentDrop(reason: String)
}

/// Inserts text directly at the focused selection via macOS Accessibility (`kAXSelectedTextAttribute`)
/// with zero `NSPasteboard` writes and zero synthetic `⌘V` events, verifying insertion and falling
/// back cleanly to clipboard paste whenever a target app is ineligible or drops the AX write.
public enum AccessibilityTextInserter {
    public static let eligibleRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXComboBox",
    ]

    public static let webDOMIndicatorAttributes: Set<String> = [
        "AXDOMIdentifier",
        "AXDOMClassList",
        "AXChromeAXNodeId",
        "AXEditableAncestor",
        "AXHighestEditableAncestor",
        "AXARIACurrent",
        "AXARIALive",
        "AXARIAAtomic",
    ]

    /// Apps whose text surfaces are terminals, browser/Electron/CEF web views, Java/JetBrains editors,
    /// Office canvases, or custom GPU editors where clipboard paste is required or more reliable.
    /// Safari and Mail are intentionally omitted so their native controls (URL bar, Subject) work directly
    /// while embedded web areas are excluded via `webDOMIndicatorAttributes` and `AXWebArea` ancestor checks.
    public static let excludedBundleIdentifiers: Set<String> = [
        // Terminals
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "com.github.wez.wezterm",
        "co.zeit.hyper",
        "org.tabby",
        // Chromium / Gecko browsers
        "company.thebrowser.browser",
        "company.thebrowser.dia",
        "app.zen-browser.zen",
        "com.vivaldi.vivaldi",
        "com.operasoftware.opera",
        // Electron / CEF / Office / custom canvas apps
        "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf",
        "com.google.antigravity",
        "com.tinyspeck.slackmacgap",
        "com.hnc.discord",
        "notion.id",
        "com.linear",
        "md.obsidian",
        "com.figma.desktop",
        "com.spotify.client",
        "com.microsoft.word",
        "com.microsoft.excel",
        "com.microsoft.powerpoint",
        "com.microsoft.teams2",
        "com.microsoft.outlook",
        "us.zoom.xos",
        "dev.zed.zed",
        "dev.zed.zed-preview",
    ]

    public static let excludedBundlePrefixes: [String] = [
        "dev.warp.",
        "com.cmux.",
        "com.google.chrome",
        "com.brave.browser",
        "com.microsoft.edgemac",
        "org.mozilla.firefox",
        "com.microsoft.vscode",
        "com.electron.",
        "com.jetbrains.",
    ]

    public static func isExcludedBundleIdentifier(_ bundleID: String?) -> Bool {
        guard let raw = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return false
        }
        let normalized = raw.lowercased()
        if excludedBundleIdentifiers.contains(normalized) {
            return true
        }
        return excludedBundlePrefixes.contains { normalized.hasPrefix($0) }
    }

    public static func classifyElement(
        role: String,
        subrole: String?,
        enabled: Bool?,
        attributeNames: Set<String>,
        selectedTextSettable: Bool,
        hasWebAreaAncestor: Bool
    ) -> DirectAXEligibility {
        if role == "AXSecureTextField" || subrole == (kAXSecureTextFieldSubrole as String) {
            return .ineligible(reason: "secure_field")
        }
        guard eligibleRoles.contains(role) else {
            return .ineligible(reason: "role_\(role)")
        }
        if enabled == false {
            return .ineligible(reason: "disabled_element")
        }
        if !attributeNames.isDisjoint(with: webDOMIndicatorAttributes) {
            return .ineligible(reason: "web_dom_element")
        }
        if hasWebAreaAncestor {
            return .ineligible(reason: "web_area_ancestor")
        }
        guard attributeNames.contains(kAXSelectedTextAttribute as String), selectedTextSettable else {
            return .ineligible(reason: "selected_text_not_settable")
        }
        return .eligible
    }

    public static func hasVerifiableBaseline(_ snapshot: FocusedTextSnapshot) -> Bool {
        snapshot.characterCount != nil || snapshot.valueHash != nil || snapshot.caretLocation != nil
    }

    public static func verifyInsertion(
        before: FocusedTextSnapshot,
        after: FocusedTextSnapshot?,
        payloadUTF16Length: Int
    ) -> DirectAXVerification {
        guard let after,
              after.characterCount != nil || after.valueHash != nil || after.caretLocation != nil else {
            return .unverifiableAfterWrite(reason: "after_unreadable")
        }
        guard before.pid == after.pid else {
            return .unverifiableAfterWrite(reason: "focus_changed")
        }
        guard before.role == after.role else {
            return .unverifiableAfterWrite(reason: "role_changed")
        }
        if let bCount = before.characterCount, let aCount = after.characterCount, bCount != aCount {
            return .confirmed(method: "ax_character_count")
        }
        if let bHash = before.valueHash, let aHash = after.valueHash, bHash != aHash {
            return .confirmed(method: "ax_value_changed")
        }
        if let bLen = before.caretLength, bLen > 0,
           let bLoc = before.caretLocation,
           let aLoc = after.caretLocation,
           let aLen = after.caretLength,
           aLen == 0,
           aLoc == bLoc + payloadUTF16Length {
            return .confirmed(method: "ax_selection_replaced")
        }
        if before.characterCount == nil,
           after.characterCount == nil,
           before.valueHash == nil,
           after.valueHash == nil,
           let bLoc = before.caretLocation,
           let aLoc = after.caretLocation,
           aLoc > bLoc {
            return .confirmed(method: "ax_caret_moved")
        }
        return .silentDrop(reason: "unchanged_target_\(after.role)")
    }

    public static func shouldCollapseSelectionToEnd(
        before: FocusedTextSnapshot,
        after: FocusedTextSnapshot,
        payloadUTF16Length: Int
    ) -> Bool {
        guard payloadUTF16Length > 0,
              let beforeLoc = before.caretLocation else {
            return false
        }
        return after.caretLocation == beforeLoc && after.caretLength == payloadUTF16Length
    }

    @MainActor
    public static func tryInsert(
        _ text: String, expectedPID: pid_t? = nil, expectedFocus: DeliveryFocus? = nil
    ) -> DirectAXInsertionResult {
        guard !text.isEmpty else {
            return .ineligible(reason: "empty_text")
        }
        guard AXIsProcessTrusted() else {
            return .ineligible(reason: "accessibility_not_trusted")
        }

        let frontmostApp = NSWorkspace.shared.frontmostApplication
        if isExcludedBundleIdentifier(frontmostApp?.bundleIdentifier) {
            return .ineligible(reason: "excluded_bundle_\(frontmostApp?.bundleIdentifier ?? "")")
        }

        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard focusStatus == .success,
              let focusedRef,
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return .ineligible(reason: "focused_element_\(focusStatus.rawValue)")
        }
        let element = unsafeDowncast(focusedRef, to: AXUIElement.self)
        AccessibilityTimeoutGuard.applyProbeTimeout(element)

        if let expectedFocus, !expectedFocus.contains(element) {
            return .ineligible(reason: "focus_changed")
        }
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else {
            return .ineligible(reason: "pid_unreadable")
        }
        if let expectedPID {
            guard pid == expectedPID else {
                return .ineligible(reason: "pid_mismatch")
            }
        } else if let frontmostPID = frontmostApp?.processIdentifier, pid != frontmostPID {
            return .ineligible(reason: "pid_mismatch")
        }

        guard let role = PasteVerifier.stringAttr(element, kAXRoleAttribute as CFString) else {
            return .ineligible(reason: "role_unreadable")
        }
        let subrole = PasteVerifier.stringAttr(element, kAXSubroleAttribute as CFString)
        let enabled = PasteVerifier.boolAttr(element, kAXEnabledAttribute as CFString)
        let attributeNames = copyAttributeNames(element)

        var settable = DarwinBoolean(false)
        let settableStatus = AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable)
        let selectedTextSettable = settableStatus == .success && settable.boolValue

        let webAncestor = hasWebAreaAncestor(element, maxHops: 6)
        let eligibility = classifyElement(
            role: role,
            subrole: subrole,
            enabled: enabled,
            attributeNames: attributeNames,
            selectedTextSettable: selectedTextSettable,
            hasWebAreaAncestor: webAncestor
        )
        if case .ineligible(let reason) = eligibility {
            return .ineligible(reason: reason)
        }

        let before = PasteVerifier.captureSnapshot(for: element, pid: pid, role: role)
        guard hasVerifiableBaseline(before) else {
            return .ineligible(reason: "unverifiable_baseline")
        }

        guard expectedFocus?.matches(DeliveryFocus.capture(expectedPID: pid)) ?? true,
              !TextInjector.isSecureInputActive() else {
            return .ineligible(reason: "focus_changed")
        }
        AccessibilityTimeoutGuard.applyProbeTimeout(element, seconds: 0.25)
        let writeStatus = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
        guard writeStatus == .success else {
            return .failed(reason: "ax_set_selected_text_\(writeStatus.rawValue)")
        }

        let after = readPostWriteSnapshot(element: element, expectedPID: pid, fallbackRole: role)
        let payloadUTF16Length = text.utf16.count
        switch verifyInsertion(before: before, after: after, payloadUTF16Length: payloadUTF16Length) {
        case .confirmed(let method):
            if let after,
               let beforeLoc = before.caretLocation,
               shouldCollapseSelectionToEnd(before: before, after: after, payloadUTF16Length: payloadUTF16Length) {
                var endRange = CFRange(location: beforeLoc + payloadUTF16Length, length: 0)
                if let rangeValue = AXValueCreate(.cfRange, &endRange) {
                    _ = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, rangeValue)
                }
            }
            return .inserted(verificationMethod: method)
        case .unverifiableAfterWrite(let reason):
            return .unverifiableAfterWrite(reason: reason)
        case .silentDrop(let reason):
            return .silentDrop(reason: reason)
        }
    }

    @MainActor
    private static func readPostWriteSnapshot(
        element: AXUIElement,
        expectedPID: pid_t,
        fallbackRole: String
    ) -> FocusedTextSnapshot? {
        var afterPID: pid_t = 0
        guard AXUIElementGetPid(element, &afterPID) == .success else {
            return nil
        }
        let afterRole = PasteVerifier.stringAttr(element, kAXRoleAttribute as CFString) ?? fallbackRole
        return PasteVerifier.captureSnapshot(for: element, pid: afterPID, role: afterRole)
    }

    private static func copyAttributeNames(_ element: AXUIElement) -> Set<String> {
        var namesRef: CFArray?
        guard AXUIElementCopyAttributeNames(element, &namesRef) == .success,
              let names = namesRef as? [String] else {
            return []
        }
        return Set(names)
    }

    private static func hasWebAreaAncestor(_ element: AXUIElement, maxHops: Int) -> Bool {
        var current = element
        for _ in 0..<maxHops {
            var parentRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parentRef) == .success,
                  let parentRef,
                  CFGetTypeID(parentRef) == AXUIElementGetTypeID() else {
                return false
            }
            let parent = unsafeDowncast(parentRef, to: AXUIElement.self)
            AccessibilityTimeoutGuard.applyProbeTimeout(parent)
            guard let parentRole = PasteVerifier.stringAttr(parent, kAXRoleAttribute as CFString) else {
                return false
            }
            if parentRole == "AXWebArea" {
                return true
            }
            if parentRole == "AXWindow" || parentRole == "AXApplication" {
                return false
            }
            current = parent
        }
        return false
    }
}
#endif

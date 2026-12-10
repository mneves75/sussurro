#if os(macOS)
import ApplicationServices
import Foundation

/// Bounds every system-wide Accessibility RPC so a busy or hung target app cannot stall `@MainActor` or `CGEventTap` for macOS's 6-second default.
public enum AccessibilityTimeoutGuard {
    public static let defaultSystemTimeoutSeconds: Float = 2.0
    public static let probeElementTimeoutSeconds: Float = 0.05

    @MainActor
    public static func configureSystemWideTimeout(_ seconds: Float = defaultSystemTimeoutSeconds) {
        let clamped = max(0.25, min(seconds, 5.0))
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), clamped)
    }

    public static func applyProbeTimeout(_ element: AXUIElement, seconds: Float = probeElementTimeoutSeconds) {
        AXUIElementSetMessagingTimeout(element, max(0.01, min(seconds, 1.0)))
    }
}
#endif

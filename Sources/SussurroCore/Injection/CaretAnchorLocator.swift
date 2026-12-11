#if os(macOS)
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public enum CaretAnchorSource: String, Equatable, Sendable {
    case exactCaret
    case focusedControl
}

/// Caret or compact control bounds stored in AppKit global screen coordinates (bottom-left origin).
public struct CaretAnchor: Equatable, Sendable {
    public let rect: CGRect
    public let source: CaretAnchorSource
    public let pid: pid_t

    public init(rect: CGRect, source: CaretAnchorSource, pid: pid_t) {
        self.rect = rect
        self.source = source
        self.pid = pid
    }
}

public struct PanelPlacement: Equatable, Sendable {
    public let origin: CGPoint
    public let placedBelowAnchor: Bool

    public init(origin: CGPoint, placedBelowAnchor: Bool) {
        self.origin = origin
        self.placedBelowAnchor = placedBelowAnchor
    }
}

/// Captures the active text caret rect via macOS Accessibility and computes non-clipping panel placement.
public enum CaretAnchorLocator {
    /// Converts a CoreGraphics/AX global rect (top-left origin on primary display) to AppKit global coordinates (bottom-left origin).
    public static func axRectToAppKitRect(_ axRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: axRect.origin.x,
            y: primaryScreenHeight - axRect.origin.y - axRect.height,
            width: axRect.width,
            height: axRect.height
        )
    }

    public static func isUsableCaretAXRect(_ rect: CGRect) -> Bool {
        guard rect.origin.x.isFinite,
              rect.origin.y.isFinite,
              rect.size.width.isFinite,
              rect.size.height.isFinite,
              rect != .zero else {
            return false
        }
        return rect.height > 0 && rect.height <= 200 && rect.width >= 0 && rect.width <= 400
    }

    /// Places a floating capsule directly above `anchorRect` (slightly leading-offset to match native dictation popovers),
    /// flipping below when near the top of `visibleFrame` and clamping cleanly inside screen bounds.
    public static func computePanelPlacement(
        panelSize: CGSize,
        anchorRect: CGRect,
        visibleFrame: CGRect,
        horizontalLeadingInset: CGFloat = 28,
        verticalGap: CGFloat = 12,
        edgeMargin: CGFloat = 12
    ) -> PanelPlacement {
        let minX = visibleFrame.minX + edgeMargin
        let maxX = max(minX, visibleFrame.maxX - edgeMargin - panelSize.width)
        let desiredX = anchorRect.minX - horizontalLeadingInset
        let clampedX = min(maxX, max(minX, desiredX))

        let minY = visibleFrame.minY + edgeMargin
        let maxY = max(minY, visibleFrame.maxY - edgeMargin - panelSize.height)

        let aboveY = anchorRect.maxY + verticalGap
        if aboveY + panelSize.height <= visibleFrame.maxY - edgeMargin {
            return PanelPlacement(
                origin: CGPoint(x: round(clampedX), y: round(aboveY)),
                placedBelowAnchor: false
            )
        }

        let belowY = anchorRect.minY - verticalGap - panelSize.height
        let clampedBelowY = min(maxY, max(minY, belowY))
        return PanelPlacement(
            origin: CGPoint(x: round(clampedX), y: round(clampedBelowY)),
            placedBelowAnchor: true
        )
    }

    @MainActor
    public static func captureFocusedCaretAnchor(expectedPID: pid_t? = nil) -> CaretAnchor? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef,
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = unsafeDowncast(focusedRef, to: AXUIElement.self)
        AccessibilityTimeoutGuard.applyProbeTimeout(element)

        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else { return nil }
        if let expectedPID, pid != expectedPID {
            return nil
        }

        let primaryScreenHeight =
            NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height
            ?? CGDisplayBounds(CGMainDisplayID()).height

        if let sel = PasteVerifier.rangeAttr(element, kAXSelectedTextRangeAttribute as CFString) {
            if let axCaret = boundsForRange(element, location: sel.location, length: 0),
               isUsableCaretAXRect(axCaret) {
                return CaretAnchor(
                    rect: axRectToAppKitRect(axCaret, primaryScreenHeight: primaryScreenHeight),
                    source: .exactCaret,
                    pid: pid
                )
            }
            if sel.length > 0,
               let axCaret = boundsForRange(element, location: sel.location, length: 1),
               isUsableCaretAXRect(axCaret) {
                return CaretAnchor(
                    rect: axRectToAppKitRect(axCaret, primaryScreenHeight: primaryScreenHeight),
                    source: .exactCaret,
                    pid: pid
                )
            }
            if sel.location > 0,
               let prevGlyph = boundsForRange(element, location: sel.location - 1, length: 1),
               isUsableCaretAXRect(prevGlyph) {
                let trailingEdge = CGRect(x: prevGlyph.maxX, y: prevGlyph.minY, width: 2, height: prevGlyph.height)
                return CaretAnchor(
                    rect: axRectToAppKitRect(trailingEdge, primaryScreenHeight: primaryScreenHeight),
                    source: .exactCaret,
                    pid: pid
                )
            }
            if let axCaret = boundsForRange(element, location: sel.location, length: 1),
               isUsableCaretAXRect(axCaret) {
                return CaretAnchor(
                    rect: axRectToAppKitRect(axCaret, primaryScreenHeight: primaryScreenHeight),
                    source: .exactCaret,
                    pid: pid
                )
            }
        }

        if let pos = pointAttr(element, kAXPositionAttribute as CFString),
           let size = sizeAttr(element, kAXSizeAttribute as CFString),
           pos.x.isFinite, pos.y.isFinite,
           size.width >= 20, size.height >= 12, size.height <= 96 {
            let controlEdge = CGRect(x: pos.x + 12, y: pos.y, width: 2, height: size.height)
            return CaretAnchor(
                rect: axRectToAppKitRect(controlEdge, primaryScreenHeight: primaryScreenHeight),
                source: .focusedControl,
                pid: pid
            )
        }

        return nil
    }

    private static func boundsForRange(_ element: AXUIElement, location: Int, length: Int) -> CGRect? {
        var range = CFRange(location: max(0, location), length: max(0, length))
        guard let rangeValue = AXValueCreate(.cfRange, &range) else { return nil }
        var boundsRef: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &boundsRef
        )
        guard status == .success,
              let boundsRef,
              CFGetTypeID(boundsRef) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = unsafeDowncast(boundsRef, to: AXValue.self)
        guard AXValueGetType(axValue) == .cgRect else { return nil }
        var rect = CGRect.zero
        return AXValueGetValue(axValue, .cgRect, &rect) ? rect : nil
    }

    private static func pointAttr(_ element: AXUIElement, _ attr: CFString) -> CGPoint? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &ref) == .success,
              let ref,
              CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(ref, to: AXValue.self)
        guard AXValueGetType(axValue) == .cgPoint else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(axValue, .cgPoint, &point) ? point : nil
    }

    private static func sizeAttr(_ element: AXUIElement, _ attr: CFString) -> CGSize? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &ref) == .success,
              let ref,
              CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(ref, to: AXValue.self)
        guard AXValueGetType(axValue) == .cgSize else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(axValue, .cgSize, &size) ? size : nil
    }
}
#endif

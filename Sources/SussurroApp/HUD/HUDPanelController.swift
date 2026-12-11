import AppKit
import SussurroCore
import SwiftUI

private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class HUDPanelController {
    private let coordinator: DictationCoordinator
    private let panel: NonActivatingHUDPanel
    private var hostingView: NSHostingView<DictationHUDView>!
    private var isStopped = false
    private var lastPanelFrame: NSRect = .zero

    init(coordinator: DictationCoordinator) {
        self.coordinator = coordinator

        let initialRect = NSRect(x: 0, y: 0, width: 420, height: 96)
        let panel = NonActivatingHUDPanel(
            contentRect: initialRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        self.panel = panel

        let rootView = DictationHUDView(coordinator: coordinator) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped,
                      self.coordinator.phase.isHUDVisible || self.coordinator.pendingDictionarySuggestion != nil else { return }
                self.reposition(position: self.coordinator.settings.hudPosition)
            }
        }
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        self.hostingView = hosting
        panel.contentView = hosting

        observe()
    }

    func stopObserving() {
        isStopped = true
        panel.orderOut(nil)
    }

    private func observe() {
        guard !isStopped else { return }
        let (visible, position, _, _) = withObservationTracking {
            (
                coordinator.phase.isHUDVisible || coordinator.pendingDictionarySuggestion != nil,
                coordinator.settings.hudPosition,
                coordinator.activeCaretAnchor,
                coordinator.livePreviewTranscript
            )
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observe()
            }
        }
        syncPanel(visible: visible, position: position)
    }

    private func syncPanel(visible: Bool, position: HUDPosition) {
        guard visible else {
            panel.orderOut(nil)
            return
        }
        reposition(position: position)
        panel.orderFrontRegardless()
    }

    private func reposition(position: HUDPosition) {
        hostingView.layoutSubtreeIfNeeded()
        let fitting = hostingView.fittingSize

        let mouse = NSEvent.mouseLocation
        let mouseScreen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })

        // The SwiftUI stack carries a transparent glow margin on every side; offset placement by it so the
        // visible pill lands ~20pt left of and ~12pt above the caret, and the centred modes keep their insets.
        let glowPad = DictationHUDView.glowSafePadding
        let pillLeadingOffsetFromCaret: CGFloat = 20
        let pillGapAboveCaret: CGFloat = 12

        let targetFrame: NSRect
        if position == .nearCursor, let anchor = coordinator.activeCaretAnchor {
            // 460pt pill + hands-free actions capsule + 2× glow margin must fit without clipping.
            let width = min(640, max(120, fitting.width))
            let height = min(220, max(64, fitting.height))
            let anchorScreen = NSScreen.screens.first(where: {
                $0.frame.intersects(anchor.rect)
                    || $0.frame.contains(CGPoint(x: anchor.rect.midX, y: anchor.rect.midY))
            }) ?? mouseScreen ?? NSScreen.main ?? NSScreen.screens.first
            guard let anchorScreen else { return }

            let placement = CaretAnchorLocator.computePanelPlacement(
                panelSize: CGSize(width: round(width), height: round(height)),
                anchorRect: anchor.rect,
                visibleFrame: anchorScreen.visibleFrame,
                horizontalLeadingInset: pillLeadingOffsetFromCaret + glowPad,
                verticalGap: pillGapAboveCaret - glowPad,
                edgeMargin: 2
            )
            targetFrame = NSRect(
                origin: placement.origin,
                size: CGSize(width: round(width), height: round(height))
            )
        } else {
            let width = min(640, max(280, fitting.width))
            let height = min(260, max(64, fitting.height))
            let screen = mouseScreen ?? NSScreen.main ?? NSScreen.screens.first
            guard let screen else { return }

            let vf = screen.visibleFrame
            let x = round(vf.midX - (width / 2.0))
            let y: CGFloat = switch position {
            // Visible content stays 26pt below the top / 34pt above the bottom of the visible frame.
            case .topCenter:
                round(vf.maxY - height - (26 - glowPad))
            case .bottomCenter, .nearCursor:
                round(vf.minY + (34 - glowPad))
            }
            targetFrame = NSRect(x: x, y: y, width: round(width), height: round(height))
        }

        let delta = abs(targetFrame.origin.x - lastPanelFrame.origin.x)
            + abs(targetFrame.origin.y - lastPanelFrame.origin.y)
            + abs(targetFrame.width - lastPanelFrame.width)
            + abs(targetFrame.height - lastPanelFrame.height)
        guard delta >= 1.0 else { return }

        lastPanelFrame = targetFrame
        panel.setFrame(targetFrame, display: true)
    }
}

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
                guard let self, !self.isStopped, self.coordinator.phase.isHUDVisible else { return }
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
        let (visible, position) = withObservationTracking {
            (coordinator.phase.isHUDVisible, coordinator.settings.hudPosition)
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
        let width = min(640, max(280, fitting.width + 20))
        let height = min(260, max(64, fitting.height + 16))

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen else { return }
        let vf = screen.visibleFrame
        let x = round(vf.midX - (width / 2.0))
        let y: CGFloat = switch position {
        case .bottomCenter:
            round(vf.minY + 26)
        case .topCenter:
            round(vf.maxY - height - 18)
        }

        let targetFrame = NSRect(x: x, y: y, width: round(width), height: round(height))
        let delta = abs(targetFrame.origin.x - lastPanelFrame.origin.x)
            + abs(targetFrame.origin.y - lastPanelFrame.origin.y)
            + abs(targetFrame.width - lastPanelFrame.width)
            + abs(targetFrame.height - lastPanelFrame.height)
        guard delta >= 1.0 else { return }

        lastPanelFrame = targetFrame
        panel.setFrame(targetFrame, display: true)
    }
}

import AppKit
import SussurroCore

@MainActor
final class AppRuntime {
    static let shared = AppRuntime()
    let coordinator = DictationCoordinator()
    var openHistoryHandler: (() -> Void)?
    var openSettingsHandler: (() -> Void)?
    var openAboutHandler: (() -> Void)?
    private var didAutoOpenStudio = false

    private init() {}

    func openStudioOnLaunchIfNeeded() {
        guard !didAutoOpenStudio else { return }
        didAutoOpenStudio = true
        coordinator.showingLiveStudio = true
        openHistoryHandler?()
    }

    func activateForWindow() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var hudController: HUDPanelController?
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let runtime = AppRuntime.shared
        let coordinator = runtime.coordinator
        hudController = HUDPanelController(coordinator: coordinator)

        coordinator.onRequestOpenRoute = { route in
            switch route {
            case .history:
                runtime.openHistoryHandler?()
            case .settings:
                runtime.openSettingsHandler?()
            }
        }

        let center = NotificationCenter.default
        observers.append(
            center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let window = notification.object as? NSWindow else { return }
                Task { @MainActor [weak self] in
                    self?.handleWindowBecameKey(window)
                }
            }
        )
        observers.append(
            center.addObserver(
                forName: NSWindow.willCloseNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let window = notification.object as? NSWindow else { return }
                Task { @MainActor [weak self] in
                    self?.handleWindowWillClose(window)
                }
            }
        )

        coordinator.bootstrap()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppRuntime.shared.coordinator.restoreSystemAudioForTermination()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppRuntime.shared.openHistoryHandler?()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            AppRuntime.shared.coordinator.handleIncomingURL(url)
        }
    }

    private func handleWindowBecameKey(_ window: NSWindow) {
        guard Self.isStandardAppWindow(window) else { return }
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func handleWindowWillClose(_ closingWindow: NSWindow) {
        guard Self.isStandardAppWindow(closingWindow) else { return }
        let hasOtherVisibleWindow = NSApp.windows.contains {
            $0 !== closingWindow && Self.isStandardAppWindow($0) && $0.isVisible
        }
        if !hasOtherVisibleWindow, NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private static func isStandardAppWindow(_ window: NSWindow) -> Bool {
        guard !(window is NSPanel), window.styleMask.contains(.titled) else {
            return false
        }
        let className = NSStringFromClass(type(of: window))
        return !className.contains("StatusBar")
    }
}

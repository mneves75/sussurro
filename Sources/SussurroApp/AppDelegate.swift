import AppKit
import SussurroCore

@MainActor
final class AppRuntime {
    static let shared = AppRuntime()
    let coordinator = DictationCoordinator()
    var openHistoryHandler: (() -> Void)?
    var openSettingsHandler: (() -> Void)?
    private var didAutoOpenStudio = false

    private init() {}

    func openStudioOnLaunchIfNeeded() {
        guard !didAutoOpenStudio else { return }
        didAutoOpenStudio = true
        coordinator.showingLiveStudio = true
        openHistoryHandler?()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var hudController: HUDPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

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

        coordinator.bootstrap()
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
}

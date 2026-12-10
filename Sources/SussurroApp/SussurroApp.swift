import AppKit
import SussurroCore
import SwiftUI

@main
struct SussurroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private let coordinator = AppRuntime.shared.coordinator

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(
                coordinator: coordinator,
                openHistoryWindow: openHistory,
                openSettingsWindow: openSettingsView
            )
            .onAppear(perform: registerOpenHandlers)
        } label: {
            Image(systemName: menuBarIconName)
                .symbolRenderingMode(.hierarchical)
                .task {
                    registerOpenHandlers()
                    AppRuntime.shared.openStudioOnLaunchIfNeeded()
                }
        }
        .menuBarExtraStyle(.window)

        Window("Sussurro", id: "history") {
            HistoryWindowView(coordinator: coordinator, openSettingsWindow: openSettingsView)
                .frame(minWidth: 820, minHeight: 540)
                .onAppear(perform: registerOpenHandlers)
        }
        .defaultSize(width: 1060, height: 680)

        Settings {
            SettingsView(coordinator: coordinator)
        }
    }

    private var menuBarIconName: String {
        switch coordinator.phase {
        case .recording: "waveform.circle.fill"
        case .transcribing, .polishing, .loadingModel: "waveform.badge.magnifyingglass"
        default: "waveform"
        }
    }

    private func registerOpenHandlers() {
        AppRuntime.shared.openHistoryHandler = openHistory
        AppRuntime.shared.openSettingsHandler = openSettingsView
    }

    private func openHistory() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "history")
    }

    private func openSettingsView() {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }
}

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
            Image(systemName: coordinator.phase.isRecording ? "waveform.circle.fill" : "waveform")
                .symbolRenderingMode(.hierarchical)
                .task {
                    registerOpenHandlers()
                }
        }
        .menuBarExtraStyle(.window)

        Window("Sussurro History", id: "history") {
            HistoryWindowView(coordinator: coordinator)
                .frame(minWidth: 740, minHeight: 480)
        }
        .defaultSize(width: 860, height: 560)

        Settings {
            SettingsView(coordinator: coordinator)
        }
    }

    private func registerOpenHandlers() {
        AppRuntime.shared.openHistoryHandler = openHistory
        AppRuntime.shared.openSettingsHandler = openSettingsView
    }

    private func openHistory() {
        NSApp.activate()
        openWindow(id: "history")
    }

    private func openSettingsView() {
        NSApp.activate()
        openSettings()
    }
}

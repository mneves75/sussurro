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
                openSettingsWindow: openSettingsView,
                openAboutWindow: openAboutView
            )
            .onAppear(perform: registerOpenHandlers)
        } label: {
            Image(systemName: menuBarIconName)
                .symbolRenderingMode(.hierarchical)
                .accessibilityLabel("Sussurro")
                .task {
                    registerOpenHandlers()
                    AppRuntime.shared.openStudioOnLaunchIfNeeded()
                }
        }
        .menuBarExtraStyle(.window)

        Window("Sussurro", id: "history") {
            HistoryWindowView(
                coordinator: coordinator,
                openSettingsWindow: openSettingsView,
                openAboutWindow: openAboutView
            )
            .frame(minWidth: 820, minHeight: 540)
            .onAppear(perform: registerOpenHandlers)
        }
        .defaultSize(width: 1060, height: 680)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Sobre o Sussurro") {
                    openAboutView()
                }
            }
            CommandGroup(after: .newItem) {
                Button("Transcrever Arquivo…") {
                    if let url = AudioFilePicker.pickMediaFile() {
                        coordinator.transcribeFile(url: url)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(coordinator.phase.isBusy)

                Button("Estúdio Ao Vivo") {
                    coordinator.showLiveStudio()
                }
                .keyboardShortcut("1", modifiers: .command)
            }
        }

        Window("Sobre o Sussurro", id: "about") {
            AboutView(coordinator: coordinator)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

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
        AppRuntime.shared.openAboutHandler = openAboutView
    }

    private func openHistory() {
        AppRuntime.shared.activateForWindow()
        openWindow(id: "history")
    }

    private func openSettingsView() {
        AppRuntime.shared.activateForWindow()
        openSettings()
    }

    private func openAboutView() {
        AppRuntime.shared.activateForWindow()
        openWindow(id: "about")
    }
}

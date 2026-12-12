import ActivityKit
import AppIntents
import SussurroCore
import SwiftUI
import WidgetKit

private func resolvedWidgetLanguage() -> AppUILanguage {
    if let defaults = UserDefaults(suiteName: CohereCoreMLModelStore.appGroupIdentifier) {
        let prefs = IOSKeyboardPreferences.load(from: defaults)
        return AppUILanguage(rawValue: prefs.uiLanguageCode) ?? .system
    }
    return .system
}

struct StartSussurroDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Sussurro Dictation"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        .result()
    }
}

private struct ActivityStatusIcon: View {
    let state: SussurroActivityAttributes.ContentState

    var body: some View {
        Image(systemName: state.isRecording ? "mic.fill" : (state.isFinished == true ? "checkmark.circle.fill" : "waveform"))
            .foregroundStyle(state.isRecording ? Color.red : .primary)
            .accessibilityLabel(state.stateLabel)
    }
}

struct SussurroLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SussurroActivityAttributes.self) { context in
            HStack(spacing: 14) {
                ActivityStatusIcon(state: context.state)
                    .font(.title2.weight(.medium))
                    .frame(width: 44, height: 44)
                    .background(.quaternary, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sussurro").font(.subheadline).foregroundStyle(.secondary)
                    Text(context.state.stateLabel).font(.headline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .accessibilityElement(children: .combine)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ActivityStatusIcon(state: context.state)
                        .font(.title2)
                        .accessibilityHidden(true)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text("Sussurro").font(.caption).foregroundStyle(.secondary)
                        Text(context.state.stateLabel).font(.headline)
                    }
                }
            } compactLeading: {
                Image(systemName: "waveform").accessibilityLabel("Sussurro")
            } compactTrailing: {
                ActivityStatusIcon(state: context.state)
            } minimal: {
                ActivityStatusIcon(state: context.state)
            }
        }
    }
}

struct SussurroControlToggle: ControlWidget {
    var body: some ControlWidgetConfiguration {
        let l = resolvedWidgetLanguage()
        return StaticControlConfiguration(kind: "dev.mneves.Sussurro.ios.control.dictate") {
            ControlWidgetButton(action: StartSussurroDictationIntent()) {
                Label(L10n.dictateCTA(l), systemImage: "mic.fill")
            }
        }
        .displayName(l.resolvedIsPortuguese ? "Ditado Sussurro" : "Sussurro Dictation")
        .description(
            l.resolvedIsPortuguese
                ? "Abre o Sussurro e inicia o ditado privado no aparelho."
                : "Launch Sussurro and start private on-device dictation."
        )
    }
}

@main
struct SussurroWidgetsBundle: WidgetBundle {
    var body: some Widget {
        SussurroLiveActivityWidget()
        SussurroControlToggle()
    }
}

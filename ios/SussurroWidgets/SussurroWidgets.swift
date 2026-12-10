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

struct SussurroLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        let l = resolvedWidgetLanguage()
        return ActivityConfiguration(for: SussurroActivityAttributes.self) { context in
            HStack {
                Image(systemName: context.state.isRecording ? "mic.fill" : "waveform")
                Text(context.state.stateLabel)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "waveform")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.stateLabel)
                        .font(.caption)
                }
            } compactLeading: {
                Image(systemName: context.state.isRecording ? "mic.fill" : "waveform")
            } compactTrailing: {
                Text(context.state.isRecording ? "REC" : L10n.done(l))
                    .font(.caption2)
            } minimal: {
                Image(systemName: "waveform")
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

import ActivityKit
import AppIntents
import SussurroCore
import SwiftUI
import WidgetKit

struct StartSussurroDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Sussurro Dictation"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        .result()
    }
}

struct SussurroLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SussurroActivityAttributes.self) { context in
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
                Text(context.state.isRecording ? "REC" : "OK")
                    .font(.caption2)
            } minimal: {
                Image(systemName: "waveform")
            }
        }
    }
}

struct SussurroControlToggle: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.mneves.Sussurro.ios.control.dictate") {
            ControlWidgetButton(action: StartSussurroDictationIntent()) {
                Label("Dictate", systemImage: "mic.fill")
            }
        }
        .displayName("Sussurro Dictation")
        .description("Launch Sussurro and start private dictation.")
    }
}

@main
struct SussurroWidgetsBundle: WidgetBundle {
    var body: some Widget {
        SussurroLiveActivityWidget()
        SussurroControlToggle()
    }
}

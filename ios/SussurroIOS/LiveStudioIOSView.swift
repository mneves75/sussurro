import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

struct LiveStudioIOSView: View {
    @Bindable var model: AppModel
    @State private var showFileImporter = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if let banner = model.handoffBanner {
                    Text(banner)
                        .font(.footnote)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }

                controlsBar

                if model.isRecording {
                    WaveformStripIOSView(levels: model.audioLevels)
                        .padding(.horizontal, 6)
                }

                if !model.lastTranscript.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Latest Transcript")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Copy", systemImage: "doc.on.doc") {
                                ClipboardManager.writeText(model.lastTranscript)
                            }
                            .font(.caption)
                        }
                        ScrollView {
                            Text(model.lastTranscript)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 150)
                    }
                    .padding()
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                }

                List(model.history.prefix(15)) { entry in
                    NavigationLink {
                        TranscriptDetailIOSView(entry: entry, model: model)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.finalText)
                                .font(.body)
                                .lineLimit(2)
                            Text("\(entry.language.shortBadge) · \(entry.sourceName) · \(String(format: "%.0f ms", entry.timing.totalMs))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .listStyle(.plain)

                floatingRecordChrome
            }
            .padding()
            .navigationTitle("Sussurro Studio")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Import Audio", systemImage: "waveform.badge.plus") {
                        showFileImporter = true
                    }
                    .disabled(model.isTranscribing || model.isRecording)
                }
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.audio, .movie]) { result in
                if case let .success(url) = result {
                    Task { await model.importAndTranscribeFile(url: url) }
                }
            }
        }
    }

    private var controlsBar: some View {
        HStack(spacing: 8) {
            Picker("Language", selection: $model.selectedLanguage) {
                ForEach(SupportedLanguage.allCases) { lang in
                    Text(lang.shortBadge).tag(lang)
                }
            }
            .pickerStyle(.menu)

            Picker("Mode", selection: $model.selectedMode) {
                ForEach(TranscriptMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.menu)

            Picker("Polish", selection: $model.polishMode) {
                ForEach(PolishMode.allCases) { p in
                    Text(p.displayName).tag(p)
                }
            }
            .pickerStyle(.menu)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var floatingRecordChrome: some View {
        let buttonContent = HStack(spacing: 12) {
            Image(systemName: model.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                .font(.title2)
            Text(model.isRecording ? "Stop" : (model.isTranscribing ? "Transcribing…" : "Dictate"))
                .fontWeight(.semibold)
            Spacer()
            Text(model.statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)

        Button {
            Task { await model.toggleRecording() }
        } label: {
            if #available(iOS 26.0, *), !reduceTransparency {
                buttonContent.glassEffect(.regular.interactive(), in: Capsule())
            } else {
                buttonContent.background(.regularMaterial, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .disabled(model.isTranscribing)
        .animation(reduceMotion ? nil : .snappy, value: model.isRecording)
    }
}

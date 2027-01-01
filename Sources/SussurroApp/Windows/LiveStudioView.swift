import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

struct LiveStudioView: View {
    @Bindable var coordinator: DictationCoordinator
    let openSettingsWindow: () -> Void
    let onSelectHistoryEntry: (HistoryEntry) -> Void

    @State private var isDropTargeted = false
    @State private var invalidDropAlert = false
    @State private var autoScrollStream = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Live Studio")
                            .font(.title.bold())
                            .accessibilityAddTraits(.isHeader)
                        engineStatusPill
                    }
                    Spacer()
                    Button("Settings", systemImage: "slider.horizontal.3", action: openSettingsWindow)
                        .buttonStyle(.bordered)
                }
                studioControlBar

                switch coordinator.phase {
                case .idle, .result, .error:
                    idleStudioContent
                case let .recording(handsFree, startedAt, livePreview):
                    recordingStudioPanel(handsFree: handsFree, startedAt: startedAt, livePreview: livePreview)
                case .loadingModel:
                    activePipelineCard(
                        progress: TranscriptionProgress(sourceName: coordinator.settings.modelVariant.studioLabel, stage: .loadingModel),
                        allowCancel: false
                    )
                case let .transcribing(progress):
                    activePipelineCard(progress: progress, allowCancel: true)
                case .polishing:
                    activePipelineCard(
                        progress: TranscriptionProgress(sourceName: String(localized: "Transcript"), stage: .polishing, decodeFraction: 1.0),
                        allowCancel: true
                    )
                }
            }
            .frame(maxWidth: 900, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .alert("Unsupported File", isPresented: $invalidDropAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Choose an audio or video file on this Mac, such as M4A, WAV, MP3, MP4 or MOV.")
        }
    }

    private var studioControlBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            quickEngineControls
            Divider()
        }
    }

    private var engineStatusPill: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(coordinator.engineStatus.studioLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var quickEngineControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                languagePicker
                precisionAndTiming
            }
            VStack(alignment: .leading, spacing: 10) {
                languagePicker
                precisionAndTiming
            }
        }
        .disabled(coordinator.phase.isBusy)
    }

    private var languagePicker: some View {
        Picker("Dictation language", selection: $coordinator.settings.language) {
            ForEach(SupportedLanguage.allCases) { language in
                Text(language.studioLabel).tag(language)
            }
        }
        .labelsHidden()
        .frame(minWidth: 144, maxWidth: 198)
    }

    private var precisionAndTiming: some View {
        HStack(spacing: 10) {
            if coordinator.modelFolderStatus.supportsDecoderPrecisionSelection {
                Picker("Precision", selection: $coordinator.settings.quantization) {
                    Text("INT4").tag(QuantizationMode.int4)
                    Text("Balanced").tag(QuantizationMode.balanced)
                    Text("INT8").tag(QuantizationMode.int8)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("INT4 is faster. Balanced uses 8-bit output and 4-bit decoding. INT8 favors accuracy.")
            }

            if coordinator.modelFolderStatus.hasWordTimestamps {
                Toggle("Words", isOn: coordinator.supportsWordTiming ? $coordinator.settings.wordTimestampsEnabled : .constant(false))
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("Word timing")
                    .disabled(!coordinator.supportsWordTiming)
                    .help(coordinator.supportsWordTiming
                        ? String(localized: "Time each word for playback and SRT or VTT subtitles.")
                        : String(localized: "Word timing is unavailable for this language."))
            }
        }
    }

    @ViewBuilder
    private var idleStudioContent: some View {
        if case let .result(entry, outcome) = coordinator.phase {
            HStack(spacing: 12) {
                Image(systemName: outcome.statusIcon)
                    .foregroundStyle(outcome.statusTint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(outcome.studioLabel) · \(entry.displaySource)")
                        .font(.callout.weight(.semibold))
                    Text(entry.timing.studioSummary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Transcript") {
                    onSelectHistoryEntry(entry)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(14)
            .background(outcome.statusTint.opacity(0.08), in: .rect(cornerRadius: 12))
        } else if case let .error(message) = coordinator.phase {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.callout)
                Spacer()
                Button("Dismiss") {
                    coordinator.dismissHUD()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(14)
            .background(Color.red.opacity(0.08), in: .rect(cornerRadius: 12))
        }

        VoiceSignal()
            .frame(maxWidth: 540, minHeight: 104, maxHeight: 126)
            .frame(maxWidth: .infinity)

        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                dictationActionCard.frame(minWidth: 220)
                fileDropActionCard.frame(minWidth: 220)
            }
            VStack(spacing: 12) {
                dictationActionCard
                fileDropActionCard
            }
        }

        if !coordinator.history.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("Recent", systemImage: "clock")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)

                VStack(spacing: 8) {
                    ForEach(coordinator.history.prefix(4)) { entry in
                        HStack(spacing: 12) {
                            Button {
                                onSelectHistoryEntry(entry)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.preferredTranscript)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    HStack(spacing: 8) {
                                        Text(entry.language.shortBadge)
                                        Text("·")
                                        Text(entry.displaySource)
                                            .lineLimit(1)
                                        Text("·")
                                        Text(entry.timing.studioSummary)
                                    }
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)

                            Button("Copy", systemImage: "doc.on.doc") {
                                coordinator.copyEntry(entry)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Copy full text")
                        }
                        .padding(.vertical, 6)
                        if entry.id != coordinator.history.prefix(4).last?.id {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private var dictationActionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Microphone", systemImage: "mic.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.tint)

            Text(coordinator.dictationHint)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if !coordinator.engineStatus.isReady && !coordinator.modelFolderStatus.hasRequiredWeights {
                Button("Choose Model", systemImage: "cpu", action: openSettingsWindow)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            } else {
                Button("Dictate", systemImage: "mic.fill") {
                    coordinator.startRecording(handsFree: true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 164, alignment: .leading)
        .background(Color.accentColor.opacity(0.08), in: .rect(cornerRadius: 16))
    }

    private var fileDropActionCard: some View {
        Button {
            if let url = AudioFilePicker.pickMediaFile() {
                coordinator.transcribeFile(url: url)
            }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Label("Audio or Video", systemImage: "doc.audio")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)

                Text("Drop a file here or press ⌘O to choose one.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 8)

                HStack {
                    Label("Choose File…", systemImage: "folder")
                        .font(.callout.weight(.medium))
                        .frame(minHeight: 32)
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 164, alignment: .leading)
            .background(
                isDropTargeted ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                in: .rect(cornerRadius: 16)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.28),
                        style: StrokeStyle(lineWidth: 1.25, dash: [6, 4])
                    )
            )
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    if AudioFilePicker.isSupportedMediaFile(url) {
                        coordinator.transcribeFile(url: url)
                    } else {
                        invalidDropAlert = true
                    }
                }
            }
            return true
        }
    }

    private func recordingStudioPanel(handsFree: Bool, startedAt: Date, livePreview: String?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(.red)
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                    Text(handsFree ? String(localized: "Recording hands-free") : String(localized: "Recording while key is held"))
                        .font(.headline)
                }

                Spacer()

                TimelineView(.periodic(from: startedAt, by: 0.25)) { context in
                    let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                    Text(String(format: "%d:%02d", elapsed / 60, elapsed % 60))
                        .font(.title3.monospacedDigit().weight(.semibold))
                }
            }

            LiveWaveformStrip(coordinator: coordinator)
                .frame(height: 52)
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))

            if let livePreview, !livePreview.isEmpty {
                Text(livePreview)
                    .font(.body)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 10))
            }

            HStack(spacing: 12) {
                Button("Stop and Transcribe", systemImage: "stop.fill") {
                    coordinator.stopRecording()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)

                Button("Cancel", systemImage: "xmark") {
                    coordinator.cancelRecording()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(20)
        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 16))
    }

    private func activePipelineCard(progress: TranscriptionProgress, allowCancel: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                ProgressView()
                    .controlSize(.small)

                VStack(alignment: .leading, spacing: 2) {
                    Text(progress.displaySource)
                        .truncationMode(.middle)
                        .help(progress.displaySource)
                        .font(.headline)
                        .lineLimit(1)
                    Text(stageDetailLabel(progress))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if allowCancel {
                    Button("Cancel", systemImage: "xmark.circle") {
                        coordinator.cancelTranscription()
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }
            }

            ProgressView(value: progress.fractionCompleted, total: 1.0)
                .progressViewStyle(.linear)

            stagePipelinePills(current: progress.stage)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 12)], spacing: 12) {
                metricBox(
                    title: "Progress",
                    value: String(format: "%.0f%%", progress.fractionCompleted * 100.0),
                    subtitle: progress.totalChunks > 1
                        ? String(localized: "Chunk \(progress.completedChunks) of \(progress.totalChunks)")
                        : progress.stage.studioLabel
                )
                metricBox(
                    title: "Processed audio",
                    value: progress.totalAudioSeconds > 0
                        ? "\(formatDuration(progress.processedAudioSeconds)) / \(formatDuration(progress.totalAudioSeconds))"
                        : String(localized: "Preparing"),
                    subtitle: "\(coordinator.settings.quantization.studioShortLabel) · \(coordinator.settings.language.shortBadge)"
                )
                metricBox(
                    title: "Speed",
                    value: progress.speedRTFX > 0 ? String(format: "%.0f× RT", progress.speedRTFX) : "—",
                    subtitle: progress.elapsedInferenceSeconds > 0
                        ? progress.elapsedInferenceSeconds.formatted(.number.precision(.fractionLength(1))) + " s"
                        : String(localized: "Waiting")
                )
                metricBox(
                    title: "Time left",
                    value: progress.estimatedRemainingSeconds.map { formatDuration($0) } ?? String(localized: "Calculating…"),
                    subtitle: String(localized: "Words · \(progress.wordCount)")
                )
            }

            if !progress.partialText.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Live Transcript")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Toggle("Follow new text", isOn: $autoScrollStream)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                    }

                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(progress.partialText)
                                    .font(.body)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Color.clear
                                    .frame(height: 1)
                                    .id("stream-bottom")
                            }
                            .padding(14)
                        }
                        .frame(minHeight: 220, maxHeight: 360)
                        .background(.quaternary.opacity(0.28), in: .rect(cornerRadius: 10))
                        .onChange(of: progress.partialText) { _, _ in
                            if autoScrollStream {
                                proxy.scrollTo("stream-bottom", anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .background(.quaternary.opacity(0.22), in: .rect(cornerRadius: 16))
    }

    private func stagePipelinePills(current: TranscriptionStage) -> some View {
        let stages: [(TranscriptionStage, LocalizedStringKey)] = [
            (.decoding, "Decoding"),
            (.transcribing, "Transcribing"),
            (.polishing, "Editing"),
            (.saving, "Saving"),
        ]
        return HStack(spacing: 8) {
            ForEach(stages, id: \.0.rawValue) { stage, title in
                let isActive = current == stage
                Text(title)
                    .font(.caption.weight(isActive ? .semibold : .regular))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        isActive ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06),
                        in: .capsule
                    )
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Current stage · \(current.studioLabel)")
    }

    private func metricBox(title: LocalizedStringKey, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.monospacedDigit().weight(.semibold))
                .lineLimit(1)
            Text(subtitle)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private func stageDetailLabel(_ progress: TranscriptionProgress) -> String {
        switch progress.stage {
        case .loadingModel:
            return String(localized: "Preparing the speech model…")
        case .decoding:
            return String(localized: "Converting audio to 16 kHz (\(progress.decodeFraction.formatted(.percent.precision(.fractionLength(0)))))…")
        case .transcribing:
            if progress.totalChunks > 1 {
                return String(localized: "Processed \(progress.completedChunks) of \(progress.totalChunks) chunks")
            }
            return String(localized: "Turning speech into text…")
        case .polishing:
            return String(localized: "Checking punctuation and formatting with Apple Intelligence…")
        case .saving:
            return String(localized: "Saving the transcript and timing…")
        }
    }

    private var statusColor: Color {
        switch coordinator.engineStatus {
        case .ready: .green
        case .loading, .unloaded: .orange
        case .missingModel, .failed: .red
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

}

extension DictationCoordinator {
    var dictationHint: String {
        if !engineStatus.isReady && !modelFolderStatus.hasRequiredWeights {
            return String(localized: "Choose an installed model to start dictating.")
        }
        if pttMonitorActive && settings.modifierPTTKey != .disabled {
            return String(localized: "Hold \(settings.modifierPTTKey.studioLabel) to dictate. Release to transcribe.")
        }
        if carbonHotKeyActive && settings.carbonKeyCode == 49 && settings.carbonModifiers == 2048 {
            return String(localized: "Press ⌥Space to start or stop dictation.")
        }
        return String(localized: "Click Dictate and speak. Click Stop to transcribe.")
    }
}

import AVFoundation
import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class AudioPlaybackModel: NSObject, AVAudioPlayerDelegate {
    var isPlaying = false
    var currentTime: Double = 0
    var duration: Double = 0
    var activeURL: URL?
    var activeWordIndex: Int?

    private var words: [TimedWord] = []
    private var player: AVAudioPlayer?
    private var timerTask: Task<Void, Never>?

    isolated deinit {
        timerTask?.cancel()
    }

    func load(url: URL?, words: [TimedWord]) {
        stop()
        self.words = words
        guard let url, let newPlayer = try? AVAudioPlayer(contentsOf: url) else {
            player = nil
            activeURL = nil
            duration = 0
            return
        }
        newPlayer.delegate = self
        newPlayer.prepareToPlay()
        player = newPlayer
        activeURL = url
        duration = newPlayer.duration
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            timerTask?.cancel()
        } else {
            if player.currentTime >= player.duration - 0.05 {
                player.currentTime = 0
                updateTime(0)
            }
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    func seek(to seconds: Double, autoPlay: Bool = true) {
        guard let player else { return }
        let clamped = max(0, min(seconds, player.duration))
        player.currentTime = clamped
        updateTime(clamped)
        if autoPlay && !player.isPlaying {
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    func stop() {
        timerTask?.cancel()
        timerTask = nil
        player?.stop()
        player = nil
        activeURL = nil
        isPlaying = false
        currentTime = 0
        activeWordIndex = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.timerTask?.cancel()
            self.updateTime(self.duration)
        }
    }

    private func updateTime(_ seconds: Double) {
        currentTime = seconds
        let nextIndex = SubtitleFormatter.activeWordIndex(at: seconds, in: words)
        if nextIndex != activeWordIndex {
            activeWordIndex = nextIndex
        }
    }

    private func startTimer() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(30))
                guard !Task.isCancelled, let self, let player = self.player else { break }
                self.updateTime(player.currentTime)
                if !player.isPlaying {
                    self.isPlaying = false
                    break
                }
            }
        }
    }
}

struct TranscriptDetailView: View {
    let entry: HistoryEntry
    let coordinator: DictationCoordinator

    @State private var playback = AudioPlaybackModel()
    @State private var cachedClipURL: URL?
    @State private var showWordTimeline = true
    @State private var copiedFeedback = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var clipReloadTask: Task<Void, Never>?
    @State private var exportErrorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                metricsHeader

                if cachedClipURL != nil {
                    PlaybackControlsBar(playback: playback)
                }

                if !entry.words.isEmpty {
                    Picker("View Mode", selection: $showWordTimeline) {
                        Text("Word-Synced Transcript").tag(true)
                        Text("Plain Text").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)
                }

                if showWordTimeline && !entry.words.isEmpty {
                    WordTimelineFlowView(
                        words: entry.words,
                        activeWordIndex: playback.activeWordIndex,
                        onSelectWord: { start in playback.seek(to: start, autoPlay: true) }
                    )
                } else {
                    Text(entry.finalText)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
                }

                if entry.rawText != entry.finalText {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Raw Acoustic Output (Before Dictionary / AI Polish)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(entry.rawText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.2), in: .rect(cornerRadius: 10))
                    }
                }
            }
            .padding(20)
        }
        .task(id: entry.id) {
            copiedFeedback = false
            clipReloadTask?.cancel()
            await loadClip(for: entry)
        }
        .onChange(of: coordinator.lastClipCommittedEntryID) { _, committedID in
            if committedID == entry.id {
                let targetEntry = entry
                clipReloadTask?.cancel()
                clipReloadTask = Task {
                    await loadClip(for: targetEntry)
                }
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
            clipReloadTask?.cancel()
            playback.stop()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    triggerCopy()
                } label: {
                    Label(copiedFeedback ? "Copied" : "Copy", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                }
                Button("Paste", systemImage: "arrow.up.doc") {
                    coordinator.pasteEntry(entry)
                }
                Menu("Export", systemImage: "square.and.arrow.up") {
                    ForEach(SubtitleExportFormat.allCases) { format in
                        Button(format.displayName) {
                            exportEntry(format: format)
                        }
                    }
                }
            }
        }
        .alert(
            "Export Failed",
            isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { if !$0 { exportErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportErrorMessage ?? "Unknown error")
        }
    }

    private func triggerCopy() {
        coordinator.copyEntry(entry)
        copiedFeedback = true
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copiedFeedback = false
        }
    }

    private func loadClip(for targetEntry: HistoryEntry) async {
        let url = await coordinator.clipURL(for: targetEntry)
        guard !Task.isCancelled, targetEntry.id == entry.id else { return }
        if url == cachedClipURL && playback.activeURL == url && url != nil {
            return
        }
        cachedClipURL = url
        playback.load(url: url, words: targetEntry.words)
    }

    private var metricsHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    summaryPills
                    Spacer()
                    Text(entry.createdAt, format: .dateTime.month().day().hour().minute())
                }
                VStack(alignment: .leading, spacing: 4) {
                    summaryPills
                    Text(entry.createdAt, format: .dateTime.month().day().hour().minute())
                }
            }
            Text(
                String(
                    format: "mel %.0f ms · enc %.0f ms · dec %.0f ms · align %.0f ms · %d tokens",
                    entry.timing.melMs,
                    entry.timing.encoderMs,
                    entry.timing.decoderMs,
                    entry.timing.alignMs,
                    entry.timing.tokenCount
                )
            )
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var summaryPills: some View {
        HStack(spacing: 8) {
            Label(entry.sourceName, systemImage: entry.sourceName == "Microphone" ? "mic.fill" : "doc.audio")
            Text("·")
            Text(entry.language.displayName)
            Text("·")
            Text(entry.quantization.shortLabel)
            Text("·")
            Text(String(format: "%.1fs in %.0f ms (%.0fx RT)", entry.timing.audioSeconds, entry.timing.totalMs, entry.timing.rtfx))
                .monospacedDigit()
        }
    }

    private func exportEntry(format: SubtitleExportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        panel.nameFieldStringValue = "sussurro-transcript.\(format.fileExtension)"
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url {
            let content = SubtitleFormatter.exportString(entry: entry, format: format)
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                exportErrorMessage = error.localizedDescription
            }
        }
    }
}

private struct PlaybackControlsBar: View {
    let playback: AudioPlaybackModel

    var body: some View {
        HStack(spacing: 12) {
            Button(
                playback.isPlaying ? "Pause" : "Play",
                systemImage: playback.isPlaying ? "pause.fill" : "play.fill"
            ) {
                playback.togglePlayPause()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .keyboardShortcut(.space, modifiers: [])

            Slider(
                value: Binding(
                    get: { playback.currentTime },
                    set: { playback.seek(to: $0, autoPlay: false) }
                ),
                in: 0...max(0.1, playback.duration)
            )

            Text("\(formatShort(playback.currentTime)) / \(formatShort(playback.duration))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 82, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.4), in: .capsule)
        .overlay(Capsule().stroke(.primary.opacity(0.08), lineWidth: 1))
    }

    private func formatShort(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct WordTimelineFlowView: View {
    let words: [TimedWord]
    let activeWordIndex: Int?
    let onSelectWord: (Double) -> Void

    var body: some View {
        FlowWrapLayout(horizontalSpacing: 5, verticalSpacing: 7) {
            ForEach(Array(words.enumerated()), id: \.element.id) { index, word in
                let isActive = activeWordIndex == index
                Button {
                    onSelectWord(word.start)
                } label: {
                    Text(word.text)
                        .font(.body)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            isActive ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.05),
                            in: .rect(cornerRadius: 6)
                        )
                        .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)
                .help(String(format: "%.2fs – %.2fs", word.start, word.end))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 12))
    }
}

private struct FlowWrapLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 520
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

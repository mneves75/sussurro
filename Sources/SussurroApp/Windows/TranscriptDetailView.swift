import AVFoundation
import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class AudioPlaybackModel: NSObject, AVAudioPlayerDelegate {
    private final class TimerBox: @unchecked Sendable {
        var task: Task<Void, Never>?
        deinit {
            task?.cancel()
        }
    }

    var isPlaying = false
    var currentTime: Double = 0
    var duration: Double = 0
    var activeURL: URL?

    private var player: AVAudioPlayer?
    private let timerBox = TimerBox()

    func load(url: URL?) {
        stop()
        activeURL = url
        guard let url, let newPlayer = try? AVAudioPlayer(contentsOf: url) else {
            player = nil
            duration = 0
            return
        }
        newPlayer.delegate = self
        newPlayer.prepareToPlay()
        player = newPlayer
        duration = newPlayer.duration
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            timerBox.task?.cancel()
        } else {
            if player.currentTime >= player.duration - 0.05 {
                player.currentTime = 0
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
        currentTime = clamped
        if autoPlay && !player.isPlaying {
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    func stop() {
        timerBox.task?.cancel()
        timerBox.task = nil
        player?.stop()
        player = nil
        isPlaying = false
        currentTime = 0
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.isPlaying = false
            self?.timerBox.task?.cancel()
            self?.currentTime = self?.duration ?? 0
        }
    }

    private func startTimer() {
        timerBox.task?.cancel()
        timerBox.task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(30))
                guard !Task.isCancelled, let self, let player = self.player else { break }
                self.currentTime = player.currentTime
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
                        playback: playback,
                        hasAudio: cachedClipURL != nil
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
        .onAppear {
            loadClip()
        }
        .onChange(of: entry.id) {
            copiedFeedback = false
            loadClip()
        }
        .onDisappear {
            playback.stop()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(copiedFeedback ? "Copied" : "Copy", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc") {
                    coordinator.copyEntry(entry)
                    copiedFeedback = true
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
    }

    private func loadClip() {
        let url = coordinator.clipURL(for: entry)
        cachedClipURL = url
        playback.load(url: url)
    }

    private var metricsHeader: some View {
        HStack(spacing: 10) {
            Label(entry.sourceName, systemImage: entry.sourceName == "Microphone" ? "mic.fill" : "doc.audio")
            Text("·")
            Text(entry.language.displayName)
            Text("·")
            Text(entry.quantization.shortLabel)
            Text("·")
            Text(String(format: "%.1fs audio in %.0f ms (%.0fx RT)", entry.timing.audioSeconds, entry.timing.totalMs, entry.timing.rtfx))
                .monospacedDigit()
            Spacer()
            Text(entry.createdAt, format: .dateTime.month().day().hour().minute())
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func exportEntry(format: SubtitleExportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        panel.nameFieldStringValue = "sussurro-transcript.\(format.fileExtension)"
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url {
            let content = SubtitleFormatter.exportString(entry: entry, format: format)
            try? content.write(to: url, atomically: true, encoding: .utf8)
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
    let playback: AudioPlaybackModel
    let hasAudio: Bool

    var body: some View {
        FlowWrapLayout(horizontalSpacing: 5, verticalSpacing: 7) {
            ForEach(words) { word in
                let isActive = hasAudio && playback.currentTime >= word.start && playback.currentTime <= max(word.end, word.start + 0.08)
                Button {
                    playback.seek(to: word.start, autoPlay: true)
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

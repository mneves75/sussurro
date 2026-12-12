import AVFoundation
import SussurroCore
import SwiftUI

struct TranscriptDetailIOSView: View {
    let entry: HistoryEntry
    let model: AppModel

    @State private var words: [TimedWord] = []
    @State private var showRaw = false
    @State private var showWords = true
    @ScaledMetric private var wordWidth: CGFloat = 84
    @State private var isPlaying = false
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var player: AVAudioPlayer?
    @State private var playbackTimer: Task<Void, Never>?
    @State private var exportFormat: SubtitleExportFormat = .srt
    @State private var exportURL: URL?

    private var l: AppUILanguage { model.uiLanguage }

    private var displayedText: String {
        showRaw ? entry.rawText : entry.finalText
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !entry.rawText.isEmpty && entry.rawText != entry.finalText {
                    Picker(l.resolvedIsPortuguese ? "Versão" : "Version", selection: $showRaw) {
                        Text(l.resolvedIsPortuguese ? "Final" : "Formatted").tag(false)
                        Text(l.resolvedIsPortuguese ? "Original" : "Raw").tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                if player != nil {
                    playbackControls
                }

                if !words.isEmpty && !showRaw && player != nil {
                    Picker(l.resolvedIsPortuguese ? "Leitura" : "Reading mode", selection: $showWords) {
                        Text(l.resolvedIsPortuguese ? "Texto" : "Text").tag(false)
                        Text(l.resolvedIsPortuguese ? "Palavras" : "Words").tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                if !words.isEmpty && !showRaw && showWords && player != nil {
                    wordFlowView
                } else {
                    Text(displayedText)
                        .font(.title3)
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Divider()

                Picker(l.resolvedIsPortuguese ? "Formato" : "Export Format", selection: $exportFormat) {
                    ForEach(SubtitleExportFormat.allCases) { fmt in
                        Text(fmt.displayName).tag(fmt)
                    }
                }
                .onChange(of: exportFormat) { _, _ in rebuildExportFile() }

                HStack {
                    Button(L10n.copy(l), systemImage: "doc.on.doc") {
                        ClipboardManager.writeText(displayedText)
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)

                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label(
                                l.resolvedIsPortuguese
                                    ? "Exportar \(exportFormat.fileExtension.uppercased())"
                                    : "Export \(exportFormat.fileExtension.uppercased())",
                                systemImage: "square.and.arrow.up"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .frame(minHeight: 44)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: showRaw) { _, _ in rebuildExportFile() }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(entry.sourceName)
        .task {
            words = await model.loadWords(for: entry.id)
            await prepareAudioPlayer()
            rebuildExportFile()
        }
        .onDisappear {
            playbackTimer?.cancel()
            player?.stop()
        }
    }

    private var playbackControls: some View {
        HStack(spacing: 16) {
            Button(action: togglePlayback) {
                Label(isPlaying ? (l.resolvedIsPortuguese ? "Pausar" : "Pause")
                      : (l.resolvedIsPortuguese ? "Reproduzir" : "Play"),
                      systemImage: isPlaying ? "pause.fill" : "play.fill")
                    .labelStyle(.iconOnly)
                    .frame(width: 48, height: 48)
                    .foregroundStyle(.white)
                    .background(Color.accentColor, in: Circle())
            }
            VStack(spacing: 0) {
                Slider(value: Binding(
                    get: { currentTime },
                    set: { seconds in
                        player?.currentTime = seconds
                        currentTime = seconds
                    }
                ), in: 0...max(duration, 0.01))
                .accessibilityLabel(l.resolvedIsPortuguese ? "Posição no áudio" : "Playback position")
                .accessibilityValue(Duration.seconds(currentTime).formatted(.time(pattern: .minuteSecond)))
                HStack {
                    Text(Duration.seconds(currentTime).formatted(.time(pattern: .minuteSecond)))
                    Spacer()
                    Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 20))
    }

    private var wordFlowView: some View {
        let activeIdx = activeWordIndex(at: currentTime)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: wordWidth), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(Array(words.enumerated()), id: \.element.id) { idx, word in
                Button {
                    seekAndPlay(to: word.start)
                } label: {
                    Text(word.text)
                        .font(.body)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(idx == activeIdx ? Color.accentColor : Color.primary)
                        .background(
                            idx == activeIdx ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(idx == activeIdx ? .isSelected : [])
            }
        }
    }

    private func activeWordIndex(at time: Double) -> Int? {
        guard isPlaying || time > 0 else { return nil }
        return SubtitleFormatter.activeWordIndex(at: time, in: words)
    }

    private func prepareAudioPlayer() async {
        guard let url = await model.clipURL(for: entry.audioFileName) else { return }
        if let p = try? AVAudioPlayer(contentsOf: url) {
            p.prepareToPlay()
            player = p
            duration = p.duration
        }
    }

    private func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            playbackTimer?.cancel()
        } else {
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    private func seekAndPlay(to timestamp: Double) {
        guard let player else { return }
        player.currentTime = max(0, timestamp)
        currentTime = player.currentTime
        if !isPlaying {
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    private func startTimer() {
        playbackTimer?.cancel()
        playbackTimer = Task { @MainActor in
            while !Task.isCancelled, let player {
                currentTime = player.currentTime
                if !player.isPlaying {
                    isPlaying = false
                    break
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func rebuildExportFile() {
        let content: String
        switch exportFormat {
        case .txt:
            content = displayedText + "\n"
        case .srt:
            content = SubtitleFormatter.formatSRT(words: words, fallbackText: displayedText)
        case .vtt:
            content = SubtitleFormatter.formatVTT(words: words, fallbackText: displayedText)
        case .json:
            let fullEntry = HistoryEntry(
                id: entry.id,
                createdAt: entry.createdAt,
                rawText: entry.rawText,
                finalText: entry.finalText,
                language: entry.language,
                mode: entry.mode,
                polishMode: entry.polishMode,
                quantization: entry.quantization,
                sourceName: entry.sourceName,
                audioFileName: entry.audioFileName,
                words: words,
                wordCount: max(entry.wordCount, words.count),
                timing: entry.timing
            )
            content = SubtitleFormatter.formatJSON(entry: fullEntry)
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-\(entry.id.uuidString).\(exportFormat.fileExtension)")
        try? Data(content.utf8).write(to: tempURL, options: .atomic)
        exportURL = tempURL
    }
}

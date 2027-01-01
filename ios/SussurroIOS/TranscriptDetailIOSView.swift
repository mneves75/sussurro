import AVFoundation
import SussurroCore
import SwiftUI
import UIKit

enum TranscriptShare: Identifiable, UIViewControllerRepresentable {
    case home(String)
    case history(URL)

    nonisolated var id: SecurityAuditOrigin {
        switch self {
        case .home: .iosHome
        case .history: .iosHistory
        }
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        activityController()
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    func activityController() -> UIActivityViewController {
        let item: Any = switch self {
        case .home(let text): text
        case .history(let url): url
        }
        let controller = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        let origin = id
        controller.completionWithItemsHandler = { @Sendable _, completed, _, error in
            let outcome: SecurityAuditOutcome = error != nil ? .failure : (completed ? .success : .cancelled)
            SecurityAuditLog.shared.record(.transcriptExport, outcome: outcome, actor: .localUser, origin: origin)
        }
        return controller
    }
}

struct TranscriptDetailIOSView: View {
    static let exportDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)

    private let initialEntry: HistoryEntry
    @State private var acceptedEntry: HistoryEntry?
    private var entry: HistoryEntry { acceptedEntry ?? initialEntry }
    @State private var reviewingWord = false
    @State private var retranscribing = false
    let model: AppModel

    @State private var playback = TranscriptPlayback()
    private var words: [TimedWord] { playback.words }
    @State private var showRaw = false
    @State private var duration: Double = 0
    @State private var player: AVAudioPlayer?
    @State private var playbackTimer: Task<Void, Never>?
    @State private var exportFormat: SubtitleExportFormat = .srt
    @State private var exportURL: URL?
    @State private var exportFailed = false
    @State private var share: TranscriptShare?

    init(entry: HistoryEntry, model: AppModel) {
        initialEntry = entry
        self.model = model
    }

    private var l: AppUILanguage { model.uiLanguage }

    private var displayedText: String {
        showRaw ? entry.rawText : entry.preferredTranscript
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label {
                    Text(entry.createdAt, format: .dateTime.day().month().year().hour().minute())
                } icon: {
                    Image(systemName: "clock")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)

                if !entry.rawText.isEmpty && !entry.finalText.isEmpty && entry.rawText != entry.finalText {
                    Picker(l.resolvedIsPortuguese ? "Versão" : "Version", selection: $showRaw) {
                        Text(l.resolvedIsPortuguese ? "Formatada" : "Formatted").tag(false)
                        Text("Original").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: showRaw) { _, _ in rebuildExportFile() }
                }

                if entry.audioFileName != nil {
                    PlaybackControls(playback: playback, duration: duration, canPlay: player != nil, l: l) {
                        togglePlayback()
                    }
                }

                if !words.isEmpty && !showRaw {
                    wordFlowView
                } else {
                    Text(displayedText)
                        .font(.body)
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button(l.resolvedIsPortuguese ? "Adicionar ao vocabulário" : "Add to vocabulary",
                       systemImage: "text.badge.plus") { reviewingWord = true }
                Button(l.resolvedIsPortuguese ? "Transcrever novamente" : "Transcribe again",
                       systemImage: "waveform") { retranscribing = true }
                Divider()

                Picker(l.resolvedIsPortuguese ? "Formato" : "Export Format", selection: $exportFormat) {
                    ForEach(SubtitleExportFormat.allCases) { fmt in
                        Text(fmt.fileExtension.uppercased()).tag(fmt)
                            .accessibilityLabel(L10n.exportFormatName(fmt, l))
                    }
                }
                .onChange(of: exportFormat) { _, _ in rebuildExportFile() }

                ViewThatFits(in: .horizontal) {
                    HStack { exportActions }
                    VStack(alignment: .leading) { exportActions }
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $reviewingWord) {
            VocabularyReviewView(model: model, entry: entry)
        }
        .sheet(isPresented: $retranscribing) {
            RetranscriptionView(original: entry, model: model) { saved in
                acceptedEntry = saved
                playback.load(saved.words)
                showRaw = false
                rebuildExportFile()
            }
        }
        .sheet(item: $share) { $0 }
        .navigationTitle(entry.sourceName.isEmpty ? L10n.historyTitle(l) : L10n.historySource(entry.sourceName, l))
        .task {
            playback.load(await model.loadWords(for: entry.id))
            await prepareAudioPlayer()
            guard !Task.isCancelled else { return }
            rebuildExportFile()
        }
        .onDisappear {
            playbackTimer?.cancel()
            player?.stop()
            removeExportFile()
        }
    }

    @ViewBuilder
    private var exportActions: some View {
        TranscriptCopyButton(text: displayedText, language: l, iconOnly: false)
            .buttonStyle(.bordered)
            .frame(minHeight: 44)

        if let exportURL {
            Button { share = .history(exportURL) } label: {
                Label(
                    l.resolvedIsPortuguese
                        ? "Exportar \(exportFormat.fileExtension.uppercased())"
                        : "Export \(exportFormat.fileExtension.uppercased())",
                    systemImage: "square.and.arrow.up"
                )
            }
            .buttonStyle(.borderedProminent)
            .frame(minHeight: 44)
        } else if exportFailed {
            Button(l.resolvedIsPortuguese ? "Falha ao exportar. Tentar novamente" : "Export failed. Try again",
                   systemImage: "arrow.clockwise") { rebuildExportFile() }
        }
    }

    private var wordFlowView: some View {
        let flags = playback.flags
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(Array(words.enumerated()), id: \.element.id) { idx, word in
                TranscriptWord(text: word.text, highlight: flags[idx]) {
                    seekAndPlay(to: word.start)
                }
            }
        }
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
        if playback.isPlaying {
            player.pause()
            playback.isPlaying = false
            playbackTimer?.cancel()
        } else {
            player.play()
            playback.isPlaying = true
            startTimer()
        }
    }

    private func seekAndPlay(to timestamp: Double) {
        guard let player else { return }
        player.currentTime = max(0, timestamp)
        playback.time = player.currentTime
        if !playback.isPlaying {
            player.play()
            playback.isPlaying = true
            startTimer()
        }
    }

    private func startTimer() {
        playbackTimer?.cancel()
        playbackTimer = Task { @MainActor in
            while !Task.isCancelled, let player {
                playback.time = player.currentTime
                if !player.isPlaying {
                    playback.isPlaying = false
                    break
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// The file holds the transcript, so it must not outlive this screen or the history entry.
    private func removeExportFile() {
        if let exportURL { try? FileManager.default.removeItem(at: exportURL) }
        exportURL = nil
    }

    private func rebuildExportFile() {
        removeExportFile()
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
        let fileURL = Self.exportDirectory
            .appendingPathComponent("sussurro-\(entry.id.uuidString).\(exportFormat.fileExtension)")
        do {
            try FileManager.default.createDirectory(at: Self.exportDirectory, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: fileURL, options: .atomic)
            exportURL = fileURL
            exportFailed = false
        } catch {
            SecurityAuditLog.shared.record(.transcriptExport, outcome: .failure, actor: .localUser, origin: .iosHistory)
            exportFailed = true
        }
    }
}

struct TranscriptCopyButton: View {
    let text: String
    let language: AppUILanguage
    let iconOnly: Bool
    @State private var copyID: UUID?

    var body: some View {
        let title = copyID == nil ? L10n.copy(language) : L10n.copied(language)
        let symbol = copyID == nil ? "doc.on.doc" : "checkmark"
        Button {
            ClipboardManager.writeText(text)
            copyID = UUID()
            AccessibilityNotification.Announcement(L10n.copied(language)).post()
        } label: {
            if iconOnly {
                Label(title, systemImage: symbol)
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
            } else {
                ZStack {
                    Label(L10n.copied(language), systemImage: "doc.on.doc").hidden()
                    Label(title, systemImage: symbol)
                }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: copyID) { _, id in id != nil }
        .task(id: copyID) {
            guard let id = copyID else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled && id == copyID { copyID = nil }
        }
        .onChange(of: text) { copyID = nil }
    }
}

/// The only view that reads the playback clock, so a tick does not re-evaluate the transcript.
private struct PlaybackControls: View {
    let playback: TranscriptPlayback
    let duration: Double
    let canPlay: Bool
    let l: AppUILanguage
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgressView(value: min(playback.time, duration), total: max(duration, 0.001))
                .accessibilityLabel(l.resolvedIsPortuguese ? "Reprodução" : "Playback")
            Button(action: toggle) {
                Label(
                    playback.isPlaying
                        ? (l.resolvedIsPortuguese ? "Pausar" : "Pause")
                        : (l.resolvedIsPortuguese ? "Reproduzir" : "Play Clip"),
                    systemImage: playback.isPlaying ? "pause.fill" : "play.fill"
                )
                .frame(minWidth: 120, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canPlay)
            .frame(minHeight: 44)
            Text(String(format: "%.1f s / %.1f s", locale: l.effectiveLocale, playback.time, duration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }
}

private struct TranscriptWord: View {
    let text: String
    let highlight: PlaybackWordFlag
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.body)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    highlight.isActive ? Color.accentColor.opacity(0.28) : Color.secondary.opacity(0.1),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

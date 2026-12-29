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

    let entry: HistoryEntry
    let model: AppModel

    @State private var words: [TimedWord] = []
    @State private var showRaw = false
    @State private var isPlaying = false
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var player: AVAudioPlayer?
    @State private var playbackTimer: Task<Void, Never>?
    @State private var exportFormat: SubtitleExportFormat = .srt
    @State private var exportURL: URL?
    @State private var exportFailed = false
    @State private var share: TranscriptShare?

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
                        Text(l.resolvedIsPortuguese ? "Final" : "Formatted").tag(false)
                        Text(l.resolvedIsPortuguese ? "Original" : "Raw").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: showRaw) { _, _ in rebuildExportFile() }
                }

                if entry.audioFileName != nil {
                    VStack(alignment: .leading, spacing: 12) {
                        ProgressView(value: min(currentTime, duration), total: max(duration, 0.001))
                            .accessibilityLabel(l.resolvedIsPortuguese ? "Reprodução" : "Playback")
                        Button(
                            isPlaying
                                ? (l.resolvedIsPortuguese ? "Pausar" : "Pause")
                                : (l.resolvedIsPortuguese ? "Reproduzir" : "Play Clip"),
                            systemImage: isPlaying ? "pause.fill" : "play.fill"
                        ) {
                            togglePlayback()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(player == nil)
                        .frame(minHeight: 44)
                        Text(String(format: "%.1fs / %.1fs", currentTime, duration))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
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

                Divider()

                Picker(l.resolvedIsPortuguese ? "Formato" : "Export Format", selection: $exportFormat) {
                    ForEach(SubtitleExportFormat.allCases) { fmt in
                        Text(fmt.fileExtension.uppercased()).tag(fmt)
                            .accessibilityLabel(fmt.displayName)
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
        .sheet(item: $share) { $0 }
        .navigationTitle(entry.sourceName.isEmpty ? L10n.historyTitle(l) : entry.sourceName)
        .task {
            words = await model.loadWords(for: entry.id)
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
        let activeIdx = activeWordIndex(at: currentTime)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(Array(words.enumerated()), id: \.element.id) { idx, word in
                Button {
                    seekAndPlay(to: word.start)
                } label: {
                    Text(word.text)
                        .font(.body)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            idx == activeIdx ? Color.accentColor.opacity(0.28) : Color.secondary.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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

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

private enum TranscriptViewMode: String, CaseIterable, Identifiable {
    case segments
    case plain
    case words

    var id: String { rawValue }

    var label: String {
        switch self {
        case .segments: "Segmentos"
        case .plain: "Texto"
        case .words: "Palavras"
        }
    }
}

private struct TimedSegment: Identifiable {
    let id: Int
    let start: Double
    let end: Double
    let text: String
    let wordRange: Range<Int>
}

private struct WordChunkGroup: Identifiable {
    let id: Int
    let baseIndex: Int
    let words: [TimedWord]
}

struct TranscriptDetailView: View {
    let entry: HistoryEntry
    let coordinator: DictationCoordinator

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playback = AudioPlaybackModel()
    @State private var loadedWords: [TimedWord] = []
    @State private var cachedSegments: [TimedSegment] = []
    @State private var cachedWordGroups: [WordChunkGroup] = []
    @State private var isLoadingWords = false
    @State private var cachedClipURL: URL?
    @State private var viewMode: TranscriptViewMode = .segments
    @State private var inlineSearch = ""
    @State private var copiedFeedback = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var clipReloadTask: Task<Void, Never>?
    @State private var exportErrorMessage: String?

    private var filteredSegments: [TimedSegment] {
        let query = inlineSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return cachedSegments }
        return cachedSegments.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    private var activeSegmentID: Int? {
        guard let activeIdx = playback.activeWordIndex else { return nil }
        return cachedSegments.first(where: { $0.wordRange.contains(activeIdx) })?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    metricsHeader

                    if !loadedWords.isEmpty {
                        HStack(spacing: 12) {
                            Picker("Modo de visualização", selection: $viewMode) {
                                ForEach(TranscriptViewMode.allCases) { mode in
                                    Text(mode.label).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: 280)

                            if viewMode == .segments {
                                TextField("Filtrar trechos…", text: $inlineSearch)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: 240)
                            }
                        }
                    }

                    if isLoadingWords && loadedWords.isEmpty && entry.wordCount > 0 {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Carregando \(entry.wordCount) palavras sincronizadas…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    }

                    if viewMode == .segments, !cachedSegments.isEmpty, filteredSegments.isEmpty {
                        ContentUnavailableView.search(text: inlineSearch)
                        Button("Limpar filtro") { inlineSearch = "" }
                            .frame(maxWidth: .infinity)
                    } else if viewMode == .segments, !filteredSegments.isEmpty {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(filteredSegments) { segment in
                                let isActive = activeSegmentID == segment.id
                                Button {
                                    playback.seek(to: segment.start, autoPlay: true)
                                } label: {
                                    HStack(alignment: .top, spacing: 12) {
                                        Text(formatTimestamp(segment.start))
                                            .font(.caption.monospacedDigit().weight(.medium))
                                            .foregroundStyle(isActive ? Color.accentColor : .secondary)
                                            .frame(width: 54, alignment: .leading)
                                        Text(segment.text)
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(
                                        isActive ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04),
                                        in: .rect(cornerRadius: 10)
                                    )
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .id(segment.id)
                            }
                        }
                    } else if viewMode == .words, !cachedWordGroups.isEmpty {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(cachedWordGroups) { group in
                                FlowWrapLayout(horizontalSpacing: 5, verticalSpacing: 6) {
                                    ForEach(Array(group.words.enumerated()), id: \.offset) { offset, word in
                                        let globalIdx = group.baseIndex + offset
                                        let isActive = playback.activeWordIndex == globalIdx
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
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary.opacity(0.2), in: .rect(cornerRadius: 10))
                            }
                        }
                    } else {
                        Text(entry.preferredTranscript)
                            .font(.system(.title3, design: .default))
                            .lineSpacing(5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                    }

                    if !entry.rawText.isEmpty && entry.rawText != entry.preferredTranscript {
                        DisclosureGroup("Original antes das correções") {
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
                .frame(maxWidth: 860, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            // Playback chrome floats above the transcript (outside ScrollView content),
            // so it can carry Liquid Glass while segments scroll beneath it.
            .safeAreaBar(edge: .bottom) {
                if cachedClipURL != nil {
                    PlaybackControlsBar(playback: playback)
                        .frame(maxWidth: 720)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 14)
                }
            }
            .onChange(of: activeSegmentID) { _, newSeg in
                if let newSeg, playback.isPlaying, viewMode == .segments {
                    proxy.scrollTo(newSeg, anchor: .center)
                }
            }
        }
        .task(id: entry.id) {
            copiedFeedback = false
            inlineSearch = ""
            clipReloadTask?.cancel()
            await loadEntryResources(for: entry)
        }
        .onChange(of: coordinator.lastClipCommittedEntryID) { _, committedID in
            if committedID == entry.id {
                let targetEntry = entry
                clipReloadTask?.cancel()
                clipReloadTask = Task {
                    await loadClipOnly(for: targetEntry)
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
                    Label(copiedFeedback ? "Copiado" : "Copiar", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
                Button("Colar", systemImage: "arrow.up.doc") {
                    coordinator.pasteEntry(entry)
                }
                Menu("Exportar", systemImage: "square.and.arrow.up") {
                    ForEach(SubtitleExportFormat.allCases) { format in
                        Button(format.displayName) {
                            exportEntry(format: format)
                        }
                    }
                }
            }
        }
        .alert(
            "Falha na Exportação",
            isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { if !$0 { exportErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportErrorMessage ?? "Erro desconhecido")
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

    private func loadEntryResources(for targetEntry: HistoryEntry) async {
        isLoadingWords = true
        async let clipTask = coordinator.clipURL(for: targetEntry)
        async let wordsTask = coordinator.loadWords(for: targetEntry)
        let (url, words) = await (clipTask, wordsTask)
        guard !Task.isCancelled, targetEntry.id == entry.id else { return }

        loadedWords = words
        cachedSegments = Self.buildSegments(from: words)
        cachedWordGroups = Self.buildWordGroups(from: words)
        isLoadingWords = false

        cachedClipURL = url
        playback.load(url: url, words: words)
    }

    private func loadClipOnly(for targetEntry: HistoryEntry) async {
        let url = await coordinator.clipURL(for: targetEntry)
        guard !Task.isCancelled, targetEntry.id == entry.id else { return }
        if url == cachedClipURL && playback.activeURL == url && url != nil {
            return
        }
        cachedClipURL = url
        playback.load(url: url, words: loadedWords)
    }

    private static func buildSegments(from words: [TimedWord]) -> [TimedSegment] {
        guard !words.isEmpty else { return [] }
        var segments: [TimedSegment] = []
        var bucket: [TimedWord] = []
        var startIdx = 0
        var charCount = 0

        func flush(endIdxExclusive: Int) {
            guard let first = bucket.first, let last = bucket.last else { return }
            segments.append(TimedSegment(
                id: segments.count,
                start: max(0, first.start),
                end: max(first.start, last.end),
                text: bucket.map(\.text).joined(separator: " "),
                wordRange: startIdx..<endIdxExclusive
            ))
            bucket.removeAll(keepingCapacity: true)
            charCount = 0
        }

        for (idx, word) in words.enumerated() {
            if let prev = bucket.last, let first = bucket.first {
                let gap = word.start - prev.end
                let dur = word.end - first.start
                let chars = charCount + 1 + word.text.count
                if gap > 0.9 || dur > 12.0 || chars > 180 {
                    flush(endIdxExclusive: idx)
                    startIdx = idx
                }
            }
            bucket.append(word)
            charCount += (bucket.count == 1 ? 0 : 1) + word.text.count
        }
        flush(endIdxExclusive: words.count)
        return segments
    }

    private static func buildWordGroups(from words: [TimedWord], chunkSize: Int = 30) -> [WordChunkGroup] {
        guard !words.isEmpty else { return [] }
        var groups: [WordChunkGroup] = []
        groups.reserveCapacity((words.count / chunkSize) + 1)
        var i = 0
        while i < words.count {
            let end = min(i + chunkSize, words.count)
            groups.append(WordChunkGroup(id: groups.count, baseIndex: i, words: Array(words[i..<end])))
            i = end
        }
        return groups
    }

    private var metricsHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(entry.sourceName == "Microphone" ? "Microfone" : entry.sourceName,
                  systemImage: entry.sourceName == "Microphone" ? "mic.fill" : "doc.audio")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    summaryMetadata
                    Spacer()
                    Text(entry.createdAt, format: .dateTime.month().day().hour().minute())
                }
                VStack(alignment: .leading, spacing: 4) {
                    summaryMetadata
                    Text(entry.createdAt, format: .dateTime.month().day().hour().minute())
                }
            }
            DisclosureGroup("Detalhes do processamento") {
                Text(
                    String(
                        format: "mel %.0f ms · enc %.0f ms · dec %.0f ms · align %.0f ms · %d tokens · %d palavras",
                        entry.timing.melMs,
                        entry.timing.encoderMs,
                        entry.timing.decoderMs,
                        entry.timing.alignMs,
                        entry.timing.tokenCount,
                        max(entry.wordCount, loadedWords.count)
                    )
                )
                .font(.caption.monospacedDigit())
                .textSelection(.enabled)
            }
            Divider()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var summaryMetadata: some View {
        HStack(spacing: 8) {
            Text(entry.language.studioLabel)
            Text("·")
            Text(entry.quantization.shortLabel)
            Text("·")
            Text(String(format: "%.1fs em %.0f ms (%.0fx RT)", entry.timing.audioSeconds, entry.timing.totalMs, entry.timing.rtfx))
                .monospacedDigit()
        }
    }

    private func formatTimestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private func exportEntry(format: SubtitleExportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        panel.nameFieldStringValue = "sussurro-transcript.\(format.fileExtension)"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            let exportableEntry = HistoryEntry(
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
                words: loadedWords.isEmpty ? entry.words : loadedWords,
                wordCount: max(entry.wordCount, loadedWords.count),
                timing: entry.timing
            )
            let content = SubtitleFormatter.exportString(entry: exportableEntry, format: format)
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                SecurityAuditLog.shared.record(.transcriptExport, outcome: .success, actor: "local-user", origin: "export-\(format.rawValue)")
            } catch {
                SecurityAuditLog.shared.record(.transcriptExport, outcome: .failure, actor: "local-user", origin: "export-\(format.rawValue)")
                exportErrorMessage = error.localizedDescription
            }
        }
    }
}

private struct PlaybackControlsBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let playback: AudioPlaybackModel

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        // Play button and scrubber are sibling glass shapes (never nested), so the
        // container can blend them as one floating control cluster.
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                playPauseControl
                    .keyboardShortcut("p", modifiers: .command)
                    .help(playback.isPlaying ? "Pausar (⌘P)" : "Reproduzir (⌘P)")

                HStack(spacing: 12) {
                    Slider(
                        value: Binding(
                            get: { playback.currentTime },
                            set: { playback.seek(to: $0, autoPlay: false) }
                        ),
                        in: 0...max(0.1, playback.duration)
                    )
                    .accessibilityLabel("Posição da reprodução")
                    .accessibilityValue("\(formatShort(playback.currentTime)) de \(formatShort(playback.duration))")

                    Text("\(formatShort(playback.currentTime)) / \(formatShort(playback.duration))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 94, alignment: .trailing)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
                .playbackChromeSurface(reduceTransparency: reduceTransparency)
            }
        }
    }

    @ViewBuilder
    private var playPauseControl: some View {
        let button = Button(
            playback.isPlaying ? "Pausar" : "Reproduzir",
            systemImage: playback.isPlaying ? "pause.fill" : "play.fill"
        ) {
            playback.togglePlayPause()
        }
        .labelStyle(.iconOnly)
        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        .buttonBorderShape(.circle)
        .controlSize(.large)

        if reduceTransparency {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.glassProminent)
        }
    }

    private func formatShort(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, sec)
        }
        return String(format: "%d:%02d", m, sec)
    }
}

private extension View {
    @ViewBuilder
    func playbackChromeSurface(reduceTransparency: Bool) -> some View {
        if reduceTransparency {
            self
                .background(.regularMaterial, in: .capsule)
                .overlay(Capsule().stroke(.primary.opacity(0.14), lineWidth: 1))
        } else {
            self.glassEffect(.regular, in: .capsule)
        }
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

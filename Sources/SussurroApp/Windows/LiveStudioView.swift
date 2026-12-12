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
                studioControlBar

                switch coordinator.phase {
                case .idle, .result, .error:
                    idleStudioContent
                case let .recording(handsFree, startedAt, livePreview):
                    recordingStudioPanel(handsFree: handsFree, startedAt: startedAt, livePreview: livePreview)
                case .loadingModel:
                    activePipelineCard(
                        progress: TranscriptionProgress(sourceName: "Cohere Metal", stage: .loadingModel),
                        allowCancel: false
                    )
                case let .transcribing(progress):
                    activePipelineCard(progress: progress, allowCancel: true)
                case .polishing:
                    activePipelineCard(
                        progress: TranscriptionProgress(sourceName: "Transcrição", stage: .polishing, decodeFraction: 1.0),
                        allowCancel: true
                    )
                }
            }
            .padding(24)
            .frame(maxWidth: 880)
            .frame(maxWidth: .infinity)
        }
        .alert("Arquivo não suportado", isPresented: $invalidDropAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Arraste um arquivo local de áudio ou vídeo (.m4a, .wav, .mp3, .flac, .aiff, .mp4, .mov).")
        }
    }

    private var studioControlBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                engineStatusPill
                Spacer()
                quickEngineControls
            }
            VStack(alignment: .leading, spacing: 10) {
                engineStatusPill
                quickEngineControls
            }
        }
        .padding(.vertical, 4)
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
        HStack(spacing: 10) {
            Picker("Idioma", selection: $coordinator.settings.language) {
                Text("PT-BR").tag(SupportedLanguage.pt)
                Text("EN").tag(SupportedLanguage.en)
                Text("Automático").tag(SupportedLanguage.auto)
                ForEach(SupportedLanguage.allCases.filter { ![.pt, .en, .auto].contains($0) }) { lang in
                    Text(lang.studioLabel).tag(lang)
                }
            }
            .labelsHidden()
            .frame(width: 118)
            .disabled(coordinator.phase.isBusy)

            Picker("Precisão", selection: $coordinator.settings.quantization) {
                Text("INT4").tag(QuantizationMode.int4)
                Text("Bal.").tag(QuantizationMode.balanced)
                Text("INT8").tag(QuantizationMode.int8)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 210)
            .disabled(coordinator.phase.isBusy || !coordinator.modelFolderStatus.supportsDecoderPrecisionSelection)
            .help("INT4 prioriza velocidade. O modo equilibrado combina 4 e 8 bits. INT8 prioriza precisão.")

            HStack(spacing: 6) {
                Text("Palavras").font(.caption).accessibilityHidden(true)
                Toggle("Palavras", isOn: $coordinator.settings.wordTimestampsEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .fixedSize()
            .disabled(coordinator.phase.isBusy || !coordinator.modelFolderStatus.hasWordTimestamps)
            .help("Sincronizar as palavras com o áudio e gerar legendas SRT ou VTT.")
        }
    }

    @ViewBuilder
    private var idleStudioContent: some View {
        if case let .result(entry, outcome) = coordinator.phase {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(outcome.badgeText) · \(entry.sourceName)")
                        .font(.callout.weight(.semibold))
                    Text(String(format: "%.1fs transcritos em %.0f ms (%.0fx RT)", entry.timing.audioSeconds, entry.timing.totalMs, entry.timing.rtfx))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Abrir Transcrição") {
                    onSelectHistoryEntry(entry)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(14)
            .background(Color.green.opacity(0.08), in: .rect(cornerRadius: 12))
        } else if case let .error(message) = coordinator.phase {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.callout)
                Spacer()
                Button("Dispensar") {
                    coordinator.dismissHUD()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(14)
            .background(Color.red.opacity(0.08), in: .rect(cornerRadius: 12))
        }

        dictationSection
        fileDropAction

        if !coordinator.history.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Recentes")
                    .font(.headline)

                VStack(spacing: 8) {
                    ForEach(coordinator.history.prefix(4)) { entry in
                        HStack(spacing: 12) {
                            Button {
                                onSelectHistoryEntry(entry)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.finalText)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    HStack(spacing: 8) {
                                        Text(entry.language.shortBadge)
                                        Text("·")
                                        Text(entry.sourceName)
                                            .lineLimit(1)
                                        Text("·")
                                        Text(formatDuration(entry.timing.audioSeconds))
                                        Spacer()
                                        Text(entry.createdAt, style: .relative)
                                    }
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)

                            Button("Copiar", systemImage: "doc.on.doc") {
                                coordinator.copyEntry(entry)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Copiar texto completo")
                        }
                        .padding(12)
                        .background(.quaternary.opacity(0.28), in: .rect(cornerRadius: 10))
                    }
                }
            }
        }
    }

    private var dictationSection: some View {
        VStack(spacing: 16) {
            VoiceSignal()
                .frame(maxWidth: 540, minHeight: 112, maxHeight: 132)
            if !coordinator.modelFolderStatus.hasRequiredWeights && !coordinator.engineStatus.isReady {
                Text("Escolha um modelo para começar")
                    .font(.title2.bold())
                Button("Abrir ajustes", systemImage: "gearshape", action: openSettingsWindow)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            } else {
                Button {
                    coordinator.startRecording(handsFree: true)
                } label: {
                    Label("Ditar", systemImage: "mic.fill")
                        .font(.headline)
                        .frame(minWidth: 122, minHeight: 24)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Text(coordinator.settings.dictationHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
    }

    private var fileDropAction: some View {
        Button {
            if let url = AudioFilePicker.pickMediaFile() {
                coordinator.transcribeFile(url: url)
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "waveform.badge.plus")
                    .font(.title)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Transcrever um arquivo")
                        .font(.headline)
                    Text("Solte um áudio ou vídeo aqui ou escolha um arquivo.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "folder")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(18)
            .background(Color.accentColor.opacity(isDropTargeted ? 0.14 : 0.045), in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.38),
                                  style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .help("Escolher arquivo de áudio ou vídeo (⌘O)")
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
                    Text(handsFree ? "Gravando · Mãos livres" : "Gravando · Tecla pressionada")
                        .font(.headline)
                }

                Spacer()

                TimelineView(.periodic(from: startedAt, by: 0.25)) { context in
                    let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                    Text(String(format: "%d:%02d", elapsed / 60, elapsed % 60))
                        .font(.title3.monospacedDigit().weight(.semibold))
                }
            }

            VoiceSignal(levels: coordinator.audioLevels)
                .frame(height: 126)

            if let livePreview, !livePreview.isEmpty {
                Text(livePreview)
                    .font(.title2)
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 10))
            }

            HStack(spacing: 12) {
                Button("Parar e Transcrever", systemImage: "stop.fill") {
                    coordinator.stopRecording()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)

                Button("Cancelar", systemImage: "xmark") {
                    coordinator.cancelRecording()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(20)
        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))
    }

    private func activePipelineCard(progress: TranscriptionProgress, allowCancel: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                ProgressView()
                    .controlSize(.small)

                VStack(alignment: .leading, spacing: 2) {
                    Text(progress.sourceName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(stageDetailLabel(progress))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if allowCancel {
                    Button("Cancelar", systemImage: "xmark.circle") {
                        coordinator.cancelTranscription()
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }
            }

            ProgressView(value: progress.fractionCompleted, total: 1.0)
                .progressViewStyle(.linear)

            stagePipelinePills(current: progress.stage)

            HStack(spacing: 12) {
                metricBox(
                    title: "Progresso",
                    value: String(format: "%.0f%%", progress.fractionCompleted * 100.0),
                    subtitle: progress.totalChunks > 1
                        ? "bloco \(progress.completedChunks)/\(progress.totalChunks)"
                        : progress.stage.displayLabel
                )
                metricBox(
                    title: "Áudio Processado",
                    value: progress.totalAudioSeconds > 0
                        ? "\(formatDuration(progress.processedAudioSeconds)) / \(formatDuration(progress.totalAudioSeconds))"
                        : "Preparando",
                    subtitle: "\(coordinator.settings.quantization.shortLabel) · \(coordinator.settings.language.shortBadge)"
                )
                metricBox(
                    title: "Velocidade",
                    value: progress.speedRTFX > 0 ? String(format: "%.0f× RT", progress.speedRTFX) : "—",
                    subtitle: progress.elapsedInferenceSeconds > 0
                        ? String(format: "%.1fs GPU", progress.elapsedInferenceSeconds)
                        : "Aguardando"
                )
                metricBox(
                    title: "Tempo Restante",
                    value: progress.estimatedRemainingSeconds.map { formatDuration($0) } ?? "Calculando…",
                    subtitle: "\(progress.wordCount) palavras"
                )
            }

            if !progress.partialText.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Transcrição em Tempo Real")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Toggle("Acompanhar fim", isOn: $autoScrollStream)
                            .toggleStyle(.switch)
                            .controlSize(.small)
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
        .background(.quaternary.opacity(0.22), in: .rect(cornerRadius: 14))
    }

    private func stagePipelinePills(current: TranscriptionStage) -> some View {
        let stages: [(TranscriptionStage, String)] = [
            (.decoding, "Decodificando"),
            (.transcribing, "Transcrevendo"),
            (.polishing, "Polindo"),
            (.saving, "Salvando"),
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
        .accessibilityLabel("Etapa atual: \(current.displayLabel)")
    }

    private func metricBox(title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.monospacedDigit().weight(.semibold))
                .lineLimit(1)
            Text(subtitle)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private func stageDetailLabel(_ progress: TranscriptionProgress) -> String {
        switch progress.stage {
        case .loadingModel:
            return "Carregando pesos e compilando kernels Metal…"
        case .decoding:
            return String(format: "Convertendo faixa de áudio para 16 kHz (%.0f%%)…", progress.decodeFraction * 100.0)
        case .transcribing:
            if progress.totalChunks > 1 {
                return "Bloco \(progress.completedChunks) de \(progress.totalChunks) concluído"
            }
            return "Executando inferência Cohere Metal…"
        case .polishing:
            return "Refinando pontuação e formatação com Apple Intelligence…"
        case .saving:
            return "Persistindo histórico e timestamps…"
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

    private func formatTimingMs(_ ms: Double) -> String {
        if ms >= 1000 {
            return String(format: "%.1fs", ms / 1000.0)
        }
        return String(format: "%.0f ms", ms)
    }
}

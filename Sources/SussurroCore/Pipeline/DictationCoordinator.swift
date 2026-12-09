import AppKit
import AVFoundation
import Foundation
import Observation

public enum DictationPhase: Equatable, Sendable {
    case idle
    case loadingModel
    case recording(handsFree: Bool, startedAt: Date, livePreview: String?)
    case transcribing(sourceName: String)
    case polishing
    case result(HistoryEntry, PasteOutcome)
    case error(String)

    public var isHUDVisible: Bool {
        switch self {
        case .idle: false
        default: true
        }
    }

    public var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .loadingModel, .recording, .transcribing, .polishing: true
        case .idle, .result, .error: false
        }
    }
}

public enum AppNavigationRoute: Equatable, Sendable {
    case history
    case settings
}

@MainActor
@Observable
public final class DictationCoordinator {
    public var phase: DictationPhase = .idle
    public var audioLevels: [Float] = Array(repeating: 0.05, count: 12)
    public var engineStatus: EngineStatus = .unloaded
    public var modelFolderStatus: ModelFolderStatus
    public var foundationModelsAvailability: FoundationModelsAvailability
    public var inputDevices: [AudioInputDevice] = []
    public var history: [HistoryEntry] = []
    public var settings: AppSettings {
        didSet {
            settings.save()
            handleSettingsChanged(from: oldValue, to: settings)
        }
    }

    public var micAuthorized: Bool = false
    public var accessibilityTrusted: Bool = false
    public var pttMonitorActive: Bool = false
    public var carbonHotKeyActive: Bool = false
    public var isTestingMic: Bool = false
    public var selectedHistoryID: UUID?

    public var onRequestOpenRoute: ((AppNavigationRoute) -> Void)?

    private let engine: any TranscriptionEngine
    private let captureEngine: AudioCaptureEngine
    private let historyStore: HistoryStore
    private let hotKeyManager = CarbonHotKeyManager()
    private let pttMonitor = ModifierPTTMonitor()

    private var keepWarmTask: Task<Void, Never>?
    private var livePreviewTask: Task<Void, Never>?
    private var hudDismissTask: Task<Void, Never>?
    private var idleUnloadTask: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var pipelineGeneration: UInt64 = 0
    private var hasBootstrapped = false

    public init(
        engine: (any TranscriptionEngine)? = nil,
        captureEngine: AudioCaptureEngine = AudioCaptureEngine(),
        historyStore: HistoryStore = HistoryStore(),
        settings: AppSettings = AppSettings.load()
    ) {
        self.engine = engine ?? CohereMetalActor()
        self.captureEngine = captureEngine
        self.historyStore = historyStore
        self.settings = settings
        self.modelFolderStatus = CohereMetalActor.inspectModelFolder()
        self.foundationModelsAvailability = FoundationModelsPolisher.availability()
        self.history = historyStore.loadEntries()
        self.selectedHistoryID = history.first?.id
    }

    public func bootstrap() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        refreshDevices()
        refreshPermissions()
        configureTriggers()

        Task {
            await warmUpEngine()
        }
    }

    public func warmUpEngine() async {
        modelFolderStatus = CohereMetalActor.inspectModelFolder()
        guard modelFolderStatus.hasRequiredWeights else {
            engineStatus = .missingModel(path: modelFolderStatus.folderURL.path)
            return
        }
        engineStatus = .loading
        do {
            try await engine.warmUp(quantization: settings.quantization, encoder: settings.encoderPreference)
            engineStatus = await engine.status()
        } catch {
            engineStatus = await engine.status()
        }
    }

    public func reloadEngine() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            guard let self else { return }
            await self.engine.unload()
            guard !Task.isCancelled else { return }
            await self.warmUpEngine()
        }
    }

    public func refreshDevices() {
        inputDevices = AudioDeviceManager.listInputDevices()
    }

    public func refreshPermissions() {
        micAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibilityTrusted = TextInjector.isAccessibilityTrusted()
        foundationModelsAvailability = FoundationModelsPolisher.availability()
        configureTriggers()
    }

    public func requestMicrophoneAccess() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        micAuthorized = granted
        return granted
    }

    public func requestAccessibilityAccess() {
        TextInjector.requestAccessibilityPrompt()
        Task {
            try? await Task.sleep(for: .seconds(1))
            refreshPermissions()
        }
    }

    public func configureTriggers() {
        if settings.carbonHotKeyEnabled {
            carbonHotKeyActive = hotKeyManager.register(keyCode: settings.carbonKeyCode, modifiers: settings.carbonModifiers) { [weak self] in
                self?.toggleRecording()
            }
        } else {
            hotKeyManager.unregister()
            carbonHotKeyActive = false
        }

        pttMonitor.configure(
            key: settings.modifierPTTKey,
            doubleTapHandsFree: settings.doubleTapHandsFree
        ) { [weak self] action in
            self?.handlePTTAction(action)
        }
        pttMonitorActive = pttMonitor.isActive
    }

    public func toggleRecording() {
        if phase.isRecording {
            stopRecording()
        } else {
            startRecording(handsFree: true)
        }
    }

    public func startRecording(handsFree: Bool) {
        if isTestingMic {
            stopMicTest()
        }
        guard !phase.isBusy else { return }
        hudDismissTask?.cancel()
        idleUnloadTask?.cancel()

        let auth = AVCaptureDevice.authorizationStatus(for: .audio)
        if auth == .notDetermined {
            Task {
                let granted = await requestMicrophoneAccess()
                if granted {
                    startRecording(handsFree: handsFree)
                } else {
                    showTransientError("Microphone permission is required.")
                }
            }
            return
        }
        guard auth == .authorized else {
            showTransientError("Enable Microphone access for Sussurro in System Settings.")
            return
        }

        do {
            try captureEngine.start(pinnedDeviceUID: settings.pinnedInputDeviceUID) { [weak self] levels in
                Task { @MainActor [weak self] in
                    self?.audioLevels = levels
                }
            }
            playCue(named: "Tink")
            pipelineGeneration &+= 1
            phase = .recording(handsFree: handsFree, startedAt: Date(), livePreview: nil)
            startKeepWarmLoop()
            if settings.livePreviewEnabled {
                startLivePreviewLoop(handsFree: handsFree)
            }
        } catch {
            showTransientError(error.localizedDescription)
        }
    }

    public func stopRecording() {
        guard case .recording = phase else { return }
        stopRecordingLoops()
        let captured = captureEngine.stop()
        audioLevels = Array(repeating: 0.05, count: 12)
        playCue(named: "Pop")
        pttMonitor.resetState()

        guard captured.durationSeconds >= 0.25, captured.peakLevel >= 0.0025 else {
            phase = .idle
            scheduleIdleUnloadIfConfigured()
            return
        }

        let gen = pipelineGeneration
        Task {
            await finalizeTranscription(
                samples: captured.samples,
                sourceName: "Microphone",
                shouldPaste: true,
                saveAudioSamples: settings.saveAudioInHistory ? captured.samples : nil,
                generation: gen
            )
        }
    }

    public func cancelRecording() {
        guard phase.isRecording else { return }
        stopRecordingLoops()
        captureEngine.cancel()
        audioLevels = Array(repeating: 0.05, count: 12)
        pttMonitor.resetState()
        pipelineGeneration &+= 1
        phase = .idle
        scheduleIdleUnloadIfConfigured()
    }

    public func startMicTest() {
        guard !phase.isBusy, !isTestingMic else { return }
        let auth = AVCaptureDevice.authorizationStatus(for: .audio)
        guard auth == .authorized else { return }
        do {
            try captureEngine.start(pinnedDeviceUID: settings.pinnedInputDeviceUID) { [weak self] levels in
                Task { @MainActor [weak self] in
                    self?.audioLevels = levels
                }
            }
            isTestingMic = true
        } catch {
            isTestingMic = false
        }
    }

    public func stopMicTest() {
        guard isTestingMic else { return }
        captureEngine.cancel()
        audioLevels = Array(repeating: 0.05, count: 12)
        isTestingMic = false
    }

    public func pasteLast() {
        guard !phase.isBusy else { return }
        guard let latest = history.first else {
            showTransientError("No transcripts in history yet.")
            return
        }
        let outcome = TextInjector.inject(
            latest.finalText,
            autoPaste: settings.autoPasteEnabled,
            restoreDelayMs: settings.restoreClipboardDelayMs
        )
        phase = .result(latest, outcome)
        scheduleHUDDismiss(after: .seconds(1.8))
    }

    public func pasteEntry(_ entry: HistoryEntry) {
        guard !phase.isBusy else { return }
        let outcome = TextInjector.inject(
            entry.finalText,
            autoPaste: true,
            restoreDelayMs: settings.restoreClipboardDelayMs
        )
        phase = .result(entry, outcome)
        scheduleHUDDismiss(after: .seconds(1.8))
    }

    public func copyEntry(_ entry: HistoryEntry) {
        ClipboardManager.writeText(entry.finalText, transient: false)
    }

    public func transcribeFile(url: URL) {
        guard !phase.isBusy else { return }
        hudDismissTask?.cancel()
        idleUnloadTask?.cancel()
        pipelineGeneration &+= 1
        let gen = pipelineGeneration

        Task {
            let sourceName = url.lastPathComponent
            phase = .transcribing(sourceName: sourceName)
            do {
                let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url)
                await finalizeTranscription(
                    samples: samples,
                    sourceName: sourceName,
                    shouldPaste: false,
                    saveAudioSamples: settings.saveAudioInHistory ? samples : nil,
                    generation: gen
                )
                onRequestOpenRoute?(.history)
            } catch {
                guard gen == pipelineGeneration else { return }
                showTransientError(error.localizedDescription)
            }
        }
    }

    public func transcribeFileDirect(url: URL, language: SupportedLanguage) async throws -> String {
        let result = try await engine.transcribeFile(
            url: url,
            language: language,
            mode: settings.transcriptMode,
            timestamps: false,
            quantization: settings.quantization,
            encoder: settings.encoderPreference
        )
        engineStatus = await engine.status()
        return ReplacementDictionary.apply(result.text, rules: settings.replacementRules)
    }

    public func clipURL(for entry: HistoryEntry) -> URL? {
        historyStore.clipURL(for: entry.audioFileName)
    }

    public func deleteHistoryEntry(_ id: UUID) {
        if let idx = history.firstIndex(where: { $0.id == id }) {
            let removed = history.remove(at: idx)
            historyStore.removeAudioIfPresent(for: removed)
            let snapshot = history
            let maxEntries = settings.maxHistoryEntries
            Task {
                await historyStore.saveEntriesAsync(snapshot, maxEntries: maxEntries)
            }
            if selectedHistoryID == id {
                selectedHistoryID = history.first?.id
            }
        }
    }

    public func clearHistory() {
        history.removeAll()
        selectedHistoryID = nil
        let maxEntries = settings.maxHistoryEntries
        Task {
            historyStore.clearAllAudio()
            await historyStore.saveEntriesAsync([], maxEntries: maxEntries)
        }
    }

    /// Validates and routes incoming `sussurro://` URLs as untrusted IPC input.
    public func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "sussurro" else { return }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return }
        guard url.path.isEmpty || url.path == "/", url.query == nil else { return }

        switch host {
        case "toggle":
            guard settings.urlAutomationEnabled else { return }
            toggleRecording()
        case "start":
            guard settings.urlAutomationEnabled else { return }
            startRecording(handsFree: true)
        case "stop":
            guard settings.urlAutomationEnabled else { return }
            stopRecording()
        case "cancel":
            guard settings.urlAutomationEnabled else { return }
            cancelRecording()
        case "paste-last":
            guard settings.urlAutomationEnabled, settings.allowURLPasteLast else { return }
            pasteLast()
        case "history":
            onRequestOpenRoute?(.history)
        case "settings":
            onRequestOpenRoute?(.settings)
        case "hud-demo":
            let allowDemo: Bool = {
                #if DEBUG
                return true
                #else
                return ProcessInfo.processInfo.environment["SUSSURRO_ALLOW_HUD_DEMO"] == "1"
                #endif
            }()
            guard allowDemo else { return }
            showVisualDemoHUD()
        default:
            break
        }
    }

    public func showVisualDemoHUD() {
        guard !phase.isBusy else { return }
        hudDismissTask?.cancel()
        let demoLevels: [Float] = [0.22, 0.48, 0.72, 0.90, 0.65, 0.84, 0.56, 0.78, 0.94, 0.61, 0.39, 0.25]
        audioLevels = demoLevels
        phase = .recording(
            handsFree: true,
            startedAt: Date().addingTimeInterval(-6.4),
            livePreview: settings.livePreviewEnabled
                ? "Testando o Sussurro em português do Brasil com Liquid Glass."
                : nil
        )
    }

    public func dismissHUD() {
        hudDismissTask?.cancel()
        if !phase.isRecording {
            phase = .idle
        }
    }

    // MARK: - Private pipeline

    private func handlePTTAction(_ action: PTTAction) {
        switch action {
        case .none:
            break
        case .startPTT:
            startRecording(handsFree: false)
        case .stopPTT:
            stopRecording()
        case .cancelPTT:
            cancelRecording()
        case .startHandsFree:
            startRecording(handsFree: true)
        case .stopHandsFree:
            stopRecording()
        }
    }

    private func finalizeTranscription(
        samples: [Float],
        sourceName: String,
        shouldPaste: Bool,
        saveAudioSamples: [Float]?,
        generation: UInt64
    ) async {
        let language = settings.language
        let mode = settings.transcriptMode
        let quantization = settings.quantization
        let encoder = settings.encoderPreference
        let polishMode = settings.polishMode
        let rules = settings.replacementRules

        phase = .transcribing(sourceName: sourceName)
        do {
            let result = try await engine.transcribe(
                samples: samples,
                language: language,
                mode: mode,
                timestamps: true,
                quantization: quantization,
                encoder: encoder
            )
            engineStatus = await engine.status()
            guard generation == pipelineGeneration else { return }

            let replaced = ReplacementDictionary.apply(result.text, rules: rules)
            let finalText: String
            if polishMode != .off && FoundationModelsPolisher.availability().isAvailable {
                phase = .polishing
                let polished = await FoundationModelsPolisher.polish(replaced, mode: polishMode, language: language)
                guard generation == pipelineGeneration else { return }
                finalText = ReplacementDictionary.apply(polished, rules: rules)
            } else {
                finalText = replaced
            }

            let entryID = UUID()
            var savedFileName: String?
            if let saveAudioSamples, !saveAudioSamples.isEmpty {
                let dest = historyStore.newClipDestination(id: entryID, ext: "wav")
                if (try? await AudioCaptureEngine.writeWAVAsync(samples: saveAudioSamples, to: dest.url)) != nil {
                    savedFileName = dest.fileName
                }
            }

            let entry = HistoryEntry(
                id: entryID,
                createdAt: Date(),
                rawText: result.text,
                finalText: finalText,
                language: language,
                mode: mode,
                polishMode: polishMode,
                quantization: quantization,
                sourceName: sourceName,
                audioFileName: savedFileName,
                words: result.words,
                timing: result.timing
            )

            // Persist-before-paste invariant: transcript can never vanish even if paste fails.
            history.insert(entry, at: 0)
            if history.count > settings.maxHistoryEntries {
                let overflow = history.dropFirst(settings.maxHistoryEntries)
                for item in overflow { historyStore.removeAudioIfPresent(for: item) }
                history = Array(history.prefix(settings.maxHistoryEntries))
            }
            let snapshot = history
            let maxEntries = settings.maxHistoryEntries
            Task {
                await historyStore.saveEntriesAsync(snapshot, maxEntries: maxEntries)
            }
            selectedHistoryID = entry.id

            let outcome: PasteOutcome
            if shouldPaste {
                outcome = TextInjector.inject(
                    finalText,
                    autoPaste: settings.autoPasteEnabled,
                    restoreDelayMs: settings.restoreClipboardDelayMs
                )
            } else {
                outcome = .copiedOnly
            }

            guard generation == pipelineGeneration else { return }
            phase = .result(entry, outcome)
            scheduleHUDDismiss(after: .seconds(1.8))
            scheduleIdleUnloadIfConfigured()
        } catch {
            engineStatus = await engine.status()
            guard generation == pipelineGeneration else { return }
            showTransientError(error.localizedDescription)
            scheduleIdleUnloadIfConfigured()
        }
    }

    private func startKeepWarmLoop() {
        keepWarmTask?.cancel()
        keepWarmTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self, self.phase.isRecording else { break }
                await self.engine.keepWarm()
            }
        }
    }

    private func startLivePreviewLoop(handsFree: Bool) {
        livePreviewTask?.cancel()
        livePreviewTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(650))
                guard !Task.isCancelled, let self, case let .recording(hf, startedAt, _) = self.phase else { break }
                let snapshot = self.captureEngine.snapshotSamples()
                guard snapshot.count >= 7_200 else { continue }
                let previewRes = try? await self.engine.transcribe(
                    samples: snapshot,
                    language: self.settings.language,
                    mode: self.settings.transcriptMode,
                    timestamps: false,
                    quantization: self.settings.quantization,
                    encoder: self.settings.encoderPreference
                )
                if let raw = previewRes?.text, !raw.isEmpty, self.phase.isRecording {
                    let clean = ReplacementDictionary.apply(raw, rules: self.settings.replacementRules)
                    self.phase = .recording(handsFree: hf, startedAt: startedAt, livePreview: clean)
                }
            }
        }
    }

    private func stopRecordingLoops() {
        keepWarmTask?.cancel()
        keepWarmTask = nil
        livePreviewTask?.cancel()
        livePreviewTask = nil
    }

    private func scheduleHUDDismiss(after duration: Duration) {
        hudDismissTask?.cancel()
        hudDismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, !self.phase.isRecording else { return }
            self.phase = .idle
        }
    }

    private func scheduleIdleUnloadIfConfigured() {
        idleUnloadTask?.cancel()
        let minutes = settings.idleUnloadMinutes
        guard minutes > 0 else { return }
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, let self, !self.phase.isRecording else { return }
            await self.engine.unload()
            self.engineStatus = await self.engine.status()
        }
    }

    private func showTransientError(_ message: String) {
        phase = .error(message)
        scheduleHUDDismiss(after: .seconds(3.2))
    }

    private func playCue(named soundName: String) {
        guard settings.audioCuesEnabled else { return }
        if let sound = NSSound(named: NSSound.Name(soundName)) {
            sound.volume = 0.25
            sound.play()
        }
    }

    private func handleSettingsChanged(from old: AppSettings, to new: AppSettings) {
        if old.modifierPTTKey != new.modifierPTTKey ||
            old.doubleTapHandsFree != new.doubleTapHandsFree ||
            old.carbonHotKeyEnabled != new.carbonHotKeyEnabled ||
            old.carbonKeyCode != new.carbonKeyCode ||
            old.carbonModifiers != new.carbonModifiers {
            configureTriggers()
        }
        if old.quantization != new.quantization || old.encoderPreference != new.encoderPreference {
            reloadEngine()
        }
    }
}

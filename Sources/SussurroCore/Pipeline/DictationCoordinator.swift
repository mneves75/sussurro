#if os(macOS)
import AppKit
import Carbon.HIToolbox
#endif
import AVFoundation
import Foundation
import Observation

public enum DictationPhase: Equatable, Sendable {
    case idle
    case loadingModel
    case recording(handsFree: Bool, startedAt: Date, livePreview: String?)
    case transcribing(TranscriptionProgress)
    case polishing
    case result(HistoryEntry, PasteOutcome)
    case error(String)

    public var isHUDVisible: Bool {
        if case .idle = self { return false }
        return true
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

    public var activeProgress: TranscriptionProgress? {
        if case let .transcribing(progress) = self { return progress }
        return nil
    }

    /// What the HUD animates on. The live preview text changes about twice a second, and a spring
    /// restarted at each change never settles, so the text is left out.
    public var hudAnimationKey: DictationPhase {
        guard case let .recording(handsFree, startedAt, _) = self else { return self }
        return .recording(handsFree: handsFree, startedAt: startedAt, livePreview: nil)
    }
}

public enum AppNavigationRoute: Equatable, Sendable {
    case history
    case settings
}

#if os(macOS)
@MainActor
@Observable
public final class DictationCoordinator {
    public var phase: DictationPhase = .idle
    public var audioLevels: [Float] = Array(repeating: 0.05, count: 12)
    public var engineStatus: EngineStatus = .unloaded
    public var modelFolderStatus: ModelFolderStatus
    public var loadedEngineInfo: LoadedEngineInfo?
    public var foundationModelsAvailability: FoundationModelsAvailability
    public var inputDevices: [AudioInputDevice] = []
    public var history: [HistoryEntry] = []
    public var totalClipsBytes: Int64 = 0
    public var settings: AppSettings {
        didSet {
            handleSettingsChanged(from: oldValue, to: settings)
            scheduleSettingsSave()
        }
    }

    public var micAuthorized: Bool = false
    public var accessibilityTrusted: Bool = false
    public var pttMonitorActive: Bool = false
    public var carbonHotKeyActive: Bool = false
    public var isTestingMic: Bool = false
    public var selectedHistoryID: UUID?
    public var showingLiveStudio: Bool = true
    public var lastClipCommittedEntryID: UUID?
    public var companionServerRunning: Bool = false
    public var companionListeningPort: UInt16 = 0
    public var companionPairingJSON: String = ""
    public var localOpenAIAPIRunning: Bool = false
    public var localOpenAIAPIListeningPort: UInt16 = 0
    public var pendingDictionarySuggestion: DictionaryCorrectionSuggestion?
    public var lastPasteVerificationVerdict: PasteVerificationVerdict?
    public var cloudSyncStatus: CloudSyncStatus = .disabled
    public var isInstallingCoreML: Bool = false
    public private(set) var isRemovingCoreML: Bool = false
    public var coreMLInstallStatus: String = ""
    public var isInstallingKirinki: Bool = false
    public private(set) var isRemovingKirinki: Bool = false
    public var kirinkiInstallStatus: String = ""
    public var isDictationActive: Bool {
        phase.isBusy || lifecycle.state.phase.isBusy || isDrainingStop || isDirectTranscribing
    }
    public private(set) var livePreviewTranscript: LivePreviewTranscript?
    public private(set) var isLiveAFMRefining: Bool = false
#if os(macOS)
    public private(set) var activeCaretAnchor: CaretAnchor?
#endif

    public var onRequestOpenRoute: ((AppNavigationRoute) -> Void)?

    private let engine: any TranscriptionEngine
    private let captureEngine: AudioCaptureEngine
    private let historyStore: HistoryStore
    public private(set) var pasteShortcutActive = false
    private let pasteShortcut = CarbonHotKeyManager(id: 2)
    private let hotKeyManager = CarbonHotKeyManager()
    private let pttMonitor = ModifierPTTMonitor()
    private let companionServer: CompanionServer
    private let localAPIServer: CompanionServer
    private var companionRevision = 0
    private var localAPIRevision = 0
    private let cloudSyncActor = SussurroCloudSyncActor()
    private let correctionMonitor = PostPasteCorrectionMonitor()
    private let liveAFMRefiner = FoundationModelsLiveRefiner()
    private let systemAudioMuter = SystemAudioMuter()

    private var lifecycle = DictationLifecycleMachine()
    private var keepWarmTask: Task<Void, Never>?
    private var livePreviewTask: Task<Void, Never>?
    private var retiringPreviewTask: Task<Void, Never>?
    private var liveAFMTask: Task<Void, Never>?
    private var lastAFMInput: String = ""
    private var lastAFMOutput: String = ""
    private var activeTranscriptionTask: Task<Void, Never>?
    private var pendingMicRequest: UUID?
    private var pendingCaptureWaitTask: Task<Void, Never>?
    private var stopDrainTask: Task<Void, Never>?
    private var hudDismissTask: Task<Void, Never>?
    private var suggestionDismissTask: Task<Void, Never>?
    private var idleUnloadTask: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var settingsSaveTask: Task<Void, Never>?
    private var historyLoadTask: Task<Void, Never>?
    private var recordingFocus: DeliveryFocus?
    private var recordingContext: DictationContextSnapshot?
    private var microphoneSession: MicrophoneSession?
    private var livePreviewStabilizer = LivePreviewStabilizer()
    private var forcePolishCurrentRecording = false
    private var isDrainingStop = false
    private var isDirectTranscribing = false
    private var cachedCues: [String: NSSound] = [:]
    private var lastURLCommandTime: ContinuousClock.Instant?
    private var hasBootstrapped = false

    public init(
        engine: (any TranscriptionEngine)? = nil,
        captureEngine: AudioCaptureEngine = AudioCaptureEngine(),
        historyStore: HistoryStore = HistoryStore(),
        settings: AppSettings = AppSettings.load()
    ) {
        let resolvedEngine = engine ?? SussurroEngineRouter(
            variant: settings.modelVariant,
            metalFolderURL: CohereMetalActor.defaultModelFolder(
                for: settings.modelVariant == .nanoCoreML ? .nano : settings.modelVariant
            )
        )
        self.engine = resolvedEngine
        self.captureEngine = captureEngine
        self.historyStore = historyStore
        self.settings = settings
        self.companionServer = CompanionServer(engine: resolvedEngine)
        self.localAPIServer = CompanionServer(engine: resolvedEngine)
        self.modelFolderStatus = SussurroEngineRouter.inspectModelFolder(for: settings.modelVariant)
        self.foundationModelsAvailability = FoundationModelsPolisher.availability()
    }

    public func bootstrap() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        AccessibilityTimeoutGuard.configureSystemWideTimeout()
        refreshDevices()
        refreshPermissions()
        configureTriggers()

        if settings.companionServerEnabled {
            Task { [weak self] in await self?.applyCompanionServerSettings() }
        }
        if settings.localOpenAIAPIEnabled {
            Task { [weak self] in await self?.applyLocalAPISettings() }
        }

        historyLoadTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await self.historyStore.loadEntries()
            let bytes = await self.historyStore.totalClipsBytes()
            guard !Task.isCancelled else { return }
            if self.history.isEmpty {
                self.history = loaded
            } else {
                let existingIDs = Set(self.history.map(\.id))
                let merged = self.history + loaded.filter { !existingIDs.contains($0.id) }
                self.history = Array(merged.prefix(self.settings.maxHistoryEntries))
            }
            self.totalClipsBytes = bytes
            if self.selectedHistoryID == nil {
                self.selectedHistoryID = self.history.first?.id
            }
        }

        Task { [weak self] in
            await self?.warmUpEngine()
        }
    }

    public var activeModelFolderURL: URL {
        SussurroEngineRouter.defaultModelFolder(for: settings.modelVariant)
    }

    public func warmUpEngine() async {
        let variant = settings.modelVariant
        let folderURL = activeModelFolderURL
        modelFolderStatus = SussurroEngineRouter.inspectModelFolder(for: variant)
        await engine.configure(variant: variant, folderURL: folderURL)
        await engine.setBeamSearchEnabled(settings.beamSearchEnabled)
        await engine.setPreferKirinkiForEnglish(settings.preferKirinkiForEnglish)
        engineStatus = .loading
        await prepareEngine()
        guard modelFolderStatus.hasRequiredWeights else {
            loadedEngineInfo = nil
            engineStatus = .missingModel(path: modelFolderStatus.folderURL.path)
            return
        }
        do {
            try await engine.warmUp(quantization: settings.quantization, encoder: settings.encoderPreference)
            engineStatus = await engine.status()
            loadedEngineInfo = await engine.loadedEngineInfo()
            _ = lifecycle.send(.completeEngineReload)
        } catch {
            engineStatus = await engine.status()
            loadedEngineInfo = await engine.loadedEngineInfo()
        }
    }

    private func prepareEngine() async {
        await engine.prepare(for: settings.language, quantization: settings.quantization, encoder: settings.encoderPreference)
    }

    public func reloadEngine() {
        let effects = lifecycle.send(.requestEngineReload)
        guard effects.contains(.reloadEngine) else { return }
        performEngineReload()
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
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.refreshPermissions()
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

        if settings.pasteLastShortcutEnabled {
            pasteShortcutActive = pasteShortcut.register(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | cmdKey)) { [weak self] in
                guard let self, let latest = self.history.first else { return }
                self.pasteEntry(latest)
            }
        } else {
            pasteShortcut.unregister()
            pasteShortcutActive = false
        }

        pttMonitor.configure(
            key: settings.modifierPTTKey,
            doubleTapHandsFree: settings.doubleTapHandsFree,
            escapeCancelsRecording: settings.escapeCancelsRecording,
            onEscapeCancel: { [weak self] in
                guard let self, self.phase.isRecording else { return }
                self.cancelRecording()
            }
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

    public func toggleRecordingWithPolish() {
        if phase.isRecording {
            stopRecording()
        } else {
            startRecording(handsFree: true, forcePolish: true)
        }
    }

    /// `forcePolish` is bound to this recording only once capture actually starts, so a rejected start
    /// (busy, permission denied, lifecycle refusal) can never leak forced polishing into the next dictation.
    public func startRecording(handsFree: Bool, forcePolish: Bool = false) {
        pendingCaptureWaitTask?.cancel()
        pendingCaptureWaitTask = nil
        if isTestingMic {
            stopMicTest()
        }
        guard !phase.isBusy, !lifecycle.state.phase.isBusy, !isDrainingStop, !isRemovingCoreML, !isRemovingKirinki else { return }
        if captureEngine.hasPendingRetirements {
            pendingCaptureWaitTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.captureEngine.prepareForNextCapture()
                guard !Task.isCancelled else { return }
                self.pendingCaptureWaitTask = nil
                self.startRecording(handsFree: handsFree, forcePolish: forcePolish)
            }
            return
        }
        hudDismissTask?.cancel()
        idleUnloadTask?.cancel()
        stopDrainTask?.cancel()
        stopDrainTask = nil
        correctionMonitor.cancel()
        suggestionDismissTask?.cancel()
        pendingDictionarySuggestion = nil
        lastPasteVerificationVerdict = nil

        let auth = AVCaptureDevice.authorizationStatus(for: .audio)
        pendingMicRequest = nil
        if auth == .notDetermined {
            let request = UUID()
            pendingMicRequest = request
            Task { [weak self] in
                guard let self else { return }
                let granted = await self.requestMicrophoneAccess()
                guard self.pendingMicRequest == request else { return }
                self.pendingMicRequest = nil
                if granted {
                    self.startRecording(handsFree: handsFree, forcePolish: forcePolish)
                } else {
                    self.showTransientError("Microphone permission is required.")
                }
            }
            return
        }
        guard auth == .authorized else {
            showTransientError("Enable Microphone access for Sussurro in System Settings.")
            return
        }

        let capturedContext = DictationContextSnapshot.captureFrontmost()
        let capturedFocus = DeliveryFocus.capture(expectedPID: capturedContext.frontmostPID)
        let caretAnchor = CaretAnchorLocator.captureFocusedCaretAnchor(expectedPID: capturedContext.frontmostPID)
        let isClamshellClosed = ClamshellDetector.isClamshellClosed()
        let availableUIDs = Set(AudioDeviceManager.listInputDevices().map(\.uid))
        let effectiveDeviceUID = ClamshellDetector.resolveInputDeviceUID(
            pinnedUID: settings.pinnedInputDeviceUID,
            clamshellUID: settings.clamshellInputDeviceUID,
            isClamshellClosed: isClamshellClosed,
            availableUIDs: availableUIDs
        )

        beginRecording(handsFree: handsFree, forcePolish: forcePolish, context: capturedContext,
                       focus: capturedFocus, caretAnchor: caretAnchor) { interruption, levels in
            try captureEngine.start(pinnedDeviceUID: effectiveDeviceUID, onInterruption: interruption, onLevels: levels)
        }
    }

    typealias OpenMicrophone = (_ interruption: @escaping @Sendable () -> Void,
                                _ levels: @escaping @Sendable ([Float]) -> Void) throws -> Void

    func beginRecording(handsFree: Bool, forcePolish: Bool, context capturedContext: DictationContextSnapshot,
                        focus capturedFocus: DeliveryFocus?, caretAnchor: CaretAnchor?, open: OpenMicrophone) {
        let effects = lifecycle.send(.startRecording)
        guard effects.contains(.startCapture) else { return }
        forcePolishCurrentRecording = forcePolish
        if effects.contains(.cancelReloadTask) {
            reloadTask?.cancel()
            reloadTask = nil
        }

        livePreviewStabilizer.reset()
        livePreviewTranscript = nil
        liveAFMTask?.cancel()
        liveAFMTask = nil
        lastAFMInput = ""
        lastAFMOutput = ""
        isLiveAFMRefining = false

        if settings.livePreviewEnabled,
           settings.liveAFMPreviewEnabled,
           FoundationModelsPolisher.availability().isAvailable {
            let liveMode = effectiveLivePolishMode(for: capturedContext)
            let language = settings.language
            let refiner = liveAFMRefiner
            Task {
                await refiner.reset()
                await refiner.prewarm(language: language, mode: liveMode)
            }
        }

        do {
            let session = try startMicrophone(open: open)
            systemAudioMuter.muteIfNeeded(enabled: settings.muteOutputWhileRecording)
            playCue(named: "Tink")
            recordingContext = capturedContext
            recordingFocus = capturedFocus
            activeCaretAnchor = caretAnchor
            phase = .recording(handsFree: handsFree, startedAt: Date(), livePreview: nil)
            startKeepWarmLoop()
            // After an idle unload or a language change the engine loads while the user speaks, not after.
            Task {
                await engine.prepare(for: session.settings.language, quantization: session.settings.quantization,
                                     encoder: session.settings.encoderPreference)
            }
            if settings.livePreviewEnabled {
                startLivePreviewLoop(settings: session.settings)
            }
        } catch {
            systemAudioMuter.restoreIfNeeded()
            forcePolishCurrentRecording = false
            _ = lifecycle.send(.cancelRecording)
            recordingContext = nil
            recordingFocus = nil
            activeCaretAnchor = nil
            livePreviewTranscript = nil
            showTransientError(error.localizedDescription)
        }
    }

    @discardableResult
    private func startMicrophone(open: OpenMicrophone) throws -> MicrophoneSession {
        let session = MicrophoneSession(settings: settings)
        try open({ [weak self] in
            session.interrupt()
            Task { @MainActor [weak self] in
                guard let self, self.microphoneSession === session else { return }
                if self.isTestingMic {
                    self.stopMicTest()
                } else {
                    self.stopRecording()
                }
            }
        }) { [weak self] levels in
            Task { @MainActor [weak self] in
                guard let self, self.microphoneSession === session else { return }
                self.audioLevels = levels
            }
        }
        microphoneSession = session
        return session
    }

    public func stopRecording() {
        pendingMicRequest = nil
        pendingCaptureWaitTask?.cancel()
        pendingCaptureWaitTask = nil
        guard case .recording = phase, !isDrainingStop else { return }
        stopRecordingLoops()
        let gen = lifecycle.state.generation
        let focus = recordingFocus
        let capturedContext = recordingContext
        let tailDrainMs = microphoneSession?.wasInterrupted == true ? 0 : settings.pttTailDrainMs
        playCue(named: "Pop")

        if tailDrainMs > 0 {
            isDrainingStop = true
            stopDrainTask?.cancel()
            stopDrainTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let captured = await self.captureEngine.stopWithTailDrain(maxDrainMs: tailDrainMs)
                guard !Task.isCancelled,
                      gen == self.lifecycle.state.generation,
                      case .recording = self.phase else { return }
                self.isDrainingStop = false
                self.stopDrainTask = nil
                self.completeStopRecording(
                    captured: captured,
                    focus: focus,
                    context: capturedContext
                )
            }
        } else {
            let captured = captureEngine.stop()
            completeStopRecording(
                captured: captured,
                focus: focus,
                context: capturedContext
            )
        }
    }

    private func completeStopRecording(
        captured: CapturedAudio,
        focus: DeliveryFocus?,
        context: DictationContextSnapshot?
    ) {
        systemAudioMuter.restoreIfNeeded()
        guard let session = microphoneSession else { return }
        microphoneSession = nil
        let interruptedName = preferPortugueseUI ? "Microfone interrompido" : "Microphone interrupted"
        let sourceName = session.wasInterrupted ? interruptedName : "Microphone"
        let forcePolish = forcePolishCurrentRecording
        forcePolishCurrentRecording = false
        recordingFocus = nil
        recordingContext = nil
        audioLevels = Array(repeating: 0.05, count: 12)
        pttMonitor.resetState()

        switch AudioCaptureEngine.classifyCapture(durationSeconds: captured.durationSeconds, peakLevel: captured.peakLevel) {
        case .shortTap:
            let effects = lifecycle.send(.stopRecordingSilent)
            activeCaretAnchor = nil
            phase = .idle
            applyPostIdleEffects(effects)
            return
        case .sustainedDigitalSilence:
            let effects = lifecycle.send(.stopRecordingSilent)
            activeCaretAnchor = nil
            showTransientError("Microphone silent — check input device or mute switch.")
            applyPostIdleEffects(effects)
            return
        case .speech:
            break
        }

        let effects = lifecycle.send(.stopRecordingSpeech)
        guard effects.contains(.runTranscription(generation: lifecycle.state.generation)) else { return }
        let gen = lifecycle.state.generation
        let initialProgress = TranscriptionProgress(
            sourceName: sourceName,
            stage: .transcribing,
            startedAt: Date(),
            completedChunks: 0,
            totalChunks: 1,
            processedAudioSeconds: 0,
            totalAudioSeconds: captured.durationSeconds,
            decodeFraction: 1.0
        )
        phase = .transcribing(initialProgress)

        activeTranscriptionTask?.cancel()
        activeTranscriptionTask = Task { [weak self] in
            await self?.finalizeTranscription(
                samples: captured.samples,
                sourceName: sourceName,
                sourceFileURL: nil,
                microphone: session,
                focus: focus,
                context: context,
                forcePolish: forcePolish,
                saveAudioSamples: self?.settings.saveAudioInHistory == true ? captured.samples : nil,
                generation: gen
            )
        }
    }

    public func cancelTranscription() {
        switch phase {
        case .transcribing, .polishing:
            break
        default:
            return
        }
        activeTranscriptionTask?.cancel()
        activeTranscriptionTask = nil
        let effects = lifecycle.send(.cancelTranscription)
        activeCaretAnchor = nil
        phase = .idle
        applyPostIdleEffects(effects)
    }

    public func showLiveStudio() {
        showingLiveStudio = true
        onRequestOpenRoute?(.history)
    }

    public func loadWords(for entry: HistoryEntry) async -> [TimedWord] {
        if !entry.words.isEmpty {
            return entry.words
        }
        return await historyStore.loadWords(for: entry.id)
    }

    /// Called from `applicationWillTerminate`: never leave the user's output muted after quitting mid-dictation.
    public func restoreSystemAudioForTermination() {
        systemAudioMuter.restoreIfNeeded()
    }

    public func cancelRecording() {
        cancelRecording(preserveTap: false)
    }

    private func cancelRecording(preserveTap: Bool) {
        pendingMicRequest = nil
        pendingCaptureWaitTask?.cancel()
        pendingCaptureWaitTask = nil
        guard phase.isRecording else { return }
        systemAudioMuter.restoreIfNeeded()
        forcePolishCurrentRecording = false
        stopDrainTask?.cancel()
        stopDrainTask = nil
        isDrainingStop = false
        stopRecordingLoops()
        microphoneSession = nil
        captureEngine.cancel()
        recordingFocus = nil
        recordingContext = nil
        audioLevels = Array(repeating: 0.05, count: 12)
        if !preserveTap { pttMonitor.resetState() }
        let effects = lifecycle.send(.cancelRecording)
        activeCaretAnchor = nil
        phase = .idle
        applyPostIdleEffects(effects)
    }

    public func acceptPendingDictionarySuggestion() {
        guard let suggestion = pendingDictionarySuggestion else { return }
        let alreadyExists = settings.replacementRules.contains {
            $0.find.lowercased() == suggestion.heard.lowercased() && $0.replace == suggestion.corrected
        }
        if !alreadyExists {
            settings.replacementRules.append(
                ReplacementRule(find: suggestion.heard, replace: suggestion.corrected)
            )
            flushPendingSettingsSave()
        }
        pendingDictionarySuggestion = nil
        suggestionDismissTask?.cancel()
    }

    public func dismissPendingDictionarySuggestion() {
        pendingDictionarySuggestion = nil
        suggestionDismissTask?.cancel()
    }

    public func startMicTest() {
        pendingCaptureWaitTask?.cancel()
        pendingCaptureWaitTask = nil
        guard !phase.isBusy, !isTestingMic else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        if captureEngine.hasPendingRetirements {
            pendingCaptureWaitTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.captureEngine.prepareForNextCapture()
                guard !Task.isCancelled else { return }
                self.pendingCaptureWaitTask = nil
                self.startMicTest()
            }
            return
        }
        let effects = lifecycle.send(.startMicTest)
        guard effects.contains(.startCapture) else { return }
        do {
            try startMicrophone { interruption, levels in
                try captureEngine.start(pinnedDeviceUID: settings.pinnedInputDeviceUID,
                                        onInterruption: interruption, onLevels: levels)
            }
            isTestingMic = true
        } catch {
            _ = lifecycle.send(.stopMicTest)
            isTestingMic = false
        }
    }

    public func stopMicTest() {
        pendingCaptureWaitTask?.cancel()
        pendingCaptureWaitTask = nil
        guard isTestingMic else { return }
        _ = lifecycle.send(.stopMicTest)
        microphoneSession = nil
        captureEngine.cancel()
        audioLevels = Array(repeating: 0.05, count: 12)
        isTestingMic = false
    }

    public func pasteLast() {
        guard !phase.isBusy else { return }
        if history.isEmpty, let historyLoadTask {
            Task { [weak self] in
                await historyLoadTask.value
                self?.pasteLastLoaded()
            }
            return
        }
        pasteLastLoaded()
    }

    public func pasteLastAsync() async -> String {
        if let historyLoadTask {
            await historyLoadTask.value
        } else if history.isEmpty {
            let loaded = await historyStore.loadEntries()
            history = loaded
            totalClipsBytes = await historyStore.totalClipsBytes()
            if selectedHistoryID == nil { selectedHistoryID = loaded.first?.id }
        }
        pasteLastLoaded()
        return history.first?.preferredTranscript ?? ""
    }

    private func pasteLastLoaded() {
        guard !phase.isBusy else { return }
        guard let latest = history.first else {
            showTransientError("No transcripts in history yet.")
            return
        }
        let outcome = TextInjector.inject(
            latest.preferredTranscript,
            autoPaste: settings.autoPasteEnabled,
            restoreDelayMs: settings.restoreClipboardDelayMs,
            directAXInsertion: settings.directAXInsertionEnabled,
            autoSubmitKey: settings.autoSubmitKey
        )
        phase = .result(latest, outcome)
        scheduleHUDDismiss(after: .seconds(1.8))
    }

    public func pasteEntry(_ entry: HistoryEntry) {
        guard !phase.isBusy else { return }
        let outcome = TextInjector.inject(
            entry.preferredTranscript,
            autoPaste: true,
            restoreDelayMs: settings.restoreClipboardDelayMs,
            directAXInsertion: settings.directAXInsertionEnabled
        )
        phase = .result(entry, outcome)
        scheduleHUDDismiss(after: .seconds(1.8))
    }

    public func copyEntry(_ entry: HistoryEntry) {
        ClipboardManager.writeText(entry.preferredTranscript, transient: false)
    }

    public func transcribeFile(url: URL) {
        guard !isRemovingCoreML, !isRemovingKirinki else { return }
        if isTestingMic { stopMicTest() }
        let effects = lifecycle.send(.startFileTranscribe)
        guard effects.contains(.runTranscription(generation: lifecycle.state.generation)) else { return }
        if effects.contains(.cancelReloadTask) {
            reloadTask?.cancel()
            reloadTask = nil
        }

        hudDismissTask?.cancel()
        idleUnloadTask?.cancel()
        let gen = lifecycle.state.generation
        let sourceName = url.lastPathComponent
        let startedAt = Date()
        showingLiveStudio = true
        phase = .transcribing(TranscriptionProgress(
            sourceName: sourceName,
            stage: .decoding,
            startedAt: startedAt,
            decodeFraction: 0.02
        ))
        onRequestOpenRoute?(.history)

        activeTranscriptionTask?.cancel()
        activeTranscriptionTask = Task { [weak self] in
            guard let self else { return }
            do {
                let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url) { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        guard let self,
                              gen == self.lifecycle.state.generation,
                              case .transcribing = self.phase else { return }
                        self.phase = .transcribing(TranscriptionProgress(
                            sourceName: sourceName,
                            stage: .decoding,
                            startedAt: startedAt,
                            decodeFraction: fraction
                        ))
                    }
                }
                try Task.checkCancellation()
                await self.finalizeTranscription(
                    samples: samples,
                    sourceName: sourceName,
                    sourceFileURL: url,
                    microphone: nil,
                    focus: nil,
                    saveAudioSamples: self.settings.saveAudioInHistory ? samples : nil,
                    generation: gen
                )
                if gen == self.lifecycle.state.generation {
                    self.onRequestOpenRoute?(.history)
                }
            } catch is CancellationError {
                guard gen == self.lifecycle.state.generation else { return }
                let cancelEffects = self.lifecycle.send(.cancelTranscription)
                self.phase = .idle
                self.applyPostIdleEffects(cancelEffects)
            } catch {
                guard gen == self.lifecycle.state.generation else { return }
                let errEffects = self.lifecycle.send(.finishTranscribeError(generation: gen))
                self.showTransientError(error.localizedDescription)
                self.applyPostIdleEffects(errEffects)
            }
        }
    }

    public func transcribeFileDirect(url: URL, language: SupportedLanguage) async throws -> String {
        guard !phase.isBusy, !lifecycle.state.phase.isBusy, !isDirectTranscribing, !isRemovingCoreML, !isRemovingKirinki else {
            throw AudioCaptureError.alreadyRecording
        }
        isDirectTranscribing = true
        defer { isDirectTranscribing = false }
        let result = try await engine.transcribeFile(
            url: url,
            language: language,
            mode: settings.transcriptMode,
            timestamps: false,
            quantization: settings.quantization,
            encoder: settings.encoderPreference
        )
        engineStatus = await engine.status()
        return ReplacementDictionary.apply(result.text, rules: settings.replacementRules, vocabulary: settings.personalVocabulary)
    }

    public func clipURL(for entry: HistoryEntry) async -> URL? {
        await historyStore.clipURL(for: entry.audioFileName)
    }

    public func deleteHistoryEntry(_ id: UUID) {
        guard let idx = history.firstIndex(where: { $0.id == id }) else { return }
        let removed = history.remove(at: idx)
        settings.entryTombstones.append(SyncTombstone(id: id))
        let snapshot = history
        let maxEntries = settings.maxHistoryEntries
        if selectedHistoryID == id {
            selectedHistoryID = history.first?.id
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.historyStore.deleteEntryAndSave(removed, remaining: snapshot, maxEntries: maxEntries)
                self.totalClipsBytes = await self.historyStore.totalClipsBytes()
            } catch {
                self.settings.entryTombstones.removeAll { $0.id == id }
                self.history = await self.historyStore.loadEntries()
                self.showTransientError("Failed to delete history entry: \(error.localizedDescription)")
            }
        }
    }

    public func clearHistory() {
        historyLoadTask?.cancel()
        let deleted = history.map { SyncTombstone(id: $0.id) }
        settings.entryTombstones += deleted
        history.removeAll()
        selectedHistoryID = nil
        totalClipsBytes = 0
        let maxEntries = settings.maxHistoryEntries
        Task { [weak self] in
            guard let self else { return }
            do {
                do {
                    try await self.historyStore.saveEntries([], maxEntries: maxEntries)
                } catch {
                    let ids = Set(deleted.map(\.id))
                    self.settings.entryTombstones.removeAll { ids.contains($0.id) }
                    throw error
                }
                try await self.historyStore.clearAllAudio()
                await self.historyStore.removeRecoveryCopies()
            } catch {
                self.history = await self.historyStore.loadEntries()
                self.totalClipsBytes = await self.historyStore.totalClipsBytes()
                self.showTransientError("Failed to clear history: \(error.localizedDescription)")
            }
        }
    }

    /// Validates and routes incoming `sussurro://` URLs as untrusted IPC input.
    public func handleIncomingURL(_ url: URL) {
        guard let command = SussurroURLParser.parse(url) else { return }

        if command == .toggle || command == .togglePolish || command == .start || command == .pasteLast {
            let now = ContinuousClock.now
            if let last = lastURLCommandTime, now - last < .milliseconds(150) {
                return
            }
            lastURLCommandTime = now
        }

        switch command {
        case .toggle:
            guard settings.urlAutomationEnabled else { return }
            toggleRecording()
        case .togglePolish:
            guard settings.urlAutomationEnabled else { return }
            toggleRecordingWithPolish()
        case .start:
            guard settings.urlAutomationEnabled else { return }
            startRecording(handsFree: true)
        case .stop:
            guard settings.urlAutomationEnabled else { return }
            stopRecording()
        case .cancel:
            guard settings.urlAutomationEnabled else { return }
            cancelRecording()
        case .pasteLast:
            guard settings.urlAutomationEnabled, settings.allowURLPasteLast else { return }
            pasteLast()
        case .history:
            onRequestOpenRoute?(.history)
        case .settings:
            onRequestOpenRoute?(.settings)
        case .hudDemo:
            let allowDemo: Bool = {
                #if DEBUG
                return true
                #else
                return ProcessInfo.processInfo.environment["SUSSURRO_ALLOW_HUD_DEMO"] == "1"
                #endif
            }()
            guard allowDemo else { return }
            showVisualDemoHUD()
        }
    }

    public func showVisualDemoHUD() {
        guard !phase.isBusy else { return }
        hudDismissTask?.cancel()
        audioLevels = [0.22, 0.48, 0.72, 0.90, 0.65, 0.84, 0.56, 0.78, 0.94, 0.61, 0.39, 0.25]
        activeCaretAnchor = CaretAnchorLocator.captureFocusedCaretAnchor()
        livePreviewTranscript = settings.livePreviewEnabled
            ? LivePreviewTranscript(confirmed: "This is a test for", volatile: "dictation.")
            : nil
        phase = .recording(
            handsFree: true,
            startedAt: Date().addingTimeInterval(-6.4),
            livePreview: settings.livePreviewEnabled
                ? "This is a test for dictation."
                : nil
        )
    }

    public func dismissHUD() {
        hudDismissTask?.cancel()
        if !phase.isRecording {
            _ = lifecycle.send(.dismissHUD)
            activeCaretAnchor = nil
            livePreviewTranscript = nil
            phase = .idle
        }
    }

    public func flushPendingSettingsSave() {
        settingsSaveTask?.cancel()
        settingsSaveTask = nil
        settings.save()
    }

    // MARK: - Private pipeline

    private func handlePTTAction(_ action: PTTAction) {
        switch action {
        case .none:
            break
        case .startPTT:
            startRecording(handsFree: false)
        case .stopPTT, .stopHandsFree:
            stopRecording()
        case .cancelPTT:
            cancelRecording(preserveTap: true)
        case .startHandsFree:
            startRecording(handsFree: true)
        }
    }

    private func finalizeTranscription(
        samples: [Float],
        sourceName: String,
        sourceFileURL: URL?,
        microphone: MicrophoneSession?,
        focus: DeliveryFocus?,
        context: DictationContextSnapshot? = nil,
        forcePolish: Bool = false,
        saveAudioSamples: [Float]?,
        generation: UInt64
    ) async {
        let job = microphone?.settings ?? settings
        let interrupted = microphone?.wasInterrupted == true
        let shouldPaste = microphone != nil && !interrupted
        let language = job.language
        let mode = job.transcriptMode
        let quantization = job.quantization
        let encoder = job.encoderPreference
        let basePolishMode = context?.resolvedPolishMode(defaultMode: settings.polishMode, overrides: settings.appOverrides) ?? settings.polishMode
        let polishMode: PolishMode = (forcePolish && basePolishMode == .off) ? settings.onDemandPolishMode : basePolishMode
        let terminalSingleLine = context?.resolvedTerminalSingleLinePaste(defaultValue: settings.terminalSingleLinePaste, overrides: settings.appOverrides) ?? settings.terminalSingleLinePaste
        let autoSubmitKey = context?.resolvedAutoSubmitKey(defaultKey: settings.autoSubmitKey, overrides: settings.appOverrides) ?? settings.autoSubmitKey
        let timestampsEnabled = job.wordTimestampsEnabled
        let rules = job.replacementRules
        let vocabulary = job.personalVocabulary
        let totalAudioSec = Double(samples.count) / 16_000.0

        phase = .transcribing(TranscriptionProgress(
            sourceName: sourceName,
            stage: .transcribing,
            startedAt: Date(),
            completedChunks: 0,
            totalChunks: max(1, Int((totalAudioSec / 30.0).rounded(.up))),
            processedAudioSeconds: 0,
            totalAudioSeconds: totalAudioSec,
            decodeFraction: 1.0
        ))
        do {
            if let retiring = retiringPreviewTask {
                await retiring.value
                retiringPreviewTask = nil
            }
            try Task.checkCancellation()
            let result = try await engine.transcribeStreaming(
                samples: samples,
                sourceName: sourceName,
                language: language,
                mode: mode,
                timestamps: timestampsEnabled,
                quantization: quantization,
                encoder: encoder
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self,
                          generation == self.lifecycle.state.generation,
                          case .transcribing = self.phase else { return }
                    self.phase = .transcribing(progress)
                }
            }
            engineStatus = await engine.status()
            try Task.checkCancellation()
            guard generation == lifecycle.state.generation else { return }

            let replaced = ReplacementDictionary.apply(result.text, rules: rules, vocabulary: vocabulary)
            let postPolishText: String
            let didPolish = polishMode != .off && FoundationModelsPolisher.availability().isAvailable
            if didPolish {
                _ = lifecycle.send(.finishTranscribeToPolish(generation: generation))
                phase = .polishing
                let polished = await FoundationModelsPolisher.polish(replaced, mode: polishMode, language: language, context: context)
                try Task.checkCancellation()
                guard generation == lifecycle.state.generation else { return }
                postPolishText = polished == replaced ? replaced : ReplacementDictionary.apply(polished, rules: rules, vocabulary: vocabulary)
            } else {
                postPolishText = replaced
            }
            let finalText = await TranscriptionHookRunner.apply(postPolishText, enabled: !interrupted && settings.transcriptionHookEnabled)
            try Task.checkCancellation()
            guard generation == lifecycle.state.generation else { return }

            let entryID = UUID()
            let canFastCopy = sourceFileURL.flatMap { Self.canFastImportAudio($0) } == true
            let clipDest: (fileName: String, url: URL)?
            if saveAudioSamples != nil && !(saveAudioSamples?.isEmpty ?? true) {
                if canFastCopy, let ext = sourceFileURL?.pathExtension.lowercased(), !ext.isEmpty {
                    clipDest = historyStore.newClipDestination(id: entryID, ext: ext)
                } else {
                    clipDest = historyStore.newClipDestination(id: entryID, ext: "m4a")
                }
            } else {
                clipDest = nil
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
                audioFileName: clipDest?.fileName,
                words: [],
                wordCount: result.words.count,
                timing: result.timing
            )

            // Persist-before-paste invariant: commit sidecar words & HistoryEntry BEFORE TextInjector.inject.
            if !result.words.isEmpty {
                try? await historyStore.saveWords(result.words, for: entryID)
            }
            guard !Task.isCancelled, generation == lifecycle.state.generation else { return }
            let maxEntries = max(1, settings.maxHistoryEntries)
            let previous = history
            let snapshot = [entry] + previous
            // A delete or sync can run during the save. Never replace its edits on resumption.
            history = Array(snapshot.prefix(maxEntries))
            do {
                try await historyStore.saveEntries(snapshot, maxEntries: maxEntries)
                guard !Task.isCancelled, generation == lifecycle.state.generation else { return }
            } catch {
                if history.elementsEqual(snapshot.prefix(maxEntries)) {
                    history = previous
                } else {
                    history.removeAll { $0.id == entryID }
                }
                guard !Task.isCancelled, generation == lifecycle.state.generation else { return }
                let errEffects = lifecycle.send(.finishTranscribeError(generation: generation))
                if interrupted {
                    let message = preferPortugueseUI
                        ? "Falha ao salvar a gravação interrompida no histórico."
                        : "Could not save the interrupted recording to History."
                    showTransientError("\(message) \(error.localizedDescription)")
                } else {
                    ClipboardManager.writeText(finalText, transient: false)
                    showTransientError("Failed to save history (\(error.localizedDescription)); copied transcript to clipboard.")
                }
                applyPostIdleEffects(errEffects)
                return
            }

            // Copy compatible source file directly (~2 ms) or encode compact M4A clip off the critical path.
            if let saveAudioSamples, let clipDest {
                let fileName = clipDest.fileName
                let tempClipURL = historyStore.clipsDirectory.appendingPathComponent(".tmp-\(entryID.uuidString).m4a")
                Task { [weak self] in
                    guard let self else { return }
                    if canFastCopy, let sourceFileURL,
                       await self.historyStore.importExistingAudioClip(from: sourceFileURL, entryID: entryID) != nil {
                        self.lastClipCommittedEntryID = entryID
                        self.totalClipsBytes = await self.historyStore.totalClipsBytes()
                        return
                    }
                    do {
                        try await AudioCaptureEngine.writeCompressedClipAsync(samples: saveAudioSamples, to: tempClipURL)
                        if await self.historyStore.commitClip(from: tempClipURL, entryID: entryID, fileName: fileName) {
                            self.lastClipCommittedEntryID = entryID
                            self.totalClipsBytes = await self.historyStore.totalClipsBytes()
                        }
                    } catch {
                        try? FileManager.default.removeItem(at: tempClipURL)
                    }
                }
            }

            selectedHistoryID = entry.id
            showingLiveStudio = false

            let outcome: PasteOutcome = shouldPaste
                ? TextInjector.inject(
                    finalText,
                    autoPaste: settings.autoPasteEnabled,
                    restoreDelayMs: settings.restoreClipboardDelayMs,
                    expectedAppPID: context?.frontmostPID,
                    expectedFocus: focus,
                    terminalSingleLinePaste: terminalSingleLine,
                    directAXInsertion: settings.directAXInsertionEnabled,
                    autoSubmitKey: focus == nil ? .off : autoSubmitKey,
                    onVerification: { [weak self] verdict in
                        guard let self else { return }
                        self.lastPasteVerificationVerdict = verdict
                        if verdict.isConfirmed,
                           self.settings.autoLearnDictionaryEnabled,
                           let focus {
                            self.correctionMonitor.beginWatching(
                                focus: focus,
                                pastedText: finalText,
                                existingRulesProvider: { [weak self] in self?.settings.replacementRules ?? [] },
                                onSuggestion: { [weak self] suggestion in
                                    self?.presentDictionarySuggestion(suggestion)
                                }
                            )
                        }
                    }
                )
                : .savedToHistory

            guard generation == lifecycle.state.generation else { return }
            let finishEvent: DictationLifecycleMachine.Event
            if !shouldPaste {
                finishEvent = .finishHistoryOnly(generation: generation)
            } else {
                finishEvent = didPolish ? .finishPolish(generation: generation) : .finishTranscribeDirect(generation: generation)
            }
            let effects = lifecycle.send(finishEvent)
            activeTranscriptionTask = nil
            phase = .result(entry, outcome)
            scheduleHUDDismiss(after: .seconds(1.8))
            applyPostIdleEffects(effects)
            scheduleIdleUnloadIfConfigured()
        } catch is CancellationError {
            guard generation == lifecycle.state.generation else { return }
            let effects = lifecycle.send(.cancelTranscription)
            activeTranscriptionTask = nil
            activeCaretAnchor = nil
            phase = .idle
            applyPostIdleEffects(effects)
            scheduleIdleUnloadIfConfigured()
        } catch {
            engineStatus = await engine.status()
            guard generation == lifecycle.state.generation else { return }
            let effects = lifecycle.send(.finishTranscribeError(generation: generation))
            activeTranscriptionTask = nil
            showTransientError(error.localizedDescription)
            applyPostIdleEffects(effects)
            scheduleIdleUnloadIfConfigured()
        }
    }

    private static func canFastImportAudio(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        let allowed: Set<String> = ["m4a", "mp3", "wav", "aiff", "aif", "aac", "flac", "caf"]
        guard allowed.contains(ext) else { return false }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize else { return false }
        return size > 0 && Int64(size) <= 64 * 1024 * 1024
    }

    private func applyPostIdleEffects(_ effects: [DictationLifecycleMachine.Effect]) {
        if effects.contains(.reloadEngine) || lifecycle.send(.runDeferredReload).contains(.reloadEngine) {
            performEngineReload()
        }
    }

    private func performEngineReload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            guard let self else { return }
            await self.engine.unload()
            guard !Task.isCancelled else { return }
            await self.warmUpEngine()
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

    private func startLivePreviewLoop(settings: AppSettings) {
        livePreviewTask?.cancel()
        let gen = lifecycle.state.generation
        livePreviewTask = Task { [weak self] in
            var lastCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled,
                      let self,
                      gen == self.lifecycle.state.generation,
                      case let .recording(hf, startedAt, _) = self.phase else { break }
                guard let window = self.captureEngine.previewSamples(after: lastCount) else { continue }
                lastCount = window.count
                _ = self.lifecycle.send(.launchLivePreview)
                let previewRes = try? await self.engine.transcribe(
                    samples: window.samples,
                    language: settings.language,
                    mode: settings.transcriptMode,
                    timestamps: false,
                    quantization: settings.quantization,
                    encoder: settings.encoderPreference
                )
                _ = self.lifecycle.send(.finishLivePreview(generation: gen))
                if !Task.isCancelled, let raw = previewRes?.text, !raw.isEmpty,
                   gen == self.lifecycle.state.generation,
                   self.phase.isRecording {
                    let clean = ReplacementDictionary.apply(raw, rules: settings.replacementRules, vocabulary: settings.personalVocabulary)
                    let stabilized = window.count > window.samples.count
                        ? self.livePreviewStabilizer.updateSlidingWindow(with: clean)
                        : self.livePreviewStabilizer.update(with: clean)
                    let displayConfirmed = (!self.lastAFMOutput.isEmpty && stabilized.confirmed == self.lastAFMInput)
                        ? self.lastAFMOutput
                        : stabilized.confirmed
                    let displayTranscript = LivePreviewTranscript(confirmed: displayConfirmed, volatile: stabilized.volatile)
                    self.livePreviewTranscript = displayTranscript
                    self.phase = .recording(handsFree: hf, startedAt: startedAt, livePreview: displayTranscript.fullText)
                    self.scheduleLiveAFMRefinement(
                        confirmed: stabilized.confirmed,
                        volatile: stabilized.volatile,
                        generation: gen,
                        handsFree: hf,
                        startedAt: startedAt
                    )
                }
            }
        }
    }

    private func scheduleLiveAFMRefinement(
        confirmed: String,
        volatile: String,
        generation: UInt64,
        handsFree: Bool,
        startedAt: Date
    ) {
        guard settings.liveAFMPreviewEnabled,
              FoundationModelsPolisher.availability().isAvailable,
              confirmed.count >= 12,
              confirmed != lastAFMInput else {
            return
        }

        lastAFMInput = confirmed
        lastAFMOutput = ""
        liveAFMTask?.cancel()
        isLiveAFMRefining = true
        let refiner = liveAFMRefiner
        let language = microphoneSession?.settings.language ?? settings.language
        let mode = effectiveLivePolishMode(for: recordingContext)
        let context = recordingContext
        let snapshotVolatile = volatile

        liveAFMTask = Task { [weak self] in
            let refined = await refiner.refineConfirmedPrefix(
                confirmed,
                language: language,
                mode: mode,
                context: context
            )
            guard !Task.isCancelled, let self,
                  generation == self.lifecycle.state.generation,
                  self.phase.isRecording else {
                return
            }
            self.isLiveAFMRefining = false
            guard self.livePreviewTranscript?.confirmed == confirmed else { return }
            self.lastAFMOutput = refined
            let currentVolatile = self.livePreviewTranscript?.volatile ?? snapshotVolatile
            let merged = LivePreviewTranscript(confirmed: refined, volatile: currentVolatile)
            self.livePreviewTranscript = merged
            self.phase = .recording(handsFree: handsFree, startedAt: startedAt, livePreview: merged.fullText)
        }
    }

    private func effectiveLivePolishMode(for context: DictationContextSnapshot?) -> PolishMode {
        let resolved = context?.resolvedPolishMode(defaultMode: settings.polishMode, overrides: settings.appOverrides)
            ?? settings.polishMode
        return resolved == .off ? .fixPunctuationAndTerms : resolved
    }

    private func stopRecordingLoops() {
        keepWarmTask?.cancel()
        keepWarmTask = nil
        if let livePreviewTask {
            livePreviewTask.cancel()
            retiringPreviewTask = livePreviewTask
        }
        livePreviewTask = nil
        liveAFMTask?.cancel()
        liveAFMTask = nil
        livePreviewStabilizer.reset()
        livePreviewTranscript = nil
        lastAFMInput = ""
        lastAFMOutput = ""
        isLiveAFMRefining = false
        let refiner = liveAFMRefiner
        Task { await refiner.reset() }
    }

    private func scheduleHUDDismiss(after duration: Duration) {
        hudDismissTask?.cancel()
        hudDismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, !self.phase.isRecording else { return }
            _ = self.lifecycle.send(.dismissHUD)
            self.activeCaretAnchor = nil
            self.phase = .idle
        }
    }

    private func scheduleIdleUnloadIfConfigured() {
        idleUnloadTask?.cancel()
        let minutes = settings.idleUnloadMinutes
        guard minutes > 0 else { return }
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, let self, !self.phase.isBusy else { return }
            await self.engine.unload()
            self.loadedEngineInfo = nil
            self.engineStatus = await self.engine.status()
        }
    }

    private func presentDictionarySuggestion(_ suggestion: DictionaryCorrectionSuggestion) {
        pendingDictionarySuggestion = suggestion
        suggestionDismissTask?.cancel()
        suggestionDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(9))
            guard !Task.isCancelled, let self else { return }
            self.pendingDictionarySuggestion = nil
        }
    }

    private func showTransientError(_ message: String) {
        phase = .error(message)
        scheduleHUDDismiss(after: .seconds(3.2))
    }

    private func playCue(named soundName: String) {
        guard settings.audioCuesEnabled else { return }
        let sound: NSSound?
        if let cached = cachedCues[soundName] {
            sound = cached
        } else if let loaded = NSSound(named: NSSound.Name(soundName)) {
            loaded.volume = 0.25
            cachedCues[soundName] = loaded
            sound = loaded
        } else {
            sound = nil
        }
        sound?.stop()
        sound?.play()
    }

    private func scheduleSettingsSave() {
        settingsSaveTask?.cancel()
        let snapshot = settings
        settingsSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, self != nil else { return }
            snapshot.save()
        }
    }

    private func handleSettingsChanged(from old: AppSettings, to new: AppSettings) {
        if old.modifierPTTKey != new.modifierPTTKey ||
            old.doubleTapHandsFree != new.doubleTapHandsFree ||
            old.pasteLastShortcutEnabled != new.pasteLastShortcutEnabled ||
            old.carbonHotKeyEnabled != new.carbonHotKeyEnabled ||
            old.carbonKeyCode != new.carbonKeyCode ||
            old.carbonModifiers != new.carbonModifiers {
            configureTriggers()
        }
        if old.beamSearchEnabled != new.beamSearchEnabled {
            let enabled = new.beamSearchEnabled
            Task { [weak self] in
                await self?.engine.setBeamSearchEnabled(enabled)
            }
        }
        if old.preferKirinkiForEnglish != new.preferKirinkiForEnglish {
            let enabled = new.preferKirinkiForEnglish
            Task { [weak self] in
                await self?.engine.setPreferKirinkiForEnglish(enabled)
            }
        }
        if old.modelVariant != new.modelVariant || old.quantization != new.quantization || old.encoderPreference != new.encoderPreference {
            modelFolderStatus = SussurroEngineRouter.inspectModelFolder(for: new.modelVariant)
            reloadEngine()
        }
        // Restarting the Companion cancels a pairing code that was already copied, so the API must not cause it.
        if old.companionServerEnabled != new.companionServerEnabled || old.companionServerPort != new.companionServerPort {
            Task { [weak self] in await self?.applyCompanionServerSettings() }
        }
        if old.localOpenAIAPIEnabled != new.localOpenAIAPIEnabled || old.localOpenAIAPIPort != new.localOpenAIAPIPort {
            Task { [weak self] in await self?.applyLocalAPISettings() }
        }
    }

    private func applyCompanionServerSettings() async {
        companionRevision &+= 1
        let revision = companionRevision
        companionPairingJSON = ""
        let port: UInt16
        if settings.companionServerEnabled {
            port = (try? await companionServer.start(port: settings.companionServerPort)) ?? 0
        } else {
            await companionServer.stop()
            port = 0
        }
        guard revision == companionRevision else { return }
        companionListeningPort = port
        companionServerRunning = port > 0
        await regenerateCompanionPairingPayload()
    }

    private func applyLocalAPISettings() async {
        localAPIRevision &+= 1
        let revision = localAPIRevision
        let port: UInt16
        if settings.localOpenAIAPIEnabled {
            port = (try? await localAPIServer.start(
                port: settings.localOpenAIAPIPort, localOpenAIAPIEnabled: true
            )) ?? 0
        } else {
            await localAPIServer.stop()
            port = 0
        }
        guard revision == localAPIRevision else { return }
        localOpenAIAPIListeningPort = port
        localOpenAIAPIRunning = port > 0
    }

    public func regenerateCompanionPairingPayload() async {
        guard companionServerRunning, settings.companionServerEnabled else { return }
        let revision = companionRevision
        let payload = await companionServer.issuePairingPayload(
            host: Host.current().name ?? "localhost",
            tailscaleHost: settings.companionTailscaleHost
        )
        guard revision == companionRevision else { return }
        companionPairingJSON = payload?.encodedJSONString() ?? ""
    }

    public func syncWithICloudNow() async {
        func snapshot() -> SyncSnapshot {
            SyncSnapshot(entries: history, entryTombstones: settings.entryTombstones,
                         rules: settings.replacementRules, ruleTombstones: settings.ruleTombstones)
        }
        let local = snapshot()
        let synced = await cloudSyncActor.sync(local: local, enabled: settings.iCloudSyncEnabled)
        cloudSyncStatus = await cloudSyncActor.status()
        if settings.iCloudSyncEnabled {
            // `local` predates the await: a dictation saved meanwhile must survive the sync (and a failed sync).
            let current = snapshot()
            let merged = CloudSyncMerger.reconcile(
                current: current, syncResult: synced, maxEntries: settings.maxHistoryEntries
            )
            history = merged.entries
            settings.entryTombstones = merged.entryTombstones
            settings.ruleTombstones = merged.ruleTombstones
            settings.replacementRules = merged.rules
            try? await historyStore.saveEntries(merged.entries, maxEntries: settings.maxHistoryEntries)
        }
    }

    private var preferPortugueseUI: Bool {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("pt") == true
    }

    public func downloadCoreMLModel() async {
        guard !isInstallingCoreML else { return }
        let isPT = preferPortugueseUI
        guard !CohereCoreMLModelStore.isUsingOverrideDirectory else {
            coreMLInstallStatus = isPT
                ? "Diretório personalizado (SUSSURRO_COHERE_COREML_DIR) é somente leitura."
                : "Custom directory override (SUSSURRO_COHERE_COREML_DIR) is read-only."
            return
        }
        isInstallingCoreML = true
        coreMLInstallStatus = isPT ? "Preparando download Core ML…" : "Preparing Core ML download…"
        defer { isInstallingCoreML = false }
        do {
            _ = try await CohereCoreMLInstaller.downloadAndInstall(onStage: { [weak self] stage in
                let message = stage.localizedDescription(portuguese: isPT)
                Task { @MainActor in
                    guard let self else { return }
                    self.coreMLInstallStatus = message
                }
            })
            coreMLInstallStatus = isPT
                ? "Modelo Core ML instalado e compilado."
                : "Core ML model installed and compiled."
            modelFolderStatus = SussurroEngineRouter.inspectModelFolder(for: settings.modelVariant)
            reloadEngine()
        } catch {
            if let installError = error as? CohereCoreMLInstaller.InstallError {
                coreMLInstallStatus = installError.localizedDescription(portuguese: isPT)
            } else {
                coreMLInstallStatus = error.localizedDescription
            }
        }
    }

    public func discardPartialCoreMLDownload() async {
        guard !isInstallingCoreML else { return }
        isInstallingCoreML = true
        coreMLInstallStatus = ""
        defer { isInstallingCoreML = false }
        do {
            try await CohereCoreMLInstaller.discardKeptDownload()
        } catch let error as CohereCoreMLInstaller.InstallError {
            coreMLInstallStatus = error.localizedDescription(portuguese: preferPortugueseUI)
        } catch {
            coreMLInstallStatus = error.localizedDescription
        }
    }

    public func removeCoreMLModel() async {
        guard !isInstallingCoreML else { return }
        let isPT = preferPortugueseUI
        guard !isDictationActive else {
            coreMLInstallStatus = isPT
                ? "Finalize a gravação ou transcrição antes de remover o modelo Core ML."
                : "Finish the active recording or transcription before removing the Core ML model."
            return
        }
        guard !CohereCoreMLModelStore.isUsingOverrideDirectory else {
            coreMLInstallStatus = isPT
                ? "Diretório personalizado (SUSSURRO_COHERE_COREML_DIR) é somente leitura."
                : "Custom directory override (SUSSURRO_COHERE_COREML_DIR) is read-only."
            return
        }
        isInstallingCoreML = true
        isRemovingCoreML = true
        defer {
            isRemovingCoreML = false
            isInstallingCoreML = false
        }
        guard await engine.beginModelRemoval(.nanoCoreML) else {
            coreMLInstallStatus = isPT
                ? "Finalize a gravação ou transcrição antes de remover o modelo Core ML."
                : "Finish the active recording or transcription before removing the Core ML model."
            return
        }
        if settings.modelVariant == .nanoCoreML {
            guard !isDictationActive else {
                await engine.endModelRemoval()
                coreMLInstallStatus = isPT
                    ? "Finalize a gravação ou transcrição antes de remover o modelo Core ML."
                    : "Finish the active recording or transcription before removing the Core ML model."
                reloadEngine()
                return
            }
        }
        do {
            try await CohereCoreMLInstaller.removeInstalled()
            coreMLInstallStatus = ""
            modelFolderStatus = SussurroEngineRouter.inspectModelFolder(for: settings.modelVariant)
            await engine.endModelRemoval()
            if settings.modelVariant == .nanoCoreML {
                reloadEngine()
            }
        } catch {
            await engine.endModelRemoval()
            if let installError = error as? CohereCoreMLInstaller.InstallError {
                coreMLInstallStatus = installError.localizedDescription(portuguese: isPT)
            } else {
                coreMLInstallStatus = error.localizedDescription
            }
        }
    }

    public func downloadKirinkiModel() async {
        guard !isInstallingKirinki else { return }
        let isPT = preferPortugueseUI
        guard !KirinkiCoreMLModelStore.isUsingOverrideDirectory else {
            kirinkiInstallStatus = isPT
                ? "Diretório personalizado (SUSSURRO_KIRINKI_COREML_DIR) é somente leitura."
                : "Custom directory override (SUSSURRO_KIRINKI_COREML_DIR) is read-only."
            return
        }
        isInstallingKirinki = true
        kirinkiInstallStatus = isPT ? "Preparando download Kirinki-110M…" : "Preparing Kirinki-110M download…"
        defer { isInstallingKirinki = false }
        do {
            _ = try await KirinkiCoreMLInstaller.downloadAndInstall(onStage: { [weak self] stage in
                let message = stage.localizedDescription(portuguese: isPT)
                Task { @MainActor in
                    guard let self else { return }
                    self.kirinkiInstallStatus = message
                }
            })
            kirinkiInstallStatus = isPT
                ? "Kirinki-110M instalado e pronto."
                : "Kirinki-110M installed and ready."
            modelFolderStatus = SussurroEngineRouter.inspectModelFolder(for: settings.modelVariant)
            reloadEngine()
        } catch {
            if let installError = error as? KirinkiCoreMLInstaller.InstallError {
                kirinkiInstallStatus = installError.localizedDescription(portuguese: isPT)
            } else {
                kirinkiInstallStatus = error.localizedDescription
            }
        }
    }

    public func discardPartialKirinkiDownload() async {
        guard !isInstallingKirinki else { return }
        isInstallingKirinki = true
        kirinkiInstallStatus = ""
        defer { isInstallingKirinki = false }
        do {
            try await KirinkiCoreMLInstaller.discardKeptDownload()
        } catch let error as KirinkiCoreMLInstaller.InstallError {
            kirinkiInstallStatus = error.localizedDescription(portuguese: preferPortugueseUI)
        } catch {
            kirinkiInstallStatus = error.localizedDescription
        }
    }

    public func removeKirinkiModel() async {
        guard !isInstallingKirinki else { return }
        let isPT = preferPortugueseUI
        guard !isDictationActive else {
            kirinkiInstallStatus = isPT
                ? "Finalize a gravação ou transcrição antes de remover o Kirinki-110M."
                : "Finish the active recording or transcription before removing Kirinki-110M."
            return
        }
        guard !KirinkiCoreMLModelStore.isUsingOverrideDirectory else {
            kirinkiInstallStatus = isPT
                ? "Diretório personalizado (SUSSURRO_KIRINKI_COREML_DIR) é somente leitura."
                : "Custom directory override (SUSSURRO_KIRINKI_COREML_DIR) is read-only."
            return
        }
        isInstallingKirinki = true
        isRemovingKirinki = true
        defer {
            isRemovingKirinki = false
            isInstallingKirinki = false
        }
        guard await engine.beginModelRemoval(.kirinki110M) else {
            kirinkiInstallStatus = isPT
                ? "Finalize a gravação ou transcrição antes de remover o Kirinki-110M."
                : "Finish the active recording or transcription before removing Kirinki-110M."
            return
        }
        guard !isDictationActive else {
            await engine.endModelRemoval()
            kirinkiInstallStatus = isPT
                ? "Finalize a gravação ou transcrição antes de remover o Kirinki-110M."
                : "Finish the active recording or transcription before removing Kirinki-110M."
            reloadEngine()
            return
        }
        do {
            try await KirinkiCoreMLInstaller.removeInstalled()
            kirinkiInstallStatus = ""
            modelFolderStatus = SussurroEngineRouter.inspectModelFolder(for: settings.modelVariant)
            await engine.endModelRemoval()
            reloadEngine()
        } catch {
            await engine.endModelRemoval()
            if let installError = error as? KirinkiCoreMLInstaller.InstallError {
                kirinkiInstallStatus = installError.localizedDescription(portuguese: isPT)
            } else {
                kirinkiInstallStatus = error.localizedDescription
            }
        }
    }
}
#endif

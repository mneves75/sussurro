import ActivityKit
import AVFoundation
import Foundation
import SussurroCore
import SwiftUI
import UIKit

@main
struct SussurroIOSApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if model.onboardingCompleted {
                    HexHomeIOSView(model: model)
                } else {
                    OnboardingIOSView(model: model) {
                        model.completeOnboarding()
                    }
                }
            }
            .environment(\.locale, model.uiLanguage.effectiveLocale)
            .onOpenURL { url in
                model.handleIncomingURL(url)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    model.refreshSetupStatus()
                    Task { await model.processSharedInbox() }
                }
            }
            .task {
                await model.bootstrap()
            }
        }
    }
}

@MainActor
@Observable
final class AppModel {
    enum Destination: Hashable {
        case history
        case dictation
        case keyboard
        case privacySync
        case labsDiagnostics
        case modelManager
    }

    var uiLanguage: AppUILanguage = .system
    var selectedLanguage: SupportedLanguage = .pt
    var selectedMode: TranscriptMode = .clean
    var polishMode: PolishMode = .off
    var formatting = DictationFormattingOptions()
    var keyboardPrefs = IOSKeyboardPreferences()
    var companionPreference: CompanionEnginePreference = .auto
    var warmDuration: WarmSessionDuration = .off
    var warmRemainingSeconds: Int = 0
    var replacementRules: [ReplacementRule] = AppSettings.defaultStarterRules
    var personalVocabulary: [String] = []
    var learnedWordsCount: Int = 0
    var pairedCompanion: CompanionPairingRecord?

    var onboardingCompleted: Bool = false
    var micGranted: Bool = false
    var keyboardAdded: Bool = false
    var fullAccessConfirmed: Bool = false
    var fullAccessKnownOff: Bool = false
    let metalStatus: ModelFolderStatus
    let bundledModelSizeMB: Int?
    var bundledModelReady: Bool { metalStatus.hasRequiredWeights }

    var isRecording = false
    /// True from the moment a capture start is requested until the engine is running or the attempt failed; closes the window opened by `await prepareForNextCapture()`.
    private var isStartingCapture = false
    var isTranscribing = false
    var isLiveAFMRefining = false
    var livePreviewTranscript: LivePreviewTranscript?
    var audioLevels: [Float] = Array(repeating: 0.05, count: 14)
    var lastTranscript = ""
    var statusText = ""
    var history: [HistoryEntry] = []
    private var entryTombstones: [SyncTombstone] = []
    private var ruleTombstones: [SyncTombstone] = []
    var handoffBanner: String?
    var showSwipeBackCue = false
    var showSetupSheet = false
    var showAcknowledgementsSheet = false
    var isInstallingCoreML = false
    var isRemovingCoreML = false
    var coreMLInstallMessage = ""
    var coreMLInstalled = CohereCoreMLModelStore.installed() != nil
    var isCoreMLBusyWithDictation: Bool {
        isRecording || isStartingCapture || isTranscribing
    }

    private let captureEngine = AudioCaptureEngine()
    private let historyStore: HistoryStore
    private let bridge = KeyboardBridgeStore()
    private let wal = AudioCaptureWAL(directory: AudioCaptureWAL.defaultDirectory())
    private let keychainStore = CompanionKeychainStore()
    private let companionClient: CompanionClient
    private let metalActor: CohereMetalActor
    private let coreMLActor = CohereCoreMLActor()
    private let appleSpeechActor = AppleSpeechActor()
    private let learnedWordsStore = LearnedWordsStore()
    private let liveAFMRefiner = FoundationModelsLiveRefiner()
    private var livePreviewTask: Task<Void, Never>?
    private var liveAFMTask: Task<Void, Never>?
    private var livePreviewStabilizer = LivePreviewStabilizer()
    private var lastAFMInput: String = ""
    private var lastAFMOutput: String = ""
    private var activeActivityID: String?
    private var activeKeyboardJobID: String?
    private var lastBecameActiveAt: TimeInterval = Date().timeIntervalSince1970
    private var warmSessionEndDate: Date?
    private var warmSessionTask: Task<Void, Never>?
    private var warmRecordingJobID: String?
    private var warmMachine = WarmSessionMachine()
    private var lastProcessedCommandID: String?
    private var setupPollTask: Task<Void, Never>?

    var missingSetupCount: Int {
        var count = 0
        if !micGranted { count += 1 }
        if !keyboardAdded { count += 1 }
        if !fullAccessConfirmed { count += 1 }
        if !bundledModelReady && CohereCoreMLModelStore.installed() == nil { count += 1 }
        return count
    }

    init() {
        // Only the optional Core ML model is installable at runtime.
        let metal = CohereMetalActor.bestAvailableModelFolder()
        metalStatus = metal
        metalActor = CohereMetalActor(folderURL: metal.folderURL)
        bundledModelSizeMB = CohereMetalActor.bundledModelSizeBytes().map { max(1, Int($0 / (1024 * 1024))) }
        let root: URL
        if let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: CohereCoreMLModelStore.appGroupIdentifier
        ) {
            root = container.appendingPathComponent("Sussurro", isDirectory: true)
        } else {
            root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("Sussurro", isDirectory: true)
        }
        self.historyStore = HistoryStore(baseDirectory: root)
        let loadedCompanion = keychainStore.load()
        self.pairedCompanion = loadedCompanion
        self.companionClient = CompanionClient(record: loadedCompanion)

        let defaults = bridge.sharedDefaults ?? .standard
        let savedSettings = AppSettings.load(from: defaults)
        self.selectedLanguage = savedSettings.language
        self.selectedMode = savedSettings.transcriptMode
        self.polishMode = savedSettings.polishMode
        self.entryTombstones = savedSettings.entryTombstones
        self.ruleTombstones = savedSettings.ruleTombstones
        self.replacementRules = savedSettings.replacementRules
        self.personalVocabulary = savedSettings.personalVocabulary
        self.learnedWordsCount = learnedWordsStore.count

        let prefs = IOSKeyboardPreferences.load(from: defaults)
        self.keyboardPrefs = prefs
        self.formatting = prefs.formatting
        self.warmDuration = prefs.warmDuration
        self.uiLanguage = AppUILanguage(rawValue: prefs.uiLanguageCode) ?? .system
        self.companionPreference = CompanionEnginePreference(rawValue: prefs.companionPreferenceRaw) ?? .auto
        self.onboardingCompleted = prefs.onboardingCompleted
            || UserDefaults.standard.bool(forKey: "sussurro.ios.onboardingCompleted")

        refreshSetupStatus()
    }

    func bootstrap() async {
        history = await historyStore.loadEntries()
        refreshSetupStatus()
        await recoverPendingWALIfAny()
        await processSharedInbox()
        if !onboardingCompleted && micGranted && keyboardAdded && fullAccessConfirmed {
            completeOnboarding()
        }
    }

    func completeOnboarding() {
        onboardingCompleted = true
        keyboardPrefs.onboardingCompleted = true
        UserDefaults.standard.set(true, forKey: "sussurro.ios.onboardingCompleted")
        persistSettings()
    }

    func resetOnboarding() {
        onboardingCompleted = false
        keyboardPrefs.onboardingCompleted = false
        UserDefaults.standard.set(false, forKey: "sussurro.ios.onboardingCompleted")
        persistSettings()
    }

    func setUILanguage(_ newValue: AppUILanguage) {
        uiLanguage = newValue
        keyboardPrefs.uiLanguageCode = newValue.rawValue
        persistSettings()
    }

    func persistSettings() {
        let defaults = bridge.sharedDefaults ?? .standard
        var s = AppSettings.load(from: defaults)
        s.language = selectedLanguage
        s.transcriptMode = selectedMode
        s.polishMode = polishMode
        s.entryTombstones = entryTombstones
        s.ruleTombstones = ruleTombstones
        s.replacementRules = replacementRules
        ruleTombstones = s.ruleTombstones
        s.personalVocabulary = personalVocabulary
        // The iOS targets have no iCloud entitlement, so never keep the sync option earlier builds offered.
        s.iCloudSyncEnabled = false
        s.save(to: defaults)

        var prefs = keyboardPrefs
        // This list belongs to the extension and may have changed while the app was suspended.
        prefs.recentEmojis = IOSKeyboardPreferences.load(from: defaults).recentEmojis
        prefs.formatting = formatting
        prefs.warmDuration = warmDuration
        prefs.uiLanguageCode = uiLanguage.rawValue
        prefs.companionPreferenceRaw = companionPreference.rawValue
        prefs.onboardingCompleted = onboardingCompleted
        prefs.save(to: defaults)
        keyboardPrefs = prefs
        bridge.postDarwinNotification(KeyboardBridgeStore.preferencesChangedNotification)
        bridge.postDarwinNotification(KeyboardBridgeStore.presenceChangedNotification)
    }

    // MARK: - Live Setup & Full Access Monitor

    func startSetupMonitoring() {
        refreshSetupStatus()
        guard setupPollTask == nil else { return }
        setupPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { break }
                self.refreshSetupStatus()
            }
        }
    }

    func stopSetupMonitoring() {
        setupPollTask?.cancel()
        setupPollTask = nil
    }

    func refreshSetupStatus() {
        micGranted = AVAudioApplication.shared.recordPermission == .granted
        warmMachine.apply(.updateMicAuthorization(micGranted))

        let presence = bridge.readPresence()
        if let report = presence {
            if report.hasFullAccess {
                fullAccessConfirmed = true
                fullAccessKnownOff = false
            } else if report.updatedAt >= lastBecameActiveAt {
                fullAccessConfirmed = false
                fullAccessKnownOff = true
            }
        }

        let appleKeyboards = UserDefaults.standard.stringArray(forKey: "AppleKeyboards") ?? []
        let activeDescriptions = UITextInputMode.activeInputModes.map { String(describing: $0) }
        keyboardAdded = KeyboardSetupStatus.isKeyboardAdded(
            appleKeyboards: appleKeyboards,
            activeInputModeDescriptions: activeDescriptions,
            presence: presence,
            fullAccessConfirmed: fullAccessConfirmed
        )

        learnedWordsStore.reload()
        learnedWordsCount = learnedWordsStore.count
        coreMLInstalled = CohereCoreMLModelStore.installed() != nil

        if !keyboardAdded {
            lastBecameActiveAt = Date().timeIntervalSince1970
        }
    }

    // MARK: - Dictation & Warm Mic Sessions

    func setWarmDuration(_ newDuration: WarmSessionDuration) {
        warmDuration = newDuration
        persistSettings()
        if newDuration == .off {
            stopWarmSession()
        } else {
            Task { @MainActor in
                await startWarmSessionIfAuthorized(duration: newDuration)
            }
        }
    }

    /// 500 ms at 16 kHz.
    private static let warmIdlePreRollSamples = 8_000
    /// A warm keyboard dictation still open after 5 min has no Stop/Cancel coming (keyboard dismissed or killed
    /// mid-dictation): cancel it so the mic cannot stay open indefinitely.
    private static let warmOrphanAfterSeconds: TimeInterval = 300
    private var warmRecordingStartedAt: Date?
    /// Bumped by `stopWarmSession`; a warm start suspended in `prepareForNextCapture` aborts if it changed.
    private var warmStartGeneration = 0
    private var pendingWarmLevel: Float?

    func startWarmSessionIfAuthorized(duration: WarmSessionDuration) async {
        refreshSetupStatus()
        guard micGranted, let seconds = duration.seconds else { return }
        guard !isStartingCapture, !isRecording else { return }
        isStartingCapture = true
        defer { isStartingCapture = false }
        stopWarmSession()
        let generation = warmStartGeneration

        // The previous capture's retirement deactivates the shared AVAudioSession off-main;
        // activating a new engine before it finishes left the input node silent (dictation
        // worked once per process). Always drain pending retirements before starting again.
        await captureEngine.prepareForNextCapture()
        // Warm was turned off (or restarted) while we were suspended: never open the mic for it.
        guard generation == warmStartGeneration, warmDuration != .off else { return }

        do {
            try captureEngine.start(pinnedDeviceUID: nil) { [weak self] bands in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard generation == self.warmStartGeneration, self.warmRecordingJobID != nil else { return }
                    self.audioLevels = bands
                    self.pendingWarmLevel = max(self.pendingWarmLevel ?? 0, bands.max() ?? 0)
                }
            }
        } catch {
            statusText = error.localizedDescription
            return
        }
        warmMachine.apply(.enableWarm)
        // Idle warm audio is ambient: keep only a short rolling pre-roll so it can never be transcribed later.
        captureEngine.setIdleRetentionLimit(Self.warmIdlePreRollSamples)

        let deadline = Date().addingTimeInterval(seconds)
        warmSessionEndDate = deadline
        warmRemainingSeconds = Int(seconds)
        bridge.writeSnapshot(KeyboardSnapshot(
            state: .ready,
            updatedAt: Date().timeIntervalSince1970,
            warmUntil: deadline.timeIntervalSince1970
        ))

        warmSessionTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let end = self.warmSessionEndDate else { break }
                let remaining = Int(end.timeIntervalSinceNow.rounded(.down))
                // Expiry never strands a keyboard dictation: keep polling until its Stop/Cancel arrives.
                if remaining <= 0, !self.isRecording {
                    self.stopWarmSession()
                    break
                }
                // A capture nobody stops (keyboard dismissed mid-dictation) is cancelled after a bounded grace.
                if self.isRecording, let started = self.warmRecordingStartedAt,
                   -started.timeIntervalSinceNow > Self.warmOrphanAfterSeconds {
                    self.warmMachine.apply(.keyboardCancel)
                    self.captureEngine.discardBufferedSamples()
                    self.isRecording = false
                    self.warmRecordingJobID = nil
                    self.warmRecordingStartedAt = nil
                    await self.endLiveActivity()
                    self.stopWarmSession()
                    break
                }
                self.warmRemainingSeconds = max(0, remaining)
                if let cmd = self.bridge.readCommand(), cmd.id != self.lastProcessedCommandID {
                    self.lastProcessedCommandID = cmd.id
                    await self.handleWarmKeyboardCommand(cmd)
                }
                if let id = self.warmRecordingJobID, let level = self.pendingWarmLevel {
                    self.pendingWarmLevel = nil
                    self.bridge.writeSnapshot(KeyboardSnapshot(
                        state: .recording, jobID: id, warmUntil: end.timeIntervalSince1970, level: level
                    ))
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    func stopWarmSession() {
        warmStartGeneration &+= 1
        warmMachine.apply(.disableOrExpireWarm)
        warmSessionTask?.cancel()
        warmSessionTask = nil
        warmSessionEndDate = nil
        warmRemainingSeconds = 0
        if isRecording, warmRecordingJobID != nil {
            captureEngine.cancel()
            isRecording = false
            warmRecordingJobID = nil
            warmRecordingStartedAt = nil
            audioLevels = Array(repeating: 0.05, count: 14)
            if let id = activeActivityID {
                activeActivityID = nil
                let label = L10n.done(uiLanguage)
                Task { await Self.endActivity(id: id, doneLabel: label) }
            }
        } else if !isRecording {
            _ = captureEngine.stop()
        }
        bridge.writeSnapshot(KeyboardSnapshot(
            state: .ready,
            updatedAt: Date().timeIntervalSince1970,
            warmUntil: nil
        ))
    }

    private func handleWarmKeyboardCommand(_ command: KeyboardCommand) async {
        switch command.kind {
        case .start:
            let age = Date().timeIntervalSince1970 - command.sentAt
            guard !isRecording, !isRemovingCoreML, (-1...5).contains(age), warmMachine.state == .warmIdle else { return }
            warmMachine.apply(.keyboardStart)
            pendingWarmLevel = nil
            // The keyboard started recording at `sentAt`; this poll sees it up to ~150 ms later. Keep only the audio
            // since `sentAt` (bounded by the pre-roll) so the first syllable survives and idle audio does not.
            let lagSamples = Int(max(0, age) * 16_000)
            captureEngine.setIdleRetentionLimit(min(Self.warmIdlePreRollSamples, lagSamples))
            captureEngine.setIdleRetentionLimit(nil)
            warmRecordingJobID = command.jobID
            warmRecordingStartedAt = Date()
            isRecording = true
            statusText = L10n.recordingForKeyboardStatus(uiLanguage)
            bridge.writeSnapshot(KeyboardSnapshot(
                state: .recording,
                jobID: command.jobID,
                updatedAt: Date().timeIntervalSince1970,
                warmUntil: warmSessionEndDate?.timeIntervalSince1970
            ))
            startLiveActivity(jobID: command.jobID)
        case .stop:
            guard isRecording, command.jobID == warmRecordingJobID else { return }
            warmMachine.apply(.keyboardStop)
            let captured = captureEngine.stop()
            isRecording = false
            audioLevels = Array(repeating: 0.05, count: 14)
            let jobID = command.jobID
            warmRecordingJobID = nil
            if !captured.samples.isEmpty {
                await transcribeAndSave(
                    samples: captured.samples,
                    sourceName: L10n.keyboardTitle(uiLanguage),
                    keyboardJobID: jobID,
                    overrideLanguage: command.language,
                    overrideMode: command.mode
                )
            } else {
                bridge.writeSnapshot(KeyboardSnapshot(
                    state: .failed,
                    jobID: jobID,
                    errorMessage: L10n.noSpeechCaptured(uiLanguage),
                    updatedAt: Date().timeIntervalSince1970
                ))
            }
            await endLiveActivity()
            // A Stop that lands after expiry must not open a fresh warm period.
            let stayWarm = warmDuration != .off && (warmSessionEndDate.map { $0 > Date() } ?? false)
            warmMachine.apply(.finishTranscribe(stayWarm: stayWarm))
            if stayWarm {
                await startWarmSessionIfAuthorized(duration: warmDuration)
            } else {
                stopWarmSession()
            }
        case .cancel:
            guard isRecording, command.jobID == warmRecordingJobID else { return }
            warmMachine.apply(.keyboardCancel)
            captureEngine.discardBufferedSamples()
            captureEngine.setIdleRetentionLimit(Self.warmIdlePreRollSamples)
            isRecording = false
            warmRecordingJobID = nil
            await endLiveActivity()
            bridge.writeSnapshot(KeyboardSnapshot(
                state: .ready,
                updatedAt: Date().timeIntervalSince1970,
                warmUntil: warmSessionEndDate?.timeIntervalSince1970
            ))
        }
    }

    func toggleRecording() async {
        if isRecording {
            await stopAndTranscribe()
        } else {
            await startRecording(keyboardJobID: nil)
        }
    }

    func startRecording(keyboardJobID: String?) async {
        guard !isRecording, !isTranscribing, !isStartingCapture, !isRemovingCoreML else { return }
        isStartingCapture = true
        lastTranscript = ""
        defer { isStartingCapture = false }
        if warmSessionTask != nil {
            stopWarmSession()
        }
        await captureEngine.prepareForNextCapture()
        do {
            try captureEngine.start(pinnedDeviceUID: nil) { [weak self] bands in
                Task { @MainActor [weak self] in
                    self?.audioLevels = bands
                }
            }
            activeKeyboardJobID = keyboardJobID
            isRecording = true
            showSwipeBackCue = (keyboardJobID != nil)
            statusText = keyboardJobID == nil
                ? L10n.listeningStatus(uiLanguage)
                : L10n.recordingForKeyboardStatus(uiLanguage)
            startLiveActivity(jobID: keyboardJobID ?? UUID().uuidString)
            startIOSLivePreviewAndAFM(language: selectedLanguage, mode: selectedMode)
        } catch {
            statusText = error.localizedDescription
        }
    }

    func stopAndTranscribe() async {
        guard isRecording else { return }
        stopIOSLivePreviewAndAFM()
        let captured = captureEngine.stop()
        let jobID = activeKeyboardJobID
        activeKeyboardJobID = nil
        isRecording = false
        audioLevels = Array(repeating: 0.05, count: 14)
        guard !captured.samples.isEmpty else {
            statusText = L10n.noSpeechCaptured(uiLanguage)
            await endLiveActivity()
            return
        }

        await transcribeAndSave(samples: captured.samples, sourceName: "iOS Mic", keyboardJobID: jobID)
        await endLiveActivity()
    }

    func importAndTranscribeFile(url: URL) async {
        guard !isRecording, !isTranscribing, !isRemovingCoreML else { return }
        lastTranscript = ""
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        isTranscribing = true
        statusText = L10n.transcribingPill(uiLanguage)
        defer { isTranscribing = false }
        do {
            let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url)
            await transcribeAndSave(samples: samples, sourceName: url.lastPathComponent, keyboardJobID: nil)
        } catch {
            statusText = error.localizedDescription
        }
    }

    @discardableResult
    private func transcribeAndSave(
        samples: [Float],
        sourceName: String,
        keyboardJobID: String?,
        overrideLanguage: SupportedLanguage? = nil,
        overrideMode: TranscriptMode? = nil
    ) async -> Bool {
        let lang = overrideLanguage ?? selectedLanguage
        let mode = overrideMode ?? selectedMode
        lastTranscript = ""
        isTranscribing = true
        statusText = L10n.transcribingPill(uiLanguage)
        await updateLiveActivity(label: L10n.transcribingPill(uiLanguage), isRecording: false)
        defer { isTranscribing = false }

        do {
            let result = try await transcribeBestAvailable(samples: samples, language: lang, mode: mode, timestamps: true)
            guard let finalText = await formattedTranscript(result.text, language: lang) else {
                statusText = L10n.noSpeechCaptured(uiLanguage)
                return false
            }

            let entryID = UUID()
            let clipDest = historyStore.newClipDestination(id: entryID, ext: "m4a")
            let entry = HistoryEntry(
                id: entryID,
                rawText: result.text,
                finalText: finalText,
                language: lang,
                mode: mode,
                polishMode: polishMode,
                quantization: .int4,
                sourceName: sourceName,
                audioFileName: clipDest.fileName,
                words: result.words,
                timing: result.timing
            )
            // Zero-Vanishing-Text: persist BEFORE updating handoff snapshot / pasteboard
            history = try await historyStore.prepend(entry, maxEntries: 200)
            lastTranscript = finalText
            persistSettings()

            // Only a dictation the keyboard started is handed back to it. A dictation made in the app (or an import)
            // stays in history: publishing it would let the keyboard type it into whatever app it opens in next.
            if let keyboardJobID {
                bridge.writeSnapshot(KeyboardSnapshot(
                    state: .ready,
                    jobID: keyboardJobID,
                    transcript: finalText,
                    updatedAt: Date().timeIntervalSince1970,
                    warmUntil: warmSessionEndDate?.timeIntervalSince1970
                ))
                bridge.postDarwinNotification(KeyboardBridgeStore.snapshotUpdatedNotification)
            }
            statusText = L10n.doneLatency(uiLanguage, ms: result.timing.totalMs)

            let tempClipURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("sussurro-tmp-\(entryID.uuidString).m4a")
            Task { [historyStore] in
                try? await AudioCaptureEngine.writeCompressedClipAsync(samples: samples, to: tempClipURL)
                _ = await historyStore.commitClip(from: tempClipURL, entryID: entryID, fileName: clipDest.fileName)
            }
            return true
        } catch {
            statusText = error.localizedDescription
            return false
        }
    }

    func formattedTranscript(_ text: String, language: SupportedLanguage) async -> String? {
        let replaced = ReplacementDictionary.apply(text, rules: replacementRules, vocabulary: personalVocabulary)
        let styled = DictationStyleFormatter.format(replaced, options: formatting, language: language)
        guard !styled.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard polishMode != .off else { return styled }
        let polished = await FoundationModelsPolisher.polish(styled, mode: polishMode, language: language)
        return polished.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? styled : polished
    }

    private func transcribeBestAvailable(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool = true,
        preview: IOSLivePreview? = nil
    ) async throws -> TranscriptionResult {
        func transcribeOnMac() async throws -> TranscriptionResult {
            try await companionClient.transcribe(
                samples: samples,
                language: language,
                mode: mode,
                timestamps: timestamps,
                quantization: .int4,
                encoder: .gpu
            )
        }

        let localPreview = preview?.prefersLocalCohere(
            preference: companionPreference, paired: pairedCompanion != nil
        ) == true
        if !localPreview, companionPreference != .localOnly, pairedCompanion != nil {
            do {
                let result = try await transcribeOnMac()
                preview?.receivedCompanionText(result.text)
                return result
            } catch {
                try Task.checkCancellation()
                if companionPreference == .companionOnly { throw error }
            }
        }

        // Bundled or locally installed Cohere Transcribe 2.0 Nano (Metal 4 GPU + word timestamps)
        #if !targetEnvironment(simulator)
        if metalStatus.hasRequiredWeights {
            do {
                let result = try await metalActor.transcribe(
                    samples: samples,
                    language: language,
                    mode: mode,
                    timestamps: timestamps && metalStatus.hasWordTimestamps,
                    quantization: .int4,
                    encoder: .gpu
                )
                // Retry empty final results locally, without starting a second recognizer for previews.
                if !timestamps || !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return result
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall through cleanly to Core ML ANE / Apple Speech if Metal 4 cannot run on this device.
            }
        }
        #endif

        if !isRemovingCoreML, CohereCoreMLModelStore.installed() != nil {
            do {
                let result = try await coreMLActor.transcribe(
                    samples: samples,
                    language: language,
                    mode: mode,
                    timestamps: timestamps,
                    quantization: .int8,
                    encoder: .neuralEngine
                )
                if !timestamps || !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return result
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall through cleanly to Apple Speech if Core ML cannot run on this device.
            }
        }

        if localPreview {
            try Task.checkCancellation()
            guard companionPreference != .localOnly, pairedCompanion != nil else {
                throw CompanionClientError.notConfigured
            }
            return try await transcribeOnMac()
        }

        return try await appleSpeechActor.transcribe(
            samples: samples,
            language: language,
            mode: mode,
            timestamps: false,
            quantization: .int8,
            encoder: .neuralEngine
        )
    }

    func recoverPendingWALIfAny() async {
        let pending = wal.pendingJobIDs()
        for jobID in pending {
            if let samples = try? wal.readSamples(jobID: jobID), !samples.isEmpty {
                handoffBanner = "WAL: \(samples.count) samples (\(jobID))."
                guard await transcribeAndSave(samples: samples, sourceName: "WAL Recovery", keyboardJobID: nil) else { continue }
                wal.discard(jobID: jobID)
            }
        }
    }

    func processSharedInbox() async {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: CohereCoreMLModelStore.appGroupIdentifier
        ) else {
            return
        }
        let inbox = container.appendingPathComponent("Inbox", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: inbox,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ), !files.isEmpty else {
            return
        }

        for fileURL in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            do {
                statusText = L10n.transcribingPill(uiLanguage)
                let samples = try await AudioFileDecoder.decode16kMonoFloat(url: fileURL)
                guard await transcribeAndSave(samples: samples, sourceName: fileURL.lastPathComponent, keyboardJobID: nil) else { continue }
                try? FileManager.default.removeItem(at: fileURL)
                handoffBanner = fileURL.lastPathComponent
            } catch {
                handoffBanner = "\(fileURL.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    func loadWords(for entryID: UUID) async -> [TimedWord] {
        await historyStore.loadWords(for: entryID)
    }

    func clipURL(for fileName: String?) async -> URL? {
        await historyStore.clipURL(for: fileName)
    }

    func deleteHistoryEntries(_ entries: [HistoryEntry]) async {
        let ids = Set(entries.map(\.id))
        entryTombstones += ids.map { SyncTombstone(id: $0) }
        do {
            history = try await historyStore.deleteEntries(ids: ids, maxEntries: 200)
            persistSettings()
        } catch {
            entryTombstones.removeAll { ids.contains($0.id) }
            statusText = error.localizedDescription
        }
    }

    func pairCompanion(jsonPayload: String) async -> String {
        guard let payload = CompanionPairingPayload.decode(from: jsonPayload) else {
            return "JSON inválido / Invalid JSON"
        }
        do {
            let record = try await companionClient.pair(
                payload: payload,
                clientDeviceName: ProcessInfo.processInfo.hostName,
                useTLS: payload.certSHA256 != nil
            )
            try keychainStore.save(record)
            pairedCompanion = record
            return record.serverName
        } catch {
            return error.localizedDescription
        }
    }

    func unpairCompanion() {
        try? keychainStore.delete()
        pairedCompanion = nil
        Task { await companionClient.configure(with: nil) }
    }

    func pingCompanion() async -> String {
        do {
            let health = try await companionClient.healthCheck()
            return "\(health.serverName): \(health.status)"
        } catch {
            return error.localizedDescription
        }
    }

    private static let vocabTombstonesKey = "sussurro.ios.vocabularyTombstones"
    /// Lowercased word -> when it was added here; lets a re-added word beat an older deletion during iCloud merge.
    private static let vocabAddedAtKey = "sussurro.ios.vocabularyAddedAt"

    private func loadDateMap(forKey key: String) -> [String: Date] {
        let defaults = bridge.sharedDefaults ?? .standard
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: Date].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveDateMap(_ map: [String: Date], forKey key: String) {
        let defaults = bridge.sharedDefaults ?? .standard
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: key)
        }
    }

    private func loadVocabularyTombstones() -> [String: Date] {
        loadDateMap(forKey: Self.vocabTombstonesKey)
    }

    private func saveVocabularyTombstones(_ tombstones: [String: Date]) {
        saveDateMap(tombstones, forKey: Self.vocabTombstonesKey)
    }

    func addReplacementRule(find: String, replace: String) {
        replacementRules.append(ReplacementRule(find: find, replace: replace))
        persistSettings()
    }

    func removeReplacementRule(id: UUID) {
        replacementRules.removeAll { $0.id == id }
        persistSettings()
    }

    func addVocabularyWord(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !personalVocabulary.contains(where: { $0.lowercased() == trimmed.lowercased() }) else {
            return
        }
        var tombstones = loadVocabularyTombstones()
        tombstones.removeValue(forKey: trimmed.lowercased())
        saveVocabularyTombstones(tombstones)
        var addedAt = loadDateMap(forKey: Self.vocabAddedAtKey)
        addedAt[trimmed.lowercased()] = Date()
        saveDateMap(addedAt, forKey: Self.vocabAddedAtKey)
        personalVocabulary.append(trimmed)
        persistSettings()
    }

    func removeVocabularyWord(_ word: String) {
        let key = word.lowercased()
        var tombstones = loadVocabularyTombstones()
        tombstones[key] = Date()
        saveVocabularyTombstones(tombstones)
        var addedAt = loadDateMap(forKey: Self.vocabAddedAtKey)
        addedAt.removeValue(forKey: key)
        saveDateMap(addedAt, forKey: Self.vocabAddedAtKey)
        personalVocabulary.removeAll { $0.lowercased() == key }
        persistSettings()
    }

    func clearLearnedWords() {
        learnedWordsStore.clearAll()
        learnedWordsCount = 0
        bridge.postDarwinNotification(KeyboardBridgeStore.presenceChangedNotification)
    }

    private func startIOSLivePreviewAndAFM(language: SupportedLanguage, mode: TranscriptMode) {
        stopIOSLivePreviewAndAFM()
        if FoundationModelsPolisher.availability().isAvailable {
            let liveMode = polishMode == .off ? .fixPunctuationAndTerms : polishMode
            let refiner = liveAFMRefiner
            Task {
                await refiner.reset()
                await refiner.prewarm(language: language, mode: liveMode)
            }
        }
        livePreviewTask = Task { @MainActor [weak self] in
            let preview = IOSLivePreview()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, self.isRecording else { break }
                let snap = self.captureEngine.snapshotSamples()
                guard snap.count >= 8_000 else { continue }
                let boundedPreviewSamples = snap.count > 240_000 ? Array(snap.suffix(240_000)) : snap
                guard let res = try? await self.transcribeBestAvailable(
                    samples: boundedPreviewSamples,
                    language: language,
                    mode: mode,
                    timestamps: false,
                    preview: preview
                ),
                      !Task.isCancelled, self.isRecording, !res.text.isEmpty else { continue }
                let clean = ReplacementDictionary.apply(res.text, rules: self.replacementRules, vocabulary: self.personalVocabulary)
                let stabilized = self.livePreviewStabilizer.update(with: clean)
                let confirmedText = (!self.lastAFMOutput.isEmpty && stabilized.confirmed == self.lastAFMInput)
                    ? self.lastAFMOutput
                    : stabilized.confirmed
                self.livePreviewTranscript = LivePreviewTranscript(confirmed: confirmedText, volatile: stabilized.volatile)

                if FoundationModelsPolisher.availability().isAvailable,
                   stabilized.confirmed.count >= 12,
                   stabilized.confirmed != self.lastAFMInput {
                    self.lastAFMInput = stabilized.confirmed
                    self.lastAFMOutput = ""
                    self.liveAFMTask?.cancel()
                    self.isLiveAFMRefining = true
                    let rawConfirmed = stabilized.confirmed
                    let liveMode = self.polishMode == .off ? .fixPunctuationAndTerms : self.polishMode
                    let refiner = self.liveAFMRefiner
                    self.liveAFMTask = Task { @MainActor [weak self] in
                        let refined = await refiner.refineConfirmedPrefix(rawConfirmed, language: language, mode: liveMode)
                        guard !Task.isCancelled, let self, self.isRecording else { return }
                        self.isLiveAFMRefining = false
                        guard self.livePreviewTranscript?.confirmed == rawConfirmed else { return }
                        self.lastAFMOutput = refined
                        let currentVolatile = self.livePreviewTranscript?.volatile ?? stabilized.volatile
                        self.livePreviewTranscript = LivePreviewTranscript(confirmed: refined, volatile: currentVolatile)
                    }
                }
            }
        }
    }

    private func stopIOSLivePreviewAndAFM() {
        livePreviewTask?.cancel()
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

    func handleIncomingURL(_ url: URL) {
        guard let req = KeyboardLaunchRequest(url: url) else { return }
        switch req {
        case .setup:
            showSetupSheet = true
        case .home:
            showSwipeBackCue = false
            Task { await processSharedInbox() }
        case .startSession:
            // Any app can open this URL: it only brings Sussurro forward. Warm mode (an open mic) is enabled in-app.
            showSwipeBackCue = false
        case let .startRecording(jobID, _, language):
            // Only a fresh, single-use handoff written by our keyboard may start the mic; a bare URL from another app
            // (or a replayed one) is refused before applying any state mutation such as language selection.
            if !bridge.consumeRecordingHandoff(jobID: jobID) {
                handoffBanner = uiLanguage.resolvedIsPortuguese
                    ? "Tempo de transição expirado (>10s)."
                    : "Handoff timed out (>10s)."
            } else {
                if let language {
                    selectedLanguage = language
                }
                Task { await startRecording(keyboardJobID: jobID) }
            }
        }
    }

    private func startLiveActivity(jobID: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attr = SussurroActivityAttributes(jobID: jobID)
        let state = SussurroActivityAttributes.ContentState(
            stateLabel: L10n.listeningStatus(uiLanguage),
            isRecording: true
        )
        activeActivityID = try? Activity.request(
            attributes: attr,
            content: ActivityContent(state: state, staleDate: nil)
        ).id
    }

    private func updateLiveActivity(label: String, isRecording: Bool) async {
        guard let id = activeActivityID else { return }
        await Self.updateActivity(id: id, label: label, isRecording: isRecording)
    }

    private func endLiveActivity() async {
        guard let id = activeActivityID else { return }
        activeActivityID = nil
        await Self.endActivity(id: id, doneLabel: L10n.done(uiLanguage))
    }

    @concurrent
    private nonisolated static func updateActivity(id: String, label: String, isRecording: Bool) async {
        guard let activity = Activity<SussurroActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        let state = SussurroActivityAttributes.ContentState(stateLabel: label, isRecording: isRecording)
        await activity.update(ActivityContent(state: state, staleDate: nil))
    }

    @concurrent
    private nonisolated static func endActivity(id: String, doneLabel: String) async {
        guard let activity = Activity<SussurroActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        let state = SussurroActivityAttributes.ContentState(stateLabel: doneLabel, isRecording: false, isFinished: true)
        await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
    }

    func runMetal4Benchmark(samples: [Float]) async throws -> TranscriptionResult {
        return try await metalActor.transcribe(
            samples: samples,
            language: selectedLanguage,
            mode: selectedMode,
            timestamps: metalStatus.hasWordTimestamps,
            quantization: .int4,
            encoder: .gpu
        )
    }

    func runCoreMLBenchmark(samples: [Float]) async throws -> TranscriptionResult {
        try await coreMLActor.transcribe(
            samples: samples,
            language: selectedLanguage,
            mode: selectedMode,
            timestamps: true,
            quantization: .int8,
            encoder: .neuralEngine
        )
    }

    func runAppleSpeechBenchmark(samples: [Float]) async throws -> TranscriptionResult {
        try await appleSpeechActor.transcribe(
            samples: samples,
            language: selectedLanguage,
            mode: selectedMode,
            timestamps: false,
            quantization: .int8,
            encoder: .neuralEngine
        )
    }

    // MARK: - Core ML Model Install & Lifecycle

    private func stageMessage(_ stage: CohereCoreMLInstaller.InstallStage) -> String {
        stage.localizedDescription(portuguese: uiLanguage.resolvedIsPortuguese)
    }

    private func localizedInstallError(_ error: Error) -> String {
        if let installError = error as? CohereCoreMLInstaller.InstallError {
            return installError.localizedDescription(portuguese: uiLanguage.resolvedIsPortuguese)
        }
        return error.localizedDescription
    }

    func installDefaultCoreML() async {
        guard !isInstallingCoreML else { return }
        let isPT = uiLanguage.resolvedIsPortuguese
        guard !CohereCoreMLModelStore.isUsingOverrideDirectory else {
            coreMLInstallMessage = isPT
                ? "Diretório personalizado (SUSSURRO_COHERE_COREML_DIR) é somente leitura."
                : "Custom directory override (SUSSURRO_COHERE_COREML_DIR) is read-only."
            return
        }
        isInstallingCoreML = true
        defer { isInstallingCoreML = false }
        coreMLInstallMessage = stageMessage(.downloading)
        do {
            _ = try await CohereCoreMLInstaller.downloadAndInstall(onStage: { [weak self] stage in
                let message = stage.localizedDescription(portuguese: isPT)
                Task { @MainActor in
                    self?.coreMLInstallMessage = message
                }
            })
            await coreMLActor.unload()
            coreMLInstallMessage = isPT
                ? "Instalado e compilado com sucesso."
                : "Installed and compiled successfully."
            refreshSetupStatus()
        } catch {
            coreMLInstallMessage = localizedInstallError(error)
        }
    }

    func installLocalCoreMLArchive(at url: URL) async {
        guard !isInstallingCoreML else { return }
        let isPT = uiLanguage.resolvedIsPortuguese
        guard !CohereCoreMLModelStore.isUsingOverrideDirectory else {
            coreMLInstallMessage = isPT
                ? "Diretório personalizado (SUSSURRO_COHERE_COREML_DIR) é somente leitura."
                : "Custom directory override (SUSSURRO_COHERE_COREML_DIR) is read-only."
            return
        }
        isInstallingCoreML = true
        defer { isInstallingCoreML = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        coreMLInstallMessage = isPT
            ? "Verificando e compilando pacotes Core ML…"
            : "Verifying & compiling Core ML packages…"
        do {
            _ = try await CohereCoreMLInstaller.installLocalArchive(at: url, onStage: { [weak self] stage in
                let message = stage.localizedDescription(portuguese: isPT)
                Task { @MainActor in
                    self?.coreMLInstallMessage = message
                }
            })
            await coreMLActor.unload()
            coreMLInstallMessage = isPT
                ? "Instalado e compilado com sucesso."
                : "Installed and compiled successfully."
            refreshSetupStatus()
        } catch {
            coreMLInstallMessage = localizedInstallError(error)
        }
    }

    func installCoreMLFromURL(_ rawURLString: String) async {
        guard !isInstallingCoreML else { return }
        let isPT = uiLanguage.resolvedIsPortuguese
        let trimmed = rawURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let remoteURL = URL(string: trimmed),
              remoteURL.scheme?.lowercased() == "https",
              remoteURL.host != nil else {
            coreMLInstallMessage = isPT
                ? "Informe uma URL HTTPS válida (.zip)."
                : "Enter a valid HTTPS .zip URL."
            return
        }
        guard !CohereCoreMLModelStore.isUsingOverrideDirectory else {
            coreMLInstallMessage = isPT
                ? "Diretório personalizado (SUSSURRO_COHERE_COREML_DIR) é somente leitura."
                : "Custom directory override (SUSSURRO_COHERE_COREML_DIR) is read-only."
            return
        }
        isInstallingCoreML = true
        defer { isInstallingCoreML = false }
        coreMLInstallMessage = isPT
            ? "Baixando \(remoteURL.lastPathComponent)…"
            : "Downloading \(remoteURL.lastPathComponent)…"
        do {
            // Treat custom HTTPS URLs strictly as mirrors verified against the pinned release byte length and SHA-256.
            _ = try await CohereCoreMLInstaller.downloadAndInstall(from: remoteURL, onStage: { [weak self] stage in
                let message = stage.localizedDescription(portuguese: isPT)
                Task { @MainActor in
                    self?.coreMLInstallMessage = message
                }
            })
            await coreMLActor.unload()
            coreMLInstallMessage = isPT
                ? "Instalado e compilado com sucesso."
                : "Installed and compiled successfully."
            refreshSetupStatus()
        } catch {
            coreMLInstallMessage = localizedInstallError(error)
        }
    }

    func removeCoreMLModel() async {
        guard !isInstallingCoreML else { return }
        let isPT = uiLanguage.resolvedIsPortuguese
        guard !isCoreMLBusyWithDictation else {
            coreMLInstallMessage = isPT
                ? "Finalize a gravação ou transcrição antes de remover o modelo Core ML."
                : "Finish the active recording or transcription before removing the Core ML model."
            return
        }
        guard !CohereCoreMLModelStore.isUsingOverrideDirectory else {
            coreMLInstallMessage = isPT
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
        await coreMLActor.unload()
        guard !isCoreMLBusyWithDictation else {
            coreMLInstallMessage = isPT
                ? "Finalize a gravação ou transcrição antes de remover o modelo Core ML."
                : "Finish the active recording or transcription before removing the Core ML model."
            return
        }
        do {
            try await CohereCoreMLInstaller.removeInstalled()
            coreMLInstallMessage = ""
            refreshSetupStatus()
        } catch {
            coreMLInstallMessage = localizedInstallError(error)
        }
    }
}

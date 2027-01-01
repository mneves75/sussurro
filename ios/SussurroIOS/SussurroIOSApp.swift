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
                model.scenePhaseChanged(to: phase)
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
    var pairedCompanion: CompanionPairingRecord?
    var needsCompanionConsentConfirmation: Bool {
        pairedCompanion != nil && !keyboardPrefs.hasConfirmedCompanionConsent
    }
    var canUsePairedCompanion: Bool {
        _ = companionSyncRevision
        return companionSession.canRoute(preference: companionPreference)
    }

    var onboardingCompleted: Bool = false
    private(set) var microphonePermission = AVAudioApplication.shared.recordPermission
    var micGranted: Bool { microphonePermission == .granted }
    var keyboardAdded: Bool = false
    var fullAccessConfirmed: Bool = false
    var fullAccessKnownOff: Bool = false
    let metalStatus: ModelFolderStatus
    let bundledModelSizeMB: Int?
    var bundledModelReady: Bool { metalStatus.hasRequiredWeights }

    var work = IOSHostWork()
    var isRecording: Bool { work.capture != nil }
    var isTranscribing: Bool { work.isTranscribing }
    var isLiveAFMRefining = false
    var livePreviewTranscript: LivePreviewTranscript?
    var audioLevels: [Float] = Array(repeating: 0.05, count: 14)
    var lastTranscript = ""
    // Resolve at display time so messages already on Home follow a language change.
    enum Notice {
        case oldPairing, listening, keyboard, transcribing, noSpeech, done(Double), clipFailed
        case busy, timedOut, file(String), tooLarge, failed(Error, file: String? = nil)

        func text(_ l: AppUILanguage) -> String {
            switch self {
            case .oldPairing:
                l.resolvedIsPortuguese
                    ? "Não foi possível remover o pareamento antigo. O envio ao Mac está desativado."
                    : "Could not remove the old pairing. Sending to the Mac is disabled."
            case .listening: L10n.listeningStatus(l)
            case .keyboard: L10n.recordingForKeyboardStatus(l)
            case .transcribing: L10n.transcribingPill(l)
            case .noSpeech: L10n.noSpeechCaptured(l)
            case .done(let ms): L10n.doneLatency(l, ms: ms)
            case .clipFailed:
                l.resolvedIsPortuguese
                    ? "Transcrição salva. Não foi possível salvar o áudio."
                    : "Transcript saved. Could not save the audio."
            case .busy: L10n.hostBusy(l)
            case .timedOut:
                l.resolvedIsPortuguese
                    ? "A troca de app demorou mais de 10 segundos. Tente novamente."
                    : "Switching apps took more than 10 seconds. Try again."
            case .file(let name): name
            case .tooLarge: "\(L10n.fileOverLimit(l)). \(L10n.fileLimits(l))"
            case let .failed(error, file):
                (file.map { $0 + ": " } ?? "") + L10n.message(for: error, l)
            }
        }
    }

    var status: Notice?
    var statusText: String { status?.text(uiLanguage) ?? "" }
    var history: [HistoryEntry] = []
    private var entryTombstones: [SyncTombstone] = []
    private var ruleTombstones: [SyncTombstone] = []
    private var handoff: [Notice] = []
    var handoffBanner: String? {
        guard !handoff.isEmpty else { return nil }
        return handoff.map { $0.text(uiLanguage) }.joined(separator: "\n")
    }
    func dismissHandoffBanner() { handoff.removeAll() }
    var showSwipeBackCue = false
    var showSetupSheet = false
    var showAcknowledgementsSheet = false
    enum ModelOperation { case cohere, kirinki }
    private(set) var modelOperation: ModelOperation?
    private var activeInstallID: UUID?
    var isInstallingCoreML: Bool { activeInstallID != nil || isRemovingCoreML }
    private var isRemovingCoreML: Bool { work.phase == .removing }
    var coreMLInstallMessage = ""
    var coreMLInstalled = CohereCoreMLModelStore.installed() != nil
    var kirinkiInstalled = KirinkiCoreMLModelStore.installed() != nil
    var kirinkiInstallMessage = ""
    var isCoreMLBusyWithDictation: Bool {
        isRecording || work.phase == .preparing || isTranscribing
    }

    private let captureEngine = AudioCaptureEngine()
    let historyStore: HistoryStore
    private let bridge: KeyboardBridgeStore
    private let wal = AudioCaptureWAL(directory: AudioCaptureWAL.defaultDirectory())
    private var failedRecoveryJobs = Set<String>()
    /// A shared file that failed, with everything that could change the result of another try.
    private struct InboxAttempt: Hashable {
        let name: String
        let size: Int?
        let modified: Date?
        let language: SupportedLanguage
        let mode: TranscriptMode
        let engine: CompanionEnginePreference
        let pairing: Int
        let coreML: Bool
        let kirinki: Bool
    }
    private var failedInboxAttempts = Set<InboxAttempt>()
    private var backgroundEntries = 0
    private var isInBackground = false
    private let keychainStore = CompanionKeychainStore()
    private let companionClient: CompanionClient
    private let companionSession: CompanionSessionController
    private let metalActor: CohereMetalActor
    private let coreMLActor = CohereCoreMLActor()
    let kirinkiActor = KirinkiCoreMLActor()
    private let appleSpeechActor = AppleSpeechActor()
    private let learnedWordsStore = LearnedWordsStore()
    private let liveAFMRefiner = FoundationModelsLiveRefiner()
    private var livePreviewTask: Task<Void, Never>?
    private var liveAFMTask: Task<Void, Never>?
    private var livePreviewStabilizer = LivePreviewStabilizer()
    private var lastAFMInput: String = ""
    private var lastAFMOutput: String = ""
    private var activeActivityID: String?
    private var lastBecameActiveAt: TimeInterval = Date().timeIntervalSince1970
    private var warmSessionEndDate: Date?
    private var warmSessionTask: Task<Void, Never>?
    var warmMachine = WarmSessionMachine()
    private var lastProcessedCommandID: String?
    private var setupPollTask: Task<Void, Never>?
    private var companionSyncRevision = 0

    var offlineModelReady: Bool { bundledModelReady || coreMLInstalled }

    var missingSetupCount: Int {
        var count = 0
        if !micGranted { count += 1 }
        if !keyboardAdded { count += 1 }
        if !fullAccessConfirmed { count += 1 }
        if !offlineModelReady { count += 1 }
        return count
    }

    init(bridge: KeyboardBridgeStore = KeyboardBridgeStore()) {
        self.bridge = bridge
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
        let defaults = bridge.sharedDefaults ?? .standard
        let prefs = IOSKeyboardPreferences.load(from: defaults)
        self.keyboardPrefs = prefs
        self.formatting = prefs.formatting
        self.warmDuration = prefs.warmDuration
        self.uiLanguage = AppUILanguage(rawValue: prefs.uiLanguageCode) ?? .system
        let initialCompanionPref = CompanionEnginePreference(rawValue: prefs.companionPreferenceRaw) ?? .auto
        self.companionPreference = initialCompanionPref
        self.onboardingCompleted = prefs.onboardingCompleted
            || UserDefaults.standard.bool(forKey: "sussurro.ios.onboardingCompleted")

        let loadedCompanion: CompanionPairingRecord?
        do {
            loadedCompanion = try keychainStore.loadForHost()
        } catch {
            loadedCompanion = nil
            self.status = .oldPairing
        }
        self.pairedCompanion = loadedCompanion
        let initialClientRecord = (prefs.hasConfirmedCompanionConsent && initialCompanionPref != .localOnly)
            ? loadedCompanion
            : nil
        let client = CompanionClient(record: initialClientRecord)
        self.companionClient = client
        self.companionSession = CompanionSessionController(
            client: client,
            initialRecord: loadedCompanion,
            hasConfirmedConsent: prefs.hasConfirmedCompanionConsent,
            initialPreference: initialCompanionPref,
            saveRecord: { [keychainStore] in try keychainStore.save($0) },
            deleteRecord: { [keychainStore] in try keychainStore.delete() }
        )

        let savedSettings = AppSettings.load(from: defaults)
        self.selectedLanguage = savedSettings.language
        self.selectedMode = savedSettings.transcriptMode
        self.polishMode = savedSettings.polishMode
        self.entryTombstones = savedSettings.entryTombstones
        self.ruleTombstones = savedSettings.ruleTombstones
        self.replacementRules = savedSettings.replacementRules
        self.personalVocabulary = savedSettings.personalVocabulary

        self.companionSession.onStateChange = { [weak self] in
            self?.syncCompanionObservableState()
        }

        // An export outlives its screen only when the app was closed with that screen open.
        try? FileManager.default.removeItem(at: TranscriptDetailIOSView.exportDirectory)
        refreshSetupStatus()
    }

    func bootstrap() async {
        history = await historyStore.loadEntries()
        refreshSetupStatus()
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
        microphonePermission = AVAudioApplication.shared.recordPermission
        if !micGranted, warmMachine.state != .off { stopWarmSession() }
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

        coreMLInstalled = CohereCoreMLModelStore.installed() != nil
        kirinkiInstalled = KirinkiCoreMLModelStore.installed() != nil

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

    private func startWarmSessionIfAuthorized(duration: WarmSessionDuration, until: Date? = nil) async {
        refreshSetupStatus()
        guard duration == warmDuration, micGranted, let seconds = duration.seconds, work.prepare() else { return }
        defer { finishWork() }
        stopWarmSession()
        let generation = warmStartGeneration

        // The previous capture's retirement deactivates the shared AVAudioSession off-main;
        // activating a new engine before it finishes left the input node silent (dictation
        // worked once per process). Always drain pending retirements before starting again.
        await captureEngine.prepareForNextCapture()
        // Warm was turned off (or restarted) while we were suspended: never open the mic for it.
        guard generation == warmStartGeneration, warmDuration == duration,
              AVAudioApplication.shared.recordPermission == .granted,
              until.map({ $0 > Date() }) ?? true else { return }

        do {
            try captureEngine.start(pinnedDeviceUID: nil) { [weak self] bands in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard generation == self.warmStartGeneration, self.work.warmJobID != nil else { return }
                    self.audioLevels = bands
                    self.pendingWarmLevel = max(self.pendingWarmLevel ?? 0, bands.max() ?? 0)
                }
            }
        } catch {
            status = .failed(error)
            return
        }
        warmMachine.apply(.enableWarm)
        // Idle warm audio is ambient: keep only a short rolling pre-roll so it can never be transcribed later.
        captureEngine.setIdleRetentionLimit(Self.warmIdlePreRollSamples)

        let deadline = until ?? Date().addingTimeInterval(seconds)
        warmSessionEndDate = deadline
        warmRemainingSeconds = max(0, Int(ceil(deadline.timeIntervalSinceNow)))
        bridge.writeSnapshot(KeyboardSnapshot(
            state: .ready,
            updatedAt: Date().timeIntervalSince1970,
            warmUntil: deadline.timeIntervalSince1970
        ))

        warmSessionTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, generation == self.warmStartGeneration, let end = self.warmSessionEndDate else { break }
                let remaining = Int(ceil(end.timeIntervalSinceNow))
                // Expiry never strands a keyboard dictation: keep polling until its Stop/Cancel arrives.
                if remaining <= 0, !self.isRecording {
                    self.stopWarmSession()
                    break
                }
                // A capture nobody stops (keyboard dismissed mid-dictation) is cancelled after a bounded grace.
                if self.isRecording, let started = self.warmRecordingStartedAt,
                   -started.timeIntervalSinceNow > Self.warmOrphanAfterSeconds {
                    self.stopWarmSession()
                    break
                }
                self.warmRemainingSeconds = max(0, remaining)
                if let cmd = self.bridge.readCommand(), cmd.id != self.lastProcessedCommandID {
                    self.lastProcessedCommandID = cmd.id
                    await self.handleWarmKeyboardCommand(cmd)
                }
                guard generation == self.warmStartGeneration else { break }
                if let id = self.work.warmJobID, let level = self.pendingWarmLevel {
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
        if work.warmJobID != nil {
            captureEngine.cancel()
            finishWork()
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

    func handleWarmKeyboardCommand(_ command: KeyboardCommand) async {
        switch command.kind {
        case .start:
            let age = Date().timeIntervalSince1970 - command.sentAt
            guard (-1...5).contains(age), warmMachine.state == .warmIdle else { return }
            guard work.startWarm(command) else {
                bridge.writeSnapshot(KeyboardSnapshot(
                    state: .failed, jobID: command.jobID, errorMessage: L10n.hostBusy(uiLanguage),
                    warmUntil: warmSessionEndDate?.timeIntervalSince1970
                ))
                return
            }
            warmMachine.apply(.keyboardStart)
            pendingWarmLevel = nil
            // The keyboard started recording at `sentAt`; this poll sees it up to ~150 ms later. Keep only the audio
            // since `sentAt` (bounded by the pre-roll) so the first syllable survives and idle audio does not.
            let lagSamples = Int(max(0, age) * 16_000)
            captureEngine.setIdleRetentionLimit(min(Self.warmIdlePreRollSamples, lagSamples))
            captureEngine.setIdleRetentionLimit(nil)
            warmRecordingStartedAt = Date()
            status = .keyboard
            bridge.writeSnapshot(KeyboardSnapshot(
                state: .recording,
                jobID: command.jobID,
                updatedAt: Date().timeIntervalSince1970,
                warmUntil: warmSessionEndDate?.timeIntervalSince1970
            ))
            startLiveActivity(jobID: command.jobID)
            warmUpEngine(for: command.language)
        case .stop:
            // Expiring the poller must not cancel an accepted final transcription.
            _ = await Task { await stopAndTranscribe(warmJobID: command.jobID) }.value
        case .cancel:
            guard command.jobID == work.warmJobID else { return }
            warmMachine.apply(.keyboardCancel)
            captureEngine.discardBufferedSamples()
            captureEngine.setIdleRetentionLimit(Self.warmIdlePreRollSamples)
            warmRecordingStartedAt = nil
            finishWork()
            await endLiveActivity()
            bridge.writeSnapshot(KeyboardSnapshot(
                state: .ready,
                updatedAt: Date().timeIntervalSince1970,
                warmUntil: warmSessionEndDate?.timeIntervalSince1970
            ))
        }
    }

    /// Only a stop that committed a new transcript should confirm a save.
    func toggleRecording() async -> Bool {
        if isRecording { return await stopAndTranscribe() }
        if work.prepare() { await startPreparedRecording(keyboardJobID: nil) }
        return false
    }

    private func startPreparedRecording(keyboardJobID: String?) async {
        lastTranscript = ""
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
            work.startMicrophone(jobID: keyboardJobID)
            showSwipeBackCue = (keyboardJobID != nil)
            status = keyboardJobID == nil ? .listening : .keyboard
            startLiveActivity(jobID: keyboardJobID ?? UUID().uuidString)
            startIOSLivePreviewAndAFM(language: selectedLanguage, mode: selectedMode)
        } catch {
            finishWork()
            status = .failed(error)
        }
    }

    @discardableResult
    func stopAndTranscribe(warmJobID: String? = nil) async -> Bool {
        guard let owner = work.stop(warmJobID: warmJobID) else { return false }
        let warm: KeyboardCommand?
        switch owner {
        case .warm(let command):
            warm = command
            warmMachine.apply(.keyboardStop)
            warmRecordingStartedAt = nil
        case .microphone:
            warm = nil
            stopIOSLivePreviewAndAFM()
        }
        let captured = captureEngine.stop()
        audioLevels = Array(repeating: 0.05, count: 14)
        let saved: Bool
        if captured.samples.isEmpty {
            status = .noSpeech
            saved = false
        } else {
            saved = await transcribeAndSave(
                samples: captured.samples,
                sourceName: warm == nil ? "iOS Mic" : L10n.keyboardTitle(uiLanguage),
                keyboardJobID: owner.jobID,
                overrideLanguage: warm?.language,
                overrideMode: warm?.mode
            )
        }
        await endLiveActivity()
        finishWork()
        if warm != nil {
            warmMachine.apply(.finishTranscribe(stayWarm: false))
            if let end = warmSessionEndDate, end > Date(), warmDuration != .off {
                await startWarmSessionIfAuthorized(duration: warmDuration, until: end)
            } else {
                stopWarmSession()
            }
        }
        if !saved, let id = owner.jobID {
            bridge.writeSnapshot(KeyboardSnapshot(
                state: .failed, jobID: id, errorMessage: L10n.noSpeechCaptured(uiLanguage),
                warmUntil: warmSessionEndDate?.timeIntervalSince1970
            ))
        }
        return saved
    }

    func finishWork() {
        work.finish()
        if work.inboxPending {
            Task { [weak self] in
                guard let self, self.work.inboxPending else { return }
                await self.processSharedInbox()
            }
        }
    }

    func importAndTranscribeFile(url: URL) async {
        guard work.beginImport() else { return }
        defer { finishWork() }
        lastTranscript = ""
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        status = .transcribing
        do {
            let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url)
            await transcribeAndSave(samples: samples, sourceName: url.lastPathComponent, keyboardJobID: nil)
        } catch AudioDecodeError.fileTooLarge, AudioDecodeError.audioTooLong {
            status = .tooLarge
        } catch {
            status = .failed(error)
        }
    }

    @discardableResult
    private func transcribeAndSave(
        samples: [Float],
        sourceName: String,
        keyboardJobID: String?,
        overrideLanguage: SupportedLanguage? = nil,
        overrideMode: TranscriptMode? = nil,
        recoveryID: UUID? = nil
    ) async -> Bool {
        let entryID = recoveryID ?? UUID()
        let lang = overrideLanguage ?? selectedLanguage
        let mode = overrideMode ?? selectedMode
        lastTranscript = ""
        status = .transcribing
        await updateLiveActivity(label: L10n.transcribingPill(uiLanguage), isRecording: false)

        do {
            let result = try await transcribeBestAvailable(samples: samples, language: lang, mode: mode, timestamps: true)
            guard let finalText = await formattedTranscript(result.text, language: lang) else {
                status = .noSpeech
                return false
            }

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
            status = .done(result.timing.totalMs)

            // Recovery callers remove their only audio copy on success. Live dictation can publish immediately.
            if recoveryID != nil { return await saveClip(samples, for: entry) }
            Task { await saveClip(samples, for: entry) }
            return true
        } catch {
            status = .failed(error)
            return false
        }
    }

    private func saveClip(_ samples: [Float], for entry: HistoryEntry) async -> Bool {
        let fileName = entry.audioFileName ?? historyStore.newClipDestination(id: entry.id, ext: "m4a").fileName
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("sussurro-tmp-\(UUID()).m4a")
        do {
            try await AudioCaptureEngine.writeCompressedClipAsync(samples: samples, to: temp)
            if await historyStore.commitClip(from: temp, entryID: entry.id, fileName: fileName) {
                if entry.audioFileName == nil { history = await historyStore.loadEntries() }
                return true
            }
        } catch {
            try? FileManager.default.removeItem(at: temp)
        }
        status = .clipFailed
        return false
    }

    func formattedTranscript(_ text: String, language: SupportedLanguage) async -> String? {
        let replaced = ReplacementDictionary.apply(text, rules: replacementRules, vocabulary: personalVocabulary)
        let styled = DictationStyleFormatter.format(replaced, options: formatting, language: language)
        guard !styled.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard polishMode != .off else { return styled }
        let polished = await FoundationModelsPolisher.polish(styled, mode: polishMode, language: language)
        return polished.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? styled : polished
    }

    /// The local recognizers, in the order a dictation tries them.
    private enum LocalEngine: CaseIterable { case kirinki, metal, coreML }
    /// Removing a model waits for its warm-up, which could otherwise load the files again after the unload.
    private var warmUps: [LocalEngine: Task<Void, Never>] = [:]

    private func canUse(_ local: LocalEngine, for language: SupportedLanguage) -> Bool {
        switch local {
        // For English dictation when Kirinki-110M is installed, run the 74 MB ANE + Edit-14M + ITN stack first.
        case .kirinki:
            return !isRemovingCoreML && language == .en && KirinkiCoreMLModelStore.installed() != nil
        // Bundled or locally installed Cohere Transcribe 2.0 Nano (Metal 4 GPU + word timestamps)
        case .metal:
            #if targetEnvironment(simulator)
            return false
            #else
            return metalStatus.hasRequiredWeights
            #endif
        case .coreML:
            return !isRemovingCoreML && CohereCoreMLModelStore.installed() != nil
        }
    }

    /// Warm-up and transcription share these settings, so different settings never cause a second load.
    private func recognizer(
        _ local: LocalEngine
    ) -> (engine: any TranscriptionEngine, quantization: QuantizationMode, encoder: EncoderPreference) {
        switch local {
        case .kirinki: (kirinkiActor, .int4, .neuralEngine)
        case .metal: (metalActor, .int4, .gpu)
        case .coreML: (coreMLActor, .int8, .neuralEngine)
        }
    }

    /// A warm keyboard dictation runs no live preview, so without this its engine first loads after Stop. Nothing
    /// waits here: a Stop that arrives during the load queues behind it on the engine's actor, and a Cancel keeps the
    /// engine for the next dictation.
    private func warmUpEngine(for language: SupportedLanguage) {
        guard !canUsePairedCompanion,
              let local = LocalEngine.allCases.first(where: { canUse($0, for: language) }) else { return }
        let (engine, quantization, encoder) = recognizer(local)
        let previous = warmUps[local]
        // A failure shows up again after Stop, where transcription falls back to the next engine.
        warmUps[local] = Task {
            await previous?.value
            try? await engine.warmUp(quantization: quantization, encoder: encoder)
        }
    }

    func transcribeBestAvailable(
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
            preference: companionPreference, paired: canUsePairedCompanion
        ) == true
        if !localPreview, canUsePairedCompanion {
            do {
                let result = try await transcribeOnMac()
                preview?.receivedCompanionText(result.text)
                return result
            } catch {
                try Task.checkCancellation()
                if companionPreference == .companionOnly { throw error }
            }
        }

        for local in LocalEngine.allCases where canUse(local, for: language) {
            let (engine, quantization, encoder) = recognizer(local)
            do {
                let result = try await engine.transcribe(
                    samples: samples,
                    language: language,
                    mode: mode,
                    timestamps: timestamps && (local != .metal || metalStatus.hasWordTimestamps),
                    quantization: quantization,
                    encoder: encoder
                )
                // Retry empty final results locally, without starting a second recognizer for previews.
                if !timestamps || !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return result
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall through cleanly to the next local engine, then Apple Speech.
            }
        }

        if localPreview {
            try Task.checkCancellation()
            guard canUsePairedCompanion else {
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

    func processSharedInbox() async {
        // Scene activation can arrive before the URL for the same keyboard request.
        guard work.requestInbox(deferForHandoff: bridge.pendingRecordingHandoff() != nil) else { return }
        defer { finishWork() }
        for jobID in wal.pendingJobIDs() {
            let id = UUID(uuidString: jobID) ?? UUID()
            guard !failedRecoveryJobs.contains(jobID),
                  let samples = try? await wal.recoverySamples(jobID: jobID), !samples.isEmpty else { continue }
            if await recover(samples, id: id, sourceName: "WAL Recovery") {
                wal.discard(jobID: jobID)
            } else {
                // Keep the audio for the next launch. Never re-run inference on each activation.
                failedRecoveryJobs.insert(jobID)
            }
        }
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: CohereCoreMLModelStore.appGroupIdentifier
        ) else {
            return
        }
        await processSharedFiles(in: container.appendingPathComponent("Inbox", isDirectory: true))
    }

    private func recover(_ samples: [Float], id: UUID, sourceName: String) async -> Bool {
        // The keyboard can commit a transcript after the host loaded its launch snapshot.
        history = await historyStore.loadEntries()
        if let entry = history.first(where: { $0.id == id }) {
            if await historyStore.clipURL(for: entry.audioFileName) != nil { return true }
            return await saveClip(samples, for: entry)
        }
        return await transcribeAndSave(samples: samples, sourceName: sourceName, keyboardJobID: nil, recoveryID: id)
    }

    /// The system can take the GPU from a background app, so a failure that touches the background is not the file's.
    func scenePhaseChanged(to phase: ScenePhase) {
        isInBackground = phase == .background
        if isInBackground { backgroundEntries &+= 1 }
    }

    private func inboxAttempt(_ name: String, _ values: URLResourceValues) -> InboxAttempt {
        InboxAttempt(
            name: name, size: values.fileSize, modified: values.contentModificationDate,
            language: selectedLanguage, mode: selectedMode, engine: companionPreference,
            pairing: companionSyncRevision, coreML: coreMLInstalled, kirinki: kirinkiInstalled)
    }

    /// `recognize` replaces the speech engines in tests.
    func processSharedFiles(
        in inbox: URL,
        recognize: (@MainActor ([Float], UUID, String) async -> Bool)? = nil
    ) async {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: inbox,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ), !files.isEmpty else {
            return
        }

        var refused = false
        // Reported after the loop, so that a later success cannot hide them. They are not repeated.
        var failedStatus: Notice?
        var failedBanners: [Notice] = []
        for fileURL in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            var attempt: (key: InboxAttempt, values: URLResourceValues)?
            let startedInBackground = isInBackground
            let entries = backgroundEntries
            // Decoding costs seconds of CPU for a long file, so a failure waits for the next launch.
            // A setting changed during the attempt leaves unclear which one failed, so that attempt does not count.
            defer {
                if let attempt, !Task.isCancelled, !startedInBackground, entries == backgroundEntries,
                   attempt.key == inboxAttempt(attempt.key.name, attempt.values) {
                    failedInboxAttempts.insert(attempt.key)
                }
            }
            do {
                let values = try fileURL.resourceValues(
                    forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
                guard values.isRegularFile == true else { continue }
                let id = UUID(uuidString: String(fileURL.lastPathComponent.prefix(36))) ?? UUID()
                if let existing = history.first(where: { $0.id == id }),
                   await historyStore.clipURL(for: existing.audioFileName) != nil {
                    try FileManager.default.removeItem(at: fileURL)
                    continue
                }
                let key = inboxAttempt(fileURL.lastPathComponent, values)
                guard !failedInboxAttempts.contains(key) else { continue }
                attempt = (key, values)
                let samples = try await AudioFileDecoder.decode16kMonoFloat(url: fileURL)
                let name = fileURL.lastPathComponent
                let recognized = if let recognize {
                    await recognize(samples, id, name)
                } else {
                    await recover(samples, id: id, sourceName: name)
                }
                guard recognized else {
                    failedStatus = status
                    continue
                }
                attempt = nil
                try FileManager.default.removeItem(at: fileURL)
                handoff = [.file(fileURL.lastPathComponent)]
            } catch AudioDecodeError.fileTooLarge, AudioDecodeError.audioTooLong {
                // Trying again can't help. The original is still in the app it was shared from.
                try? FileManager.default.removeItem(at: fileURL)
                refused = true
            } catch {
                failedBanners.append(.failed(error, file: fileURL.lastPathComponent))
            }
        }
        if let failedStatus { status = failedStatus }
        let notices = (refused ? [Notice.tooLarge] : []) + failedBanners
        if !notices.isEmpty { handoff = notices }
    }

    func loadWords(for entryID: UUID) async -> [TimedWord] {
        await historyStore.loadWords(for: entryID)
    }

    func clipURL(for fileName: String?) async -> URL? {
        await historyStore.clipURL(for: fileName)
    }

    func deleteHistoryEntries(_ entries: [HistoryEntry]) async -> String? {
        let ids = Set(entries.map(\.id))
        entryTombstones += ids.map { SyncTombstone(id: $0) }
        do {
            history = try await historyStore.deleteEntries(ids: ids, maxEntries: 200)
            persistSettings()
            return nil
        } catch {
            entryTombstones.removeAll { ids.contains($0.id) }
            status = .failed(error)
            return statusText
        }
    }

    private func syncCompanionObservableState() {
        pairedCompanion = companionSession.pairedRecord
        companionSyncRevision &+= 1
    }

    func setCompanionPreference(_ preference: CompanionEnginePreference) {
        companionPreference = preference
        persistSettings()
        companionSession.setPreference(preference)
        syncCompanionObservableState()
    }

    func pairCompanion(jsonPayload: String) async -> String? {
        guard let payload = CompanionPairingPayload.decode(from: jsonPayload) else {
            return L10n.invalidPairingCode(uiLanguage)
        }
        let result = await companionSession.pair(
            payload: payload,
            clientDeviceName: ProcessInfo.processInfo.hostName,
            onBeforeConfigure: { [weak self] in
                guard let self else { return }
                self.keyboardPrefs.companionConsentVersion = IOSKeyboardPreferences.currentCompanionConsentVersion
                self.persistSettings()
                self.syncCompanionObservableState()
            }
        )
        syncCompanionObservableState()
        switch result {
        case let .success(record):
            return record.serverName
        case let .failure(error):
            return L10n.message(for: error, uiLanguage)
        case nil:
            return nil
        }
    }

    @discardableResult
    func confirmExistingCompanionPairing() async -> Bool {
        let confirmed = await companionSession.confirmExisting { [weak self] in
            guard let self else { return }
            self.keyboardPrefs.companionConsentVersion = IOSKeyboardPreferences.currentCompanionConsentVersion
            self.persistSettings()
            self.syncCompanionObservableState()
        }
        syncCompanionObservableState()
        return confirmed
    }

    @discardableResult
    func unpairCompanion() -> Bool {
        let deleted = companionSession.unpair()
        keyboardPrefs.companionConsentVersion = 0
        persistSettings()
        syncCompanionObservableState()
        return deleted
    }

    func pingCompanion() async -> String {
        await companionSession.waitForSync()
        guard companionSession.syncedRecord != nil, companionSession.hasConfirmedConsent else {
            return L10n.message(for: CompanionClientError.notConfigured, uiLanguage)
        }
        do {
            let health = try await companionClient.healthCheck()
            return "\(health.serverName): \(health.status)"
        } catch {
            return L10n.message(for: error, uiLanguage)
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

    enum DictionaryRemoval {
        case rule(Int, ReplacementRule)
        case words([(Int, String)])
    }

    func removeDictionaryItems(_ removal: DictionaryRemoval) {
        switch removal {
        case let .rule(_, rule):
            replacementRules.removeAll { $0.id == rule.id }
            persistSettings()
        case let .words(items):
            let keys = Set(items.map { $0.1.lowercased() })
            var tombstones = loadVocabularyTombstones()
            var addedAt = loadDateMap(forKey: Self.vocabAddedAtKey)
            let now = Date()
            for key in keys {
                tombstones[key] = now
                addedAt.removeValue(forKey: key)
            }
            saveVocabularyTombstones(tombstones)
            saveDateMap(addedAt, forKey: Self.vocabAddedAtKey)
            personalVocabulary.removeAll { keys.contains($0.lowercased()) }
            persistSettings()
        }
    }

    func restoreDictionaryItems(_ removal: DictionaryRemoval) -> Bool {
        let defaults = bridge.sharedDefaults ?? .standard
        switch removal {
        case let .rule(index, rule):
            guard !replacementRules.contains(where: {
                $0.id != rule.id && $0.find.caseInsensitiveCompare(rule.find) == .orderedSame
            }) else { return false }
            ruleTombstones.removeAll { $0.id == rule.id }
            if !replacementRules.contains(where: { $0.id == rule.id }) {
                replacementRules.insert(rule, at: min(index, replacementRules.count))
            }
            persistSettings()
            let saved = AppSettings.load(from: defaults)
            return saved.replacementRules.contains(rule) && !saved.ruleTombstones.contains { $0.id == rule.id }
        case let .words(items):
            insertVocabulary(items)
            let saved = AppSettings.load(from: defaults)
            let tombstones = loadVocabularyTombstones()
            let keys = Set(saved.personalVocabulary.map { $0.lowercased() })
            return items.allSatisfy { _, word in
                keys.contains(word.lowercased()) && tombstones[word.lowercased()] == nil
            }
        }
    }

    func addVocabularyWord(_ word: String) {
        addVocabularyWords([word])
    }

    func addVocabularyWords(_ words: [String]) {
        let start = personalVocabulary.count
        insertVocabulary(words.enumerated().map { (start + $0.offset, $0.element) })
    }

    private func insertVocabulary(_ items: [(Int, String)]) {
        var keys = Set(personalVocabulary.map { $0.lowercased() })
        let additions = items.map { ($0.0, $0.1.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.1.isEmpty && keys.insert($0.1.lowercased()).inserted }
        guard !additions.isEmpty else { return }
        var tombstones = loadVocabularyTombstones()
        var addedAt = loadDateMap(forKey: Self.vocabAddedAtKey)
        let now = Date()
        for (index, word) in additions {
            personalVocabulary.insert(word, at: min(index, personalVocabulary.count))
            let key = word.lowercased()
            tombstones.removeValue(forKey: key)
            addedAt[key] = now
        }
        saveVocabularyTombstones(tombstones)
        saveDateMap(addedAt, forKey: Self.vocabAddedAtKey)
        persistSettings()
    }

    func reviewLearning() -> LearnedWordsStore.Review {
        learnedWordsStore.review()
    }

    var calibrationSummary: KeyboardTouchCalibration.Summary? {
        guard let defaults = bridge.sharedDefaults else { return nil }
        return KeyboardTouchCalibration.summary(in: defaults)
    }

    var hasCalibrationData: Bool {
        guard let defaults = bridge.sharedDefaults else { return false }
        return KeyboardTouchCalibration.hasData(in: defaults)
    }

    func setLearning(_ enabled: Bool) {
        keyboardPrefs.typing.learnsTyping = enabled
        if !enabled { keyboardPrefs.typing.calibrateTouches = false }
        persistSettings()
        if !enabled { resetTouchCalibration() }
    }

    func setTouchCalibration(_ enabled: Bool) {
        keyboardPrefs.typing.calibrateTouches = enabled
        persistSettings()
        if !enabled { resetTouchCalibration() }
    }

    func resetTouchCalibration() {
        if let defaults = bridge.sharedDefaults { KeyboardTouchCalibration.reset(in: defaults) }
        bridge.postDarwinNotification(KeyboardBridgeStore.preferencesChangedNotification)
    }

    enum LearningRemoval {
        case word(String)
        case rejection(RejectedCorrectionPair)
        case all
    }

    func removeLearning(_ item: LearningRemoval) -> Bool {
        let completed: Bool
        switch item {
        case .word(let word): completed = learnedWordsStore.remove(word)
        case .rejection(let pair): completed = learnedWordsStore.removeRejection(pair)
        case .all:
            completed = learnedWordsStore.clearAll()
            resetTouchCalibration()
        }
        bridge.postDarwinNotification(KeyboardBridgeStore.presenceChangedNotification)
        bridge.postDarwinNotification(KeyboardBridgeStore.preferencesChangedNotification)
        return completed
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
                guard let samples = preview.nextSamples(from: self.captureEngine) else { continue }
                guard let res = try? await self.transcribeBestAvailable(
                    samples: samples,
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
            guard work.prepare() else {
                handoff = [.busy]
                return
            }
            guard bridge.consumeRecordingHandoff(jobID: jobID) else {
                finishWork()
                handoff = [.timedOut]
                return
            }
            if let language { selectedLanguage = language }
            Task { await startPreparedRecording(keyboardJobID: jobID) }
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

    enum ModelSource {
        case official, mirror(String), archive(URL)

        static func mirrorURL(_ input: String) -> URL? {
            guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
                  url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
            return url
        }
    }

    func installCoreML(_ source: ModelSource) async {
        guard !isInstallingCoreML else { return }
        let isPT = uiLanguage.resolvedIsPortuguese
        guard !CohereCoreMLModelStore.isUsingOverrideDirectory else {
            coreMLInstallMessage = isPT
                ? "Diretório personalizado (SUSSURRO_COHERE_COREML_DIR) é somente leitura."
                : "Custom directory override (SUSSURRO_COHERE_COREML_DIR) is read-only."
            return
        }
        let id = UUID()
        activeInstallID = id
        modelOperation = .cohere
        defer {
            activeInstallID = nil
            modelOperation = nil
        }
        kirinkiInstallMessage = ""
        coreMLInstallMessage = ""
        let onStage: @Sendable (CohereCoreMLInstaller.InstallStage) -> Void = { [weak self] stage in
            Task { @MainActor in
                guard let self, self.activeInstallID == id else { return }
                self.coreMLInstallMessage = stage.localizedDescription(portuguese: isPT)
            }
        }
        do {
            switch source {
            case .official:
                coreMLInstallMessage = CohereCoreMLInstaller.InstallStage.downloading.localizedDescription(portuguese: isPT)
                try await CohereCoreMLInstaller.downloadAndInstall(onStage: onStage)
            case .mirror(let input):
                guard let url = ModelSource.mirrorURL(input) else {
                    coreMLInstallMessage = isPT
                        ? "Informe uma URL HTTPS válida (.zip)."
                        : "Enter a valid HTTPS .zip URL."
                    return
                }
                coreMLInstallMessage = isPT ? "Baixando \(url.lastPathComponent)…" : "Downloading \(url.lastPathComponent)…"
                try await CohereCoreMLInstaller.downloadAndInstall(from: url, onStage: onStage)
            case .archive(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                coreMLInstallMessage = isPT
                    ? "Verificando e compilando pacotes Core ML…"
                    : "Verifying & compiling Core ML packages…"
                try await CohereCoreMLInstaller.installLocalArchive(at: url, onStage: onStage)
            }
            await coreMLActor.unload()
            coreMLInstallMessage = isPT
                ? "Instalado e compilado com sucesso."
                : "Installed and compiled successfully."
            refreshSetupStatus()
        } catch {
            coreMLInstallMessage = L10n.message(for: error, uiLanguage)
        }
    }

    func discardPartialCoreMLDownload() async {
        guard !isInstallingCoreML else { return }
        activeInstallID = UUID()
        coreMLInstallMessage = ""
        modelOperation = .cohere
        defer {
            activeInstallID = nil
            modelOperation = nil
        }
        do {
            try await CohereCoreMLInstaller.discardKeptDownload()
        } catch {
            coreMLInstallMessage = L10n.message(for: error, uiLanguage)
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
        guard work.beginRemoval() else { return }
        modelOperation = .cohere
        coreMLInstallMessage = isPT ? "Removendo…" : "Removing…"
        defer {
            modelOperation = nil
            finishWork()
        }
        await warmUps[.coreML]?.value
        await coreMLActor.unload()
        do {
            try await CohereCoreMLInstaller.removeInstalled()
            coreMLInstallMessage = isPT ? "Core ML removido." : "Core ML removed."
            refreshSetupStatus()
        } catch {
            coreMLInstallMessage = L10n.message(for: error, uiLanguage)
        }
    }

    func installKirinki(_ source: ModelSource) async {
        guard !isInstallingCoreML else { return }
        let isPT = uiLanguage.resolvedIsPortuguese
        guard !KirinkiCoreMLModelStore.isUsingOverrideDirectory else {
            kirinkiInstallMessage = isPT
                ? "Diretório personalizado (SUSSURRO_KIRINKI_COREML_DIR) é somente leitura."
                : "Custom directory override (SUSSURRO_KIRINKI_COREML_DIR) is read-only."
            return
        }
        let id = UUID()
        activeInstallID = id
        modelOperation = .kirinki
        defer {
            activeInstallID = nil
            modelOperation = nil
        }
        coreMLInstallMessage = ""
        kirinkiInstallMessage = ""
        let onStage: @Sendable (KirinkiCoreMLInstaller.InstallStage) -> Void = { [weak self] stage in
            Task { @MainActor in
                guard let self, self.activeInstallID == id else { return }
                self.kirinkiInstallMessage = stage.localizedDescription(portuguese: isPT)
            }
        }
        do {
            switch source {
            case .official:
                kirinkiInstallMessage = KirinkiCoreMLInstaller.InstallStage.downloading.localizedDescription(portuguese: isPT)
                try await KirinkiCoreMLInstaller.downloadAndInstall(onStage: onStage)
            case .mirror(let input):
                guard let url = ModelSource.mirrorURL(input) else {
                    kirinkiInstallMessage = isPT
                        ? "Informe uma URL HTTPS válida (.zip)."
                        : "Enter a valid HTTPS .zip URL."
                    return
                }
                kirinkiInstallMessage = isPT ? "Baixando \(url.lastPathComponent)…" : "Downloading \(url.lastPathComponent)…"
                try await KirinkiCoreMLInstaller.downloadAndInstall(from: url, onStage: onStage)
            case .archive(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                kirinkiInstallMessage = isPT
                    ? "Verificando e descompactando Kirinki-110M…"
                    : "Verifying & unpacking Kirinki-110M…"
                try await KirinkiCoreMLInstaller.installLocalArchive(at: url, onStage: onStage)
            }
            await kirinkiActor.unload()
            kirinkiInstallMessage = isPT
                ? "Kirinki-110M instalado e pronto."
                : "Kirinki-110M installed and ready."
            refreshSetupStatus()
        } catch {
            kirinkiInstallMessage = L10n.message(for: error, uiLanguage)
        }
    }

    func discardPartialKirinkiDownload() async {
        guard !isInstallingCoreML else { return }
        activeInstallID = UUID()
        kirinkiInstallMessage = ""
        modelOperation = .kirinki
        defer {
            activeInstallID = nil
            modelOperation = nil
        }
        do {
            try await KirinkiCoreMLInstaller.discardKeptDownload()
        } catch {
            kirinkiInstallMessage = L10n.message(for: error, uiLanguage)
        }
    }

    func removeKirinkiModel() async {
        guard !isInstallingCoreML else { return }
        let isPT = uiLanguage.resolvedIsPortuguese
        guard !isCoreMLBusyWithDictation else {
            kirinkiInstallMessage = isPT
                ? "Finalize a gravação ou transcrição antes de remover o Kirinki-110M."
                : "Finish the active recording or transcription before removing Kirinki-110M."
            return
        }
        guard !KirinkiCoreMLModelStore.isUsingOverrideDirectory else {
            kirinkiInstallMessage = isPT
                ? "Diretório personalizado (SUSSURRO_KIRINKI_COREML_DIR) é somente leitura."
                : "Custom directory override (SUSSURRO_KIRINKI_COREML_DIR) is read-only."
            return
        }
        guard work.beginRemoval() else { return }
        modelOperation = .kirinki
        kirinkiInstallMessage = isPT ? "Removendo…" : "Removing…"
        defer {
            modelOperation = nil
            finishWork()
        }
        await warmUps[.kirinki]?.value
        await kirinkiActor.unload()
        do {
            try await KirinkiCoreMLInstaller.removeInstalled()
            kirinkiInstallMessage = isPT ? "Kirinki-110M removido." : "Kirinki-110M removed."
            refreshSetupStatus()
        } catch {
            kirinkiInstallMessage = L10n.message(for: error, uiLanguage)
        }
    }
}

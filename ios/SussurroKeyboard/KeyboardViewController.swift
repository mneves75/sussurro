import AVFAudio
import Foundation
import notify
import os
import SussurroCore
import Synchronization
import UIKit

/// Overlay that only intercepts touches landing on its interactive subviews (style menu);
/// callouts are non-interactive so typing passes straight through to the key plane.
private final class KeyboardOverlayHostView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// App Review 4.4.1 daily-driver custom keyboard (FullKeyboard architecture adapted from Hex, MIT):
/// - Transparent `KeyboardInputView` over the iOS 26/27 Liquid Glass platter, a single CoreGraphics
///   multi-touch `SussurroKeyPlaneView`, a 44pt 3-slot `SussurroStripView`, callouts and diacritics.
/// - Bilingual autocorrect (`KeyboardAutocorrectEngine` + `LearnedWordsStore` + `UILexicon`) with
///   one-Backspace revert and 3-session auto-learning.
/// - Dictation Bar mode when selected AND Full Access is ON (falls back to Full Keyboard otherwise).
/// - With Full Access ON: Voice Key supports Tap, Push-to-Talk (0.35 s hold) and Style Menu (drag up),
///   routing across Host Warm Session -> Companion -> CohereCoreML (ANE) -> AppleSpeech, with WAL,
///   `ZeroVanishingText` persistence BEFORE insertion and `KeyboardDocumentSnapshot` stale-field guard.
/// - Apple Intelligence prompt mode (✨ in the style menu): keys type into a prompt buffer; Return sends.
class KeyboardViewController: UIInputViewController {
    private static let nextControllerID = Mutex(0)
    nonisolated private static let audioSessionQueue = DispatchQueue(label: "dev.mneves.sussurro.keyboard.audiosession")

    private final class WeakController {
        weak var controller: KeyboardViewController?
        init(_ controller: KeyboardViewController) { self.controller = controller }
    }

    private final class WeakInputView {
        weak var view: KeyboardInputView?
        init(_ view: KeyboardInputView) { self.view = view }
    }

    private static var activeControllers: [Int: WeakController] = [:]
    private static var inputViews: [Int: WeakInputView] = [:]

    private struct KeyRebuildState: Equatable {
        let plane: KeyboardLayoutEngine.Plane
        let isDictationBarMode: Bool
        let isAIPromptMode: Bool
        let showNumberRow: Bool
        let showEmojiKey: Bool
        let showGlobe: Bool
        let returnType: UIReturnKeyType
        let typingLanguage: SupportedLanguage
        let width: CGFloat
        let uiLanguage: AppUILanguage
    }

    nonisolated private let keyboardID: Int
    private var layoutEngine = KeyboardLayoutEngine()
    private var activeCapture: WebKitKeyboardCapture?
    private let bridge = KeyboardBridgeStore()
    private let walWriter = KeyboardWALWriter(wal: AudioCaptureWAL(directory: AudioCaptureWAL.defaultDirectory()))
    private let historyStore: HistoryStore
    private let dictationEngine = KeyboardDictationEngine()
    private let companionClient = CompanionClient()
    private lazy var learnedWordsStore = LearnedWordsStore(defaults: keyboardDefaults, namespace: learningDefaultsNamespace)
    private var autocorrectEngine = KeyboardAutocorrectEngine()
    var spellChecker: any KeyboardSpellChecking { UITextCheckerBridge() }

    private let processStartTime = Date().timeIntervalSince1970
    private var prefs = IOSKeyboardPreferences()
    private var appSettings = AppSettings()
    private var uiLanguage: AppUILanguage = .system
    private var keyboardSessionID = 0
    private var isShown = false
    private var memoryWarned = false
    private var memoryWarnedAt: Date?
    private var launchTasks: [Task<Void, Never>] = []
    private var didLoadLexiconThisSession = false
    private var lastPasteboardChangeCount = Int.min
    private var lastPasteboardHasStrings = false
    private var lastPresenceWritten: (isVisible: Bool, at: TimeInterval)?
    private var lastKeyRebuildState: KeyRebuildState?

    // Dictation state
    private var isStartingDictation: Bool { interactionMachine.state == .startingCapture }
    private var isWarmRemoteActive: Bool { interactionMachine.state == .recordingWarmHost }
    private var isDictating: Bool {
        isStartingDictation || isWarmRemoteActive || interactionMachine.state == .recordingInKeyboard
    }
    private var isTranscribing: Bool { interactionMachine.state == .transcribing }
    private var isStoppingLocalCapture: Bool { isTranscribing && activeCapture != nil }
    private var activeJobID: String?
    private var warmMeterTask: Task<Void, Never>?
    private var warmWaitTask: Task<Void, Never>?
    private var walContinuation: AsyncStream<[Float]>.Continuation?
    private var walDrainTask: Task<Void, Never>?
    private var capturedSamples: [Float] = []
    private var lastInsertedSnapshotID: String?
    /// Jobs this keyboard started; only their transcripts are auto-inserted (SG-H3).
    private let issuedJobs = KeyboardIssuedJobLedger()
    private var undoInsertion: (target: KeyboardDocumentSnapshot, text: String)?
    private var successfulDictations = 0
    private var dictationDocumentSnapshot: KeyboardDocumentSnapshot?
    private struct InsertionOffer {
        let target: KeyboardDocumentSnapshot
        let text: String
        let isDictation: Bool
        let expires: ContinuousClock.Instant
    }
    private var offer: InsertionOffer?
    private var offerExpiry: Task<Void, Never>?
    private var pendingReceipt: (target: KeyboardDocumentSnapshot, practiceID: UUID?)?
    private let previewView = KeyboardPreviewView()
    private let speechPreview = KeyboardSpeechPreview()
    private var recordingSettings: AppSettings?
    private var recordingPreferences: IOSKeyboardPreferences?
    private var timings: KeyboardTimings { keyPlane.timings }
    private var isPushToTalkActive = false
    private var interactionMachine = KeyboardInteractionMachine()
    private lazy var voiceHaptic = UIImpactFeedbackGenerator(style: .rigid)

    // Apple Intelligence prompt state
    private var aiPromptDocumentID: UUID?
    private var isAIPromptMode: Bool { aiPromptDocumentID != nil }
    private var aiPromptBuffer = ""
    private var aiPromptStatus: String?
    private var aiPromptTask: Task<Void, Never>?

    // Typing state
    private lazy var hostText = HostText(timings: timings) { [unowned self] in textDocumentProxy }
    private var lexiconWords: [String] = []
    private var currentSuggestions: [KeyboardSuggestion] = []
    private var suggestionsToken = ""
    private var wordLists: KeyboardLexicon?
    private var lastGlide: SwipedWord?
    private var stripTarget: KeyboardDocumentSnapshot?
    private var suggestionTarget: KeyboardDocumentSnapshot?
    private var settingsToken: Int32 = -1
    private var suggestionTask: Task<Void, Never>?
    private var pendingSuggestionTarget: KeyboardDocumentSnapshot?
    private var predictionTask: Task<Void, Never>?
    private var lastAutocorrection: PendingKeyboardCorrection?
    private var correctionGeneration: String?
    private var suggestionGeneration: String?
    private var expectedAfterSpace: KeyboardDocumentSnapshot?
    /// Snapshot right after a suggestion inserted a trailing space, so a following `, . ! ? ; :` drops that space.
    private var suggestionSpaceTarget: KeyboardDocumentSnapshot?
    /// Snapshot right after a word when a trailing space was held because text after the cursor already separates it.
    private var pendingHeldSpaceTarget: KeyboardDocumentSnapshot?
    /// Tap points of consecutive real-finger ASCII letters, in pitch units of `tapTraceGeometry`.
    /// Consumed only through `TouchTrace`'s self-validation against the current token.
    private var tapTraceLetters: [Character] = []
    private var tapTracePoints: [CGPoint] = []
    private var needsBoundaryGuess = false
    private var tapTraceGeometry: TouchGeometry?
    private var allShortTaps = true
    private struct PracticeSample {
        let id: UUID
        let generation: String
        let trace: TouchTrace
        let geometry: TouchGeometry
        let landscape: Bool
    }
    private struct StandingWord {
        let word: String
        let generation: String
        let afterSpace: KeyboardDocumentSnapshot
        let practice: PracticeSample?
    }
    private var standingWord: StandingWord?
    private var practiceBinding: (id: UUID, document: UUID)?
    private var suppressedAutocorrectWord: String?
    private var lastDocumentID: UUID?
    private var showEmojiPanel = false
    private var presenceTimer: Timer?

    // Views (styleMenu and emojiContainer are created lazily and evicted on disappear/memory warning)
    private let stripView = SussurroStripView()
    private let keyPlane = SussurroKeyPlaneView()
    private var styleMenu: SussurroStyleMenuOverlay?
    private let overlayHost = KeyboardOverlayHostView()
    private let emojiController = KeyboardEmojiController()
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var metrics = KeyboardMetrics.resolve(KeyboardMetrics.Environment(
        isPad: false, isFloating: false, isLandscape: false, containerWidth: 0, screenMaxDimension: 0
    ))
    private var palette = SussurroKeyboardPalette.make(theme: .automatic, traitCollection: UITraitCollection())
    private var currentRowCount = 4
    private var lastLayoutWidth: CGFloat = 0

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        self.keyboardID = Self.nextControllerID.withLock { value in
            value += 1
            return value
        }
        let root: URL
        if let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: CohereCoreMLModelStore.appGroupIdentifier
        ) {
            root = container.appendingPathComponent("Sussurro", isDirectory: true)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            root = appSupport.appendingPathComponent("Sussurro", isDirectory: true)
        }
        self.historyStore = HistoryStore(baseDirectory: root)
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if settingsToken >= 0 { notify_cancel(settingsToken) }
        let id = keyboardID
        Task { @MainActor in
            KeyboardViewController.controllerDidDeinit(id)
        }
    }

    // MARK: - Lifecycle

    override func loadView() {
        // Mirror Hex: preserve UIKit's inputView geometry & sizing flags instead of forcing self-sizing,
        // and wire both `inputView` and `view` to `KeyboardInputView`.
        timings.begin(.launch)
        timings.sample(.launch)
        super.loadView()
        let system = inputView
        let input = KeyboardInputView(frame: system?.frame ?? .zero, inputViewStyle: system?.inputViewStyle ?? .keyboard)
        input.allowsSelfSizing = system?.allowsSelfSizing ?? false
        input.autoresizingMask = system?.autoresizingMask ?? []
        input.translatesAutoresizingMaskIntoConstraints = system?.translatesAutoresizingMaskIntoConstraints ?? true
        inputView = input
        if viewIfLoaded !== input {
            view = input
        }
        Self.activeControllers[keyboardID] = WeakController(self)
        Self.inputViews[keyboardID] = WeakInputView(input)
    }

    private static func registerSupersededRetirement(keeping activeID: Int) {
        for (id, entry) in activeControllers {
            if entry.controller == nil {
                activeControllers.removeValue(forKey: id)
                continue
            }
            if id != activeID {
                entry.controller?.retireAsSuperseded()
            }
        }
    }

    private static func controllerDidDeinit(_ id: Int) {
        activeControllers.removeValue(forKey: id)
        inputViews.removeValue(forKey: id)?.view?.unmountMountedViews()
        KeyboardWebCapturePool.shared.ownerDidDeinit(id)
    }

    private func retireAsSuperseded() {
        guard isShown else { return }
        tearDownVisibleSession(touchResetReason: "superseded")
    }

    private func tearDownVisibleSession(touchResetReason: String) {
        clearTapTrace()
        needsBoundaryGuess = false
        isShown = false
        lastAutocorrection = nil
        expectedAfterSpace = nil
        suggestionSpaceTarget = nil
        pendingHeldSpaceTarget = nil
        suppressedAutocorrectWord = nil
        lastGlide = nil
        stripTarget = nil
        hostText.forget()
        undoInsertion = nil
        invalidateOffer()
        standingWord = nil
        pendingReceipt = nil
        dictationDocumentSnapshot = nil
        endPreview()
        timings.sample(.dismissed)
        stripView.hideChip(.undoDictation)
        cancelLaunchWork()
        abandonWarmWait()
        resetAIPrompt()
        stopPresenceTimer()
        keyPlane.resetTouches(reason: touchResetReason)
        stripView.cancelPendingWork()
        closeStyleMenu()
        tearDownEmojiPanel()
        if isDictating || isStoppingLocalCapture {
            cancelDictation()
        } else {
            activeCapture = nil
            KeyboardWebCapturePool.shared.park(ownerID: keyboardID)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        dictationEngine.noteLaunch()
        reloadPreferences()
        syncCapitalization(before: hostText.read().before)
        setupViews()
        notify_register_dispatch(KeyboardBridgeStore.preferencesChangedNotification, &settingsToken, .main) { [weak self] _ in
            Task { @MainActor in self?.preferencesChanged() }
        }
        (view as? KeyboardInputView)?.onAppearanceChange = { [weak self] in
            self?.applyPalette()
        }
        applyPalette()
        applyModeVisibility()
        updateVoiceKey()
        reportPresence(isVisible: true, force: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isShown = true
        Self.activeControllers[keyboardID] = WeakController(self)
        Self.registerSupersededRetirement(keeping: keyboardID)
        lastDocumentID = KeyboardDocumentProxySafety.documentIdentifier(of: textDocumentProxy)
        keyboardSessionID = Int.random(in: 1...Int.max)
        reloadPreferences()
        logFieldTraits("appear")
        layoutEngine = KeyboardLayoutEngine()
        syncCapitalization(before: hostText.read().before)
        learnedWordsStore.reload(prunePersisted: true)
        applyPalette()
        updateVoiceKey()
        applyModeVisibility()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // iOS waits for its own edge gestures there, so Q, A, P and Space would answer late.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        configureHistoryMenu()
        deliverPendingHostTranscriptIfFresh()
        refreshVoiceStatus()
        if SharedUITextCheckerBox.shared.isWarmed || autocorrectEngine.currentWordPrefix(in: hostText.read().before).isEmpty {
            refreshSuggestions(forcePasteboardCheck: false)
        }
        reportPresence(isVisible: true, force: false)
        startPresenceTimer()
        scheduleLaunchWork()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        KeyboardDiagnostics.summary()
        tearDownVisibleSession(touchResetReason: "disappear")
        reportPresence(isVisible: false, force: true)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if (view.traitCollection.userInterfaceStyle == .dark) != palette.isDark { applyPalette() }
        let resolved = resolveMetrics()
        let width = view.bounds.width
        if resolved != metrics || width != lastLayoutWidth {
            metrics = resolved
            lastLayoutWidth = width
            rebuildKeys(force: true)
        } else {
            applyHeight(desiredKeyboardHeight)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = view.bounds.width
        if width != lastLayoutWidth {
            metrics = resolveMetrics()
            lastLayoutWidth = width
            rebuildKeys(force: true)
        }
        layoutChrome()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        refreshFromHost()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshFromHost()
    }

    private func refreshFromHost() {
        guard isShown else { return }
        let context = hostText.read()
        observeDelivery(context)
        if let aiPromptDocumentID, aiPromptDocumentID != context.target.documentID || !allowsTextDelivery {
            resetAIPrompt()
        }
        if let offer, !context.isConfirmed || offer.target != context.target || !hasFullAccess { invalidateOffer() }
        if let start = dictationDocumentSnapshot, !context.isConfirmed || context.target != start {
            dictationDocumentSnapshot = nil
            endPreview()
        }
        if let staged = standingWord, context.isConfirmed {
            let token = autocorrectEngine.currentWordPrefix(in: context.before)
            if !stillPrecedes(token, at: context, staged: staged) { standingWord = nil }
        }
        if context.target.documentID != lastDocumentID {
            lastDocumentID = context.target.documentID
            expectedAfterSpace = nil
            suggestionSpaceTarget = nil
            pendingHeldSpaceTarget = nil
            layoutEngine = KeyboardLayoutEngine()
            keyPlane.resetTouches(reason: "documentIDChanged")
            logFieldTraits("documentIDChanged")
            lastGlide = nil
            lastAutocorrection = nil
            suppressedAutocorrectWord = nil
            stripTarget = nil
            clearTapTrace()
            cancelPendingSuggestions()
        }
        syncCapitalization(before: context.before)
        rebuildKeys()
        // UIKit can report a single edit through both text and selection callbacks.
        guard context.target != (pendingSuggestionTarget ?? stripTarget) else { return }
        if context.target != expectedAfterSpace { layoutEngine.resetTapSequence() }
        if context.target != suggestionSpaceTarget { suggestionSpaceTarget = nil }
        if context.target != pendingHeldSpaceTarget { pendingHeldSpaceTarget = nil }
        refreshSuggestions(context: context)
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        endPreview()
        standingWord = nil
        invalidateOffer()
        memoryWarned = true
        memoryWarnedAt = Date()
        cancelLaunchWork()
        wordLists = nil
        KeyboardLexicon.clearSharedLoadCache()
        if isShown { loadWordListsIfNeeded() }
        autocorrectEngine = KeyboardAutocorrectEngine()
        SharedUITextCheckerBox.shared.handleMemoryWarning()
        keyPlane.handleMemoryWarning()
        if showEmojiPanel {
            tearDownEmojiPanel()
            applyModeVisibility()
        }
        if let styleMenu, styleMenu.isHidden {
            styleMenu.removeFromSuperview()
            self.styleMenu = nil
        }
        if !isDictating && !isStoppingLocalCapture {
            activeCapture = nil
            capturedSamples.removeAll(keepingCapacity: false)
        }
        KeyboardWebCapturePool.shared.handleMemoryWarning(ownerID: keyboardID)
        dictationEngine.handleMemoryWarning()
    }

    private func scheduleLaunchWork() {
        cancelLaunchWork()
        let lexiconTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(KeyboardLaunchWork.afterFirstFrame))
            guard !Task.isCancelled, let self, self.isShown else { return }
            SharedUITextCheckerBox.shared.warmUp()
            KeyboardDiagnostics.probeSpelling()
            if !self.didLoadLexiconThisSession {
                self.didLoadLexiconThisSession = true
                self.loadLexiconAsync()
            }
            self.refreshSuggestions(forcePasteboardCheck: true)
        }
        let optionalTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(KeyboardLaunchWork.optionalWorkDelay))
            guard !Task.isCancelled, let self, self.isShown, self.hasFullAccess else { return }
            let headroom = self.availableMemoryBytes()
            guard KeyboardLaunchWork.allowsOptionalWork(headroomBytes: headroom, memoryWarned: self.memoryWarned) else {
                return
            }
            KeyboardWebCapturePool.shared.prepare(ownerID: self.keyboardID, host: self.view, memoryWarned: self.memoryWarned)
            Self.allowHapticsWhileRecordingAsync()
        }
        let autoStartTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(KeyboardLaunchWork.autoStartDelay))
            guard !Task.isCancelled, let self, self.isShown, !self.memoryWarned else { return }
            self.autoStartDictationBarIfEligible()
        }
        launchTasks = [lexiconTask, optionalTask, autoStartTask]
        loadWordListsIfNeeded()
    }

    private func loadWordListsIfNeeded() {
        guard !isDictationBarMode, wordLists == nil else { return }
        // The small mapped lists can recover independently of dictation and prediction.
        let bundle = nibBundle ?? .main
        launchTasks.append(Task { @MainActor [weak self] in
            if self?.memoryWarned == true {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let available = self?.availableMemoryBytes(),
                      available >= KeyboardLaunchWork.optionalHeadroomNeeded else { return }
            }
            let lists = await KeyboardLexicon.load(from: bundle)
            guard !Task.isCancelled, let self, self.isShown else { return }
            self.wordLists = lists
            if lists.isReady {
                self.timings.mark(.vocabulary, since: .launch)
                self.timings.sample(.lists)
            }
            // A word can already be on the strip when a delayed load completes.
            if !self.suggestionsToken.isEmpty, self.suggestionTask == nil, self.stripTarget != nil {
                self.refreshSuggestions()
            }
        })
    }

    private func cancelLaunchWork() {
        cancelPendingSuggestions()
        cancelPrediction()
        launchTasks.forEach { $0.cancel() }
        launchTasks.removeAll()
    }

    private nonisolated static func allowHapticsWhileRecordingAsync() {
        audioSessionQueue.async {
            try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
        }
    }

    func availableMemoryBytes() -> UInt64 {
        #if os(iOS)
        return UInt64(os_proc_available_memory())
        #else
        return 0
        #endif
    }

    var keyboardDefaults: UserDefaults? { bridge.sharedDefaults }
var learningDefaultsNamespace: String { CohereCoreMLModelStore.appGroupIdentifier }

    private func reloadPreferences() {
        if let defaults = keyboardDefaults {
            prefs = IOSKeyboardPreferences.load(from: defaults)
            appSettings = AppSettings.load(from: defaults)
        } else {
            prefs = IOSKeyboardPreferences()
            appSettings = AppSettings()
        }
        uiLanguage = AppUILanguage(rawValue: prefs.uiLanguageCode) ?? .system
        keyPlane.feedback = SussurroKeyPlaneView.Feedback(
            inputClicks: prefs.keySounds,
            hapticIntensity: hapticIntensity,
            keyPopups: prefs.keyPopups
        )
    }

    private func preferencesChanged() {
        guard isShown else { return }
        let previous = prefs
        let settings = appSettings
        reloadPreferences()
        if !prefs.typing.previewLocalDictation || prefs.presentationMode != previous.presentationMode { endPreview() }
        if previous.typing != prefs.typing || previous.presentationMode != prefs.presentationMode { standingWord = nil }
        if learnedWordsStore.reload() {
            standingWord = nil
            suppressedAutocorrectWord = nil
            lastGlide = nil
            currentSuggestions = []
            stripView.setSuggestions([])
        }
        guard previous != prefs || settings != appSettings else {
            refreshSuggestions()
            return
        }
        if previous.showNumberRow != prefs.showNumberRow || previous.showEmojiKey != prefs.showEmojiKey
            || previous.presentationMode != prefs.presentationMode || previous.typing.swipeTyping != prefs.typing.swipeTyping {
            keyPlane.resetTouches(reason: "prefsChanged")
        }
        if previous.typing.swipeTyping != prefs.typing.swipeTyping || previous.presentationMode != prefs.presentationMode {
            loadWordListsIfNeeded()
        }
        if !prefs.typing.swipeTyping { lastGlide = nil }
        applyPalette()
        syncCapitalization(before: hostText.read().before)
        refreshVoiceStatus()
        refreshSuggestions()
    }

    private func persistStyle() {
        guard let defaults = keyboardDefaults else { return }
        var latest = IOSKeyboardPreferences.load(from: defaults)
        latest.formatting.style = prefs.formatting.style
        latest.save(to: defaults)
    }

    private func reportPresence(isVisible: Bool, force: Bool = false) {
        guard hasFullAccess else {
            // Without Full Access the App Group container may be non-writable; fail softly.
            return
        }
        let now = Date().timeIntervalSince1970
        if !force, let last = lastPresenceWritten, last.isVisible == isVisible, (now - last.at) < 4.5 {
            return
        }
        lastPresenceWritten = (isVisible: isVisible, at: now)
        bridge.writePresence(KeyboardPresenceReport(
            hasFullAccess: hasFullAccess,
            isVisible: isVisible,
            processStartTime: processStartTime,
            successfulDictationCount: successfulDictations
        ))
    }

    private func startPresenceTimer() {
        presenceTimer?.invalidate()
        presenceTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isShown else { return }
                self.reportPresence(isVisible: true, force: true)
            }
        }
    }

    private func stopPresenceTimer() {
        presenceTimer?.invalidate()
        presenceTimer = nil
    }

    // MARK: - View Setup & Layout

    private func setupViews() {
        view.backgroundColor = .clear
        view.isOpaque = false

        applyHeight(desiredKeyboardHeight)

        let inputView = view as? KeyboardInputView
        stripView.delegate = self
        view.addSubview(stripView)
        inputView?.noteMountedSubview(stripView)

        keyPlane.delegate = self
        keyPlane.onInputModeListEvent = { [weak self] event in
            guard let self else { return }
            self.handleInputModeList(from: self.keyPlane, with: event)
        }
        view.addSubview(keyPlane)
        view.addSubview(previewView)
        inputView?.noteMountedSubview(keyPlane)

        overlayHost.backgroundColor = .clear
        overlayHost.clipsToBounds = false
        view.addSubview(overlayHost)
        inputView?.noteMountedSubview(overlayHost)
        keyPlane.calloutHost = overlayHost
    }

    private func ensureStyleMenu() -> SussurroStyleMenuOverlay {
        if let styleMenu {
            return styleMenu
        }
        let menu = SussurroStyleMenuOverlay()
        menu.onSelect = { [weak self] style in self?.selectStyle(style) }
        menu.onOpenApp = { [weak self] in
            self?.closeStyleMenu()
            self?.openContainingApp(request: .home)
        }
        menu.onAIPrompt = { [weak self] in
            self?.closeStyleMenu()
            self?.toggleAIPromptBar()
        }
        overlayHost.addSubview(menu)
        styleMenu = menu
        layoutChrome()
        return menu
    }

    private func ensureEmojiContainer() -> UIView {
        emojiController.onBackToLetters = { [weak self] in
            guard let self else { return }
            self.tearDownEmojiPanel()
            self.layoutEngine.plane = .lettersLower
            self.syncCapitalization(before: self.hostText.read().before)
            self.applyModeVisibility()
            self.refreshSuggestions()
        }
        emojiController.onDelete = { [weak self] in
            guard let self else { return }
            if self.isAIPromptMode, self.handleAIPromptAction(.backspace(isRepeat: false)) { return }
            self.handleBackspace(isRepeat: false)
        }
        emojiController.onSelectEmoji = { [weak self] emoji in
            guard let self else { return }
            if self.isAIPromptMode {
                _ = self.handleAIPromptAction(.character(emoji))
            } else {
                let context = self.hostText.read()
                let hadHeldSpace = self.pendingHeldSpaceTarget == context.target
                self.suggestionSpaceTarget = nil
                self.pendingHeldSpaceTarget = nil
                self.hostText.insertText((hadHeldSpace ? " " : "") + emoji)
                self.lastAutocorrection = nil
            }
            self.prefs.recentEmojis.removeAll { $0 == emoji }
            self.prefs.recentEmojis.insert(emoji, at: 0)
            if self.prefs.recentEmojis.count > 12 {
                self.prefs.recentEmojis = Array(self.prefs.recentEmojis.prefix(12))
            }
            if let defaults = self.keyboardDefaults {
                var latest = IOSKeyboardPreferences.load(from: defaults)
                latest.recentEmojis = self.prefs.recentEmojis
                latest.save(to: defaults)
            }
            self.refreshSuggestions(forcePasteboardCheck: false)
        }
        emojiController.recentEmojisProvider = { [weak self] in
            self?.prefs.recentEmojis ?? []
        }
        return emojiController.ensureContainer(
            in: view,
            below: overlayHost,
            uiLanguage: uiLanguage,
            globeTarget: needsInputModeSwitchKey ? self : nil,
            globeAction: needsInputModeSwitchKey ? #selector(handleInputModeList(from:with:)) : nil,
            palette: palette,
            recentEmojis: prefs.recentEmojis,
            layoutCallback: { [weak self] in self?.layoutChrome() }
        )
    }

    private func tearDownEmojiPanel() {
        showEmojiPanel = false
        emojiController.tearDown()
    }

    private func resolveMetrics() -> KeyboardMetrics {
        let isPad = traitCollection.userInterfaceIdiom == .pad
        let width = view.bounds.width
        let isFloating = isPad && width > 0 && width < 520
        let screenBounds = view.window?.windowScene?.screen.bounds ?? view.bounds
        let isLandscape = isPad
            ? screenBounds.width > screenBounds.height
            : traitCollection.verticalSizeClass == .compact
        return KeyboardMetrics.resolve(KeyboardMetrics.Environment(
            isPad: isPad,
            isFloating: isFloating,
            isLandscape: isLandscape,
            containerWidth: width,
            screenMaxDimension: max(screenBounds.width, screenBounds.height)
        ))
    }

    private func layoutChrome() {
        let bounds = view.bounds
        let stripY = metrics.topClearance + metrics.stripTop
        stripView.frame = CGRect(x: 0, y: stripY, width: bounds.width, height: metrics.stripHeight)
        let keysY = stripY + metrics.stripHeight
        let keyArea = CGRect(x: 0, y: keysY, width: bounds.width, height: max(0, bounds.height - keysY))
        keyPlane.frame = keyArea
        previewView.frame = keyArea
        overlayHost.frame = bounds

        emojiController.layout(in: keyArea, metrics: metrics)

        if let styleMenu {
            // Narrow keyboards lend the whole strip to the six style/menu actions.
            let trailing = stripView.voiceLayout.action.minX
            let end = trailing >= 370 ? trailing : bounds.width
            let menuWidth = max(0, min(480, end - 8))
            styleMenu.frame = CGRect(
                x: end - 4 - menuWidth,
                y: stripY,
                width: menuWidth,
                height: metrics.stripHeight
            )
        }
    }

    private var isDictationBarMode: Bool {
        hasFullAccess && prefs.presentationMode == .dictationBar
    }

    private var desiredKeyboardHeight: CGFloat {
        metrics.totalHeight(rowCount: currentRowCount)
    }

    private func applyHeight(_ height: CGFloat) {
        guard let keyboardHeightConstraint else {
            let constraint = view.heightAnchor.constraint(equalToConstant: height)
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
            keyboardHeightConstraint = constraint
            preferredContentSize.height = height
            return
        }
        guard keyboardHeightConstraint.constant != height else { return }
        UIView.performWithoutAnimation {
            keyboardHeightConstraint.constant = height
            preferredContentSize.height = height
        }
    }

    private var shiftState: SussurroKeyPlaneView.ShiftState {
        switch layoutEngine.plane {
        case .lettersUpper: .upper
        case .capsLock: .capsLock
        case .lettersLower, .numbers, .symbols: .lower
        }
    }

    private func rebuildKeys(force: Bool = false) {
        let state = KeyRebuildState(
            plane: layoutEngine.plane,
            isDictationBarMode: isDictationBarMode,
            isAIPromptMode: isAIPromptMode,
            showNumberRow: prefs.showNumberRow,
            showEmojiKey: prefs.showEmojiKey,
            showGlobe: needsInputModeSwitchKey,
            returnType: textDocumentProxy.returnKeyType ?? .default,
            typingLanguage: prefs.typing.language.resolve(dictation: appSettings.language),
            width: view.bounds.width,
            uiLanguage: uiLanguage
        )
        guard force || state != lastKeyRebuildState else {
            applyHeight(desiredKeyboardHeight)
            return
        }
        lastKeyRebuildState = state

        let rows: [[String]]
        if state.isDictationBarMode {
            rows = [["🌐", "space", "⌫", "return"]]
        } else {
            rows = layoutEngine.rowsForCurrentPlane(
                includeNumberRow: state.showNumberRow,
                includeEmojiKey: state.showEmojiKey
            )
        }
        let keys = SussurroKeyboardLayout.layoutKeys(
            rows: rows,
            width: state.width,
            metrics: metrics,
            showGlobe: state.showGlobe
        )
        let returnUsesAction = switch state.returnType {
        case .go, .search, .send, .done, .join, .route, .emergencyCall, .continue, .google, .yahoo: true
        default: state.isAIPromptMode
        }
        let returnLabel = state.isAIPromptMode
            ? KeyboardCopy.aiSend(uiLanguage)
            : L10n.kbdReturn(uiLanguage, typeCode: state.returnType.rawValue)
        keyPlane.configure(
            keys: keys,
            metrics: metrics,
            shiftState: shiftState,
            spaceLabel: L10n.kbdSpace(uiLanguage),
            returnLabel: returnLabel,
            returnUsesAction: returnUsesAction,
            language: uiLanguage,
            languageMark: state.isDictationBarMode || state.isAIPromptMode ? nil
                : (state.typingLanguage == .en ? "EN PT" : "PT EN"),
            showReturnSymbol: state.returnType == .default && !state.isAIPromptMode
        )
        currentRowCount = rows.count
        applyHeight(desiredKeyboardHeight)
    }

    private func applyPalette() {
        palette = .make(theme: prefs.theme, traitCollection: view.traitCollection)
        keyPlane.apply(palette: palette)
        previewView.apply(palette: palette)
        stripView.apply(palette: palette)
        emojiController.apply(palette: palette)
        if let styleMenu, !styleMenu.isHidden {
            styleMenu.configure(selected: prefs.formatting.style, language: uiLanguage, palette: palette)
        }
    }

    private func applyModeVisibility() {
        // Keep the insertion point stable until the persisted transcript is delivered.
        let dictationActive = isDictating || isTranscribing
        if !dictationActive && !previewView.isHidden { endPreview() }
        keyPlane.isHidden = showEmojiPanel && !dictationActive
        keyPlane.isUserInteractionEnabled = !dictationActive
        keyPlane.accessibilityElementsHidden = dictationActive
        if showEmojiPanel && !dictationActive {
            let container = ensureEmojiContainer()
            container.isHidden = false
        } else {
            emojiController.containerView?.isHidden = true
        }
        rebuildKeys(force: false)
    }

    private func loadLexiconAsync() {
        // UIKit calls back on a background XPC queue; @Sendable prevents Swift 6 @MainActor
        // executor assertion (EXC_BREAKPOINT / SIGTRAP) before hopping onto MainActor.
        requestSupplementaryLexicon { @Sendable [weak self] lexicon in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lexiconWords = lexicon.entries.map(\.userInput).filter { !$0.isEmpty }
                if self.isShown { self.refreshSuggestions() }
            }
        }
    }

    // MARK: - Suggestions & Autocorrect

    private var autocorrectEnabledForField: Bool {
        textDocumentProxy.autocorrectionType != .no && isProseKeyboard
    }

    private var allowsSmartPunctuationForField: Bool {
        guard isProseKeyboard else { return false }
        let proxy = textDocumentProxy
        if proxy.keyboardType == .asciiCapable { return false }
        if let contentType = (proxy.textContentType as UITextContentType??) ?? nil {
            switch contentType {
            case .password, .newPassword, .oneTimeCode, .username, .emailAddress, .URL,
                 .creditCardNumber, .creditCardSecurityCode, .telephoneNumber:
                return false
            default:
                break
            }
        }
        return true
    }

    private var smartQuotesEnabledForField: Bool {
        allowsSmartPunctuationForField && textDocumentProxy.smartQuotesType != .no
    }

    private var smartDashesEnabledForField: Bool {
        allowsSmartPunctuationForField && textDocumentProxy.smartDashesType != .no
    }

    private var isProseKeyboard: Bool {
        let proxy = textDocumentProxy
        if proxy.isSecureTextEntry == true { return false }
        switch proxy.keyboardType {
        case .URL?, .emailAddress?, .webSearch?, .numberPad?, .phonePad?, .decimalPad?, .asciiCapableNumberPad?:
            return false
        default:
            return true
        }
    }

    /// Field traits as raw enum values, so a host that disables swipe or correction is visible.
    private func logFieldTraits(_ moment: String) {
        guard KeyboardDiagnostics.enabled else { return }
        let proxy = textDocumentProxy
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        KeyboardDiagnostics.event("field", "at=\(moment) build=\(build) kb=\(proxy.keyboardType?.rawValue ?? -1)"
            + " ac=\(proxy.autocorrectionType?.rawValue ?? -1) sc=\(proxy.spellCheckingType?.rawValue ?? -1)"
            + " contentType=\((proxy.textContentType ?? nil) != nil) secure=\(proxy.isSecureTextEntry ?? false)"
            + " full=\(hasFullAccess) prose=\(isProseKeyboard) acField=\(autocorrectEnabledForField)"
            + " prefAC=\(prefs.typing.autocorrection) prefSwipe=\(prefs.typing.swipeTyping)"
            + " language=\(prefs.typing.language.resolve(dictation: appSettings.language).rawValue)"
            + " vocabulary=\(wordLists != nil) practice=\(KeyboardDiagnostics.practiceActive)")
    }

    private func cancelPendingSuggestions() {
        suggestionTask?.cancel()
        suggestionTask = nil
        pendingSuggestionTarget = nil
    }

    private func clearTapTrace() {
        allShortTaps = true
        tapTraceLetters.removeAll(keepingCapacity: true)
        tapTracePoints.removeAll(keepingCapacity: true)
        tapTraceGeometry = nil
    }

    private func noteTapTrace(for action: SussurroKeyPlaneView.Action, plane: SussurroKeyPlaneView) {
        if case let .character(value) = action {
            // Word-ending punctuation commits the word first and clears the trace afterwards.
            if [".", ",", "!", "?", ":", ";"].contains(value) { return }
            guard value.count == 1, let ch = value.lowercased().first, ch >= "a", ch <= "z",
                  let point = plane.currentLetterTouchPoint else {
                clearTapTrace()
                return
            }
            if tapTraceLetters.count >= 32 { clearTapTrace() }
            if tapTraceGeometry == nil { tapTraceGeometry = currentTouchGeometry(for: plane) }
            guard let geometry = tapTraceGeometry, geometry.isUsable else {
                clearTapTrace()
                return
            }
            allShortTaps = allShortTaps && plane.currentLetterIsShortTap
            tapTraceLetters.append(ch)
            tapTracePoints.append(geometry.pitchPoint(point))
            return
        }
        switch action {
        case .space, .shift, .shiftDown, .shiftUp:
            break   // Space consumes and clears the trace in commitWordBoundary; Shift leaves token letters unchanged.
        case .layerSwitch:
            tapTraceGeometry = nil   // Keep letters for boundary punctuation; recompute geometry on next letter tap.
        default:
            clearTapTrace()         // Return, cursor moves, backspace, emoji, globe all end or alter the trace.
        }
    }

    private func currentTouchGeometry(for plane: SussurroKeyPlaneView) -> TouchGeometry? {
        var viewCenters: [Character: CGPoint] = [:]
        for key in plane.keys {
            guard let label = key.character, label.count == 1,
                  let ch = label.lowercased().first, ch >= "a", ch <= "z" else { continue }
            viewCenters[ch] = CGPoint(x: key.frame.midX, y: key.frame.midY)
        }
        guard viewCenters.count == 26, let q = viewCenters["q"] else { return nil }
        let topRow = viewCenters.values.filter { abs($0.y - q.y) < 1 }.sorted { $0.x < $1.x }
        var gaps: [CGFloat] = []
        for pair in zip(topRow, topRow.dropFirst()) {
            let d = pair.1.x - pair.0.x
            if d > 1 { gaps.append(d) }
        }
        gaps.sort()
        guard !gaps.isEmpty else { return nil }
        let pitchW = gaps[gaps.count / 2]
        let pitchH = viewCenters["a"].map { abs($0.y - q.y) > 1 ? abs($0.y - q.y) : pitchW } ?? pitchW
        var pitchCenters: [Character: CGPoint] = [:]
        for (ch, point) in viewCenters {
            pitchCenters[ch] = CGPoint(x: (point.x - q.x) / pitchW, y: (point.y - q.y) / pitchH)
        }
        return TouchGeometry(centers: pitchCenters, origin: q, pitch: CGSize(width: pitchW, height: pitchH))
    }

    private func currentTouchTrace() -> TouchTrace? {
        guard !tapTraceLetters.isEmpty, tapTraceLetters.count == tapTracePoints.count,
              let geometry = tapTraceGeometry, geometry.isUsable else { return nil }
        return TouchTrace(letters: tapTraceLetters, points: tapTracePoints, centers: geometry.centers)
    }

    private enum SpellingPass { case typing, pause, boundary }

    private func refreshSuggestions(context supplied: TypingContext? = nil, forcePasteboardCheck: Bool = false,
                                    pass: SpellingPass = .typing) {
        cancelPendingSuggestions()
        cancelPrediction()
        guard !keyPlane.isTrackpadActive else { return }
        if showEmojiPanel {
            stripView.hideChip(.paste)
            stripView.setSuggestions([])
            return
        }
        let context = supplied ?? hostText.read()
        let target = context.target
        if let lastGlide, lastGlide.expected == target {
            stripTarget = target
            currentSuggestions = lastGlide.choices
            suggestionsToken = ""
            stripView.setSuggestions(currentSuggestions)
            updatePasteChip(target: target, forceCheck: false)
            return
        }
        lastGlide = nil
        // The strip follows as soon as the host shows the last edit.
        guard context.isConfirmed else { return }
        stripTarget = target
        let before = context.before
        if lastAutocorrection?.canRevert(at: target, before: before) == false { lastAutocorrection = nil }
        guard target.selectedText.isEmpty, !target.cursorInsideWord else {
            currentSuggestions = []
            suggestionsToken = ""
            stripView.setSuggestions([])
            stripView.hideChip(.paste)
            return
        }
        let language = prefs.typing.language.resolve(dictation: appSettings.language)
        suggestionsToken = autocorrectEngine.currentWordPrefix(in: before)
        autocorrectEngine.isAutocorrectEnabled = prefs.typing.autocorrection && autocorrectEnabledForField
            && suppressedAutocorrectWord?.lowercased() != suggestionsToken.lowercased()
        #if DEBUG || SUSSURRO_DIAGNOSTICS
        autocorrectEngine.completionMode = prefs.typing.testContextualCompletions ? .split : .baseline
        #endif
        let quick = QuickSpelling(spellChecker, allowGuesses: pass == .boundary)
        let learned = prefs.typing.learnsTyping && canLearnTypedWords && target.documentID != nil
            ? learnedWordsStore.suggestionSnapshot() : (words: [], rejections: [], generation: nil)
        suggestionGeneration = learned.generation
        currentSuggestions = autocorrectEngine.suggestions(
            contextBefore: before,
            primaryLanguage: language,
            checker: pass == .pause ? spellChecker : quick,
            learnedWords: learned.words,
            personalVocabulary: appSettings.personalVocabulary,
            replacementRules: appSettings.replacementRules,
            lexiconTerms: lexiconWords,
            pendingRevert: lastAutocorrection?.edit,
            lexicon: wordLists,
            touchTrace: calibratedTrace(for: context),
            rejectedCorrections: learned.rejections
        )
        if currentSuggestions.contains(where: { $0.replacement != suggestionsToken }) {
            timings.mark(.useful, since: .edit)
        }
        if pass != .typing || !quick.skippedGuesses { timings.mark(.settled, since: .edit) }
        needsBoundaryGuess = quick.skippedGuesses && !currentSuggestions.contains(where: \.willAutoReplace)
        if KeyboardDiagnostics.enabled, KeyboardDiagnostics.practiceActive, !suggestionsToken.isEmpty {
            KeyboardDiagnostics.event("ac.slots", "token=\(suggestionsToken) auto=\(autocorrectEngine.isAutocorrectEnabled) "
                + currentSuggestions.map { $0.replacement + ($0.willAutoReplace ? "*" : "") }.joined(separator: "|"))
        }
        // Generic next words would otherwise occupy the strip before the first keystroke.
        let initialPredictions = (before ?? "").isEmpty && currentSuggestions.allSatisfy { $0.kind == .nextWord }
        stripView.setSuggestions(initialPredictions ? [] : currentSuggestions)
        updatePasteChip(target: target, forceCheck: forcePasteboardCheck)
        if pass == .typing, quick.needsFollowUp {
            suggestionTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard let self, self.isShown, !Task.isCancelled else { return }
                let current = self.hostText.read()
                guard current.target == target else { return }
                self.refreshSuggestions(context: current, pass: .pause)
            }
        }
        guard prefs.typing.predictWithAppleIntelligence, suggestionsToken.isEmpty,
              lastAutocorrection == nil, canPredictNextWord else { return }
        guard let context = KeyboardNextWord.context(from: target) else { return }
        predictionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
            guard self?.canPredictNextWord == true,
                  self?.currentDocumentSnapshot() == target,
                  let output = await KeyboardNextWord.predict(context: context, language: language),
                  !Task.isCancelled, let self, self.canPredictNextWord,
                  self.currentDocumentSnapshot() == target,
                  self.wordLists?.allowsSuggestion(output) == true else { return }
            let updated = KeyboardNextWord.adding(output, to: self.currentSuggestions)
            guard updated != self.currentSuggestions else { return }
            self.suggestionTarget = target
            self.currentSuggestions = updated
            self.stripView.setSuggestions(updated)
        }
    }

    private var canPredictNextWord: Bool {
        isShown && !isDictationBarMode && !showEmojiPanel && !isAIPromptMode
            && !isDictating && !isStoppingLocalCapture && !isTranscribing
            && !keyPlane.isTrackpadActive && stripView.activeChip == nil
            && canLearnTypedWords && textDocumentProxy.inlinePredictionType != .no
            && KeyboardLaunchWork.allowsOptionalWork(headroomBytes: availableMemoryBytes(), memoryWarned: memoryWarned)
    }

    private func cancelPrediction() {
        predictionTask?.cancel()
        predictionTask = nil
        if suggestionTarget != nil {
            suggestionTarget = nil
            currentSuggestions = Array(currentSuggestions.prefix(2))
            stripView.setSuggestions(currentSuggestions)
        }
    }

    private func canOfferPaste(at target: KeyboardDocumentSnapshot) -> Bool {
        hasFullAccess && !isAIPromptMode && !showEmojiPanel
            && target.beforeInputTail.isEmpty && target.afterInputHead.isEmpty && target.selectedText.isEmpty
    }

    private func updatePasteChip(target: KeyboardDocumentSnapshot, forceCheck: Bool) {
        guard canOfferPaste(at: target) else {
            stripView.hideChip(.paste)
            return
        }
        let changeCount = UIPasteboard.general.changeCount
        if forceCheck || changeCount != lastPasteboardChangeCount {
            lastPasteboardChangeCount = changeCount
            lastPasteboardHasStrings = UIPasteboard.general.hasStrings
        }
        if lastPasteboardHasStrings {
            if stripView.activeChip == nil {
                stripView.showChip(.paste, message: nil, actionTitle: L10n.kbdPaste(uiLanguage), dismissible: true)
            }
        } else {
            stripView.hideChip(.paste)
        }
    }

    private func syncCapitalization(before: String?) {
        guard !isAIPromptMode else { return }
        let mode = prefs.autoCapitalization ? (textDocumentProxy.autocapitalizationType ?? .sentences) : .none
        layoutEngine.applyAutoCapitalization(contextBefore: before, hasText: textDocumentProxy.hasText, mode: mode)
    }

    /// Every edit ends the choice between readings of the last swipe, except that swipe itself.
    private func refreshAfterEdit(deferSpelling: Bool = false, swiped: SwipedWord? = nil) {
        lastGlide = swiped
        let context = hostText.read()
        observeDelivery(context)
        syncCapitalization(before: context.before)
        rebuildKeys()
        guard deferSpelling, isShown else {
            refreshSuggestions(context: context)
            return
        }

        // Coalesce edits in this turn. Don't hold the selection back by a fixed timer.
        cancelPrediction()
        suggestionTask?.cancel()
        pendingSuggestionTarget = context.target
        suggestionTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, let self, self.isShown else { return }
            self.refreshSuggestions()
        }
    }

    /// Space / closing punctuation / return: applies an active `primary(autoReplace: true)` correction.
    private func commitWordBoundary(_ boundary: String, context supplied: TypingContext? = nil) {
        let context = supplied ?? hostText.read()
        let previous = standingWord
        standingWord = nil
        guard context.isConfirmed else {
            // The host may have refused the last edit, so a correction could delete the wrong letters.
            hostText.insertText(boundary)
            lastAutocorrection = nil
            suppressedAutocorrectWord = nil
            clearTapTrace()
            return
        }
        let before = context.before
        let token = autocorrectEngine.currentWordPrefix(in: before)
        if !token.isEmpty, prefs.typing.autocorrection, autocorrectEnabledForField,
           context.target.documentID == lastDocumentID,
           pendingSuggestionTarget != nil || stripTarget != context.target || token != suggestionsToken || needsBoundaryGuess {
            refreshSuggestions(context: context, pass: .boundary)
        }
        let suppressed = suppressedAutocorrectWord?.lowercased() == token.lowercased()
        suppressedAutocorrectWord = nil

        if let primary = currentSuggestions.first(where: \.willAutoReplace),
           !suppressed, prefs.typing.autocorrection, autocorrectEnabledForField,
           token == suggestionsToken, let target = stripTarget,
           let correction = primary.commit(token: token, boundary: boundary, target: target,
                                           current: currentDocumentSnapshot(), before: before, input: hostText) {
            correctionGeneration = suggestionGeneration
            lastAutocorrection = correction
            clearTapTrace()
            KeyboardDiagnostics.event("ac.commit", KeyboardDiagnostics.practiceActive ? "from=\(token) to=\(primary.replacement)" : "")
            return
        }
        if KeyboardDiagnostics.enabled, !token.isEmpty {
            let why = suppressed ? "suppressed" : !prefs.typing.autocorrection ? "prefOff" : !autocorrectEnabledForField ? "fieldOff"
                : token != suggestionsToken ? "staleToken" : currentSuggestions.contains(where: \.willAutoReplace) ? "commitRefused" : "noAuto"
            KeyboardDiagnostics.event("ac.keep", "why=\(why)" + (KeyboardDiagnostics.practiceActive ? " token=\(token)" : ""))
        }

        if boundary == " ", !suppressed {
            stageOrConfirm(token: token, context: context, previous: previous)
        }
        hostText.insertText(boundary)
        lastAutocorrection = nil
        clearTapTrace()
    }

    /// Passive learning is limited to ordinary prose fields (see `KeyboardLearningPolicy`).
    private var canLearnTypedWords: Bool {
        let proxy = textDocumentProxy
        let kind: KeyboardFieldKeyboardKind
        switch proxy.keyboardType {
        case .emailAddress?: kind = .emailAddress
        case .URL?: kind = .url
        case .webSearch?: kind = .webSearch
        case .numberPad?: kind = .numberPad
        case .phonePad?: kind = .phonePad
        case .decimalPad?: kind = .decimalPad
        case .asciiCapableNumberPad?: kind = .asciiCapableNumberPad
        default: kind = .standard
        }
        // UITextInputTraits has an optional getter whose value can itself be nil.
        guard let contentType = proxy.textContentType as UITextContentType?? else { return false }
        return KeyboardLearningPolicy.shouldLearnTypedWords(
            autocorrectEnabled: autocorrectEnabledForField,
            isSecureTextEntry: proxy.isSecureTextEntry ?? false,
            textContentType: contentType?.rawValue,
            keyboardKind: kind,
            spellCheckingDisabled: proxy.spellCheckingType == .no
        )
    }

    private var passiveLearningEnabled: Bool {
        guard prefs.typing.autocorrection, prefs.typing.learnsTyping, canLearnTypedWords,
              let defaults = keyboardDefaults else { return false }
        let live = IOSKeyboardPreferences.load(from: defaults).typing
        return live.learnsTyping && live.autocorrection
    }

    private func stillPrecedes(_ next: String, at context: TypingContext, staged: StandingWord) -> Bool {
        let expected = staged.afterSpace
        guard context.target.documentID == expected.documentID, context.target.selectedText.isEmpty,
              context.target.afterInputHead == expected.afterInputHead, let before = context.before,
              before.hasSuffix(next) else { return false }
        return before.dropLast(next.count).hasSuffix(expected.beforeInputTail)
    }

    private var landscape: Bool {
        if traitCollection.userInterfaceIdiom == .pad, let bounds = view.window?.windowScene?.screen.bounds {
            return bounds.width > bounds.height
        }
        return traitCollection.verticalSizeClass == .compact
    }

    private func practiceID(for target: KeyboardDocumentSnapshot) -> UUID? {
        guard prefs.typing.calibrateTouches, allShortTaps, let document = target.documentID,
              let id = PracticeDictationReceipt.activeID else { return nil }
        if practiceBinding?.id != id { practiceBinding = (id, document) }
        return practiceBinding?.document == document ? id : nil
    }

    private func calibratedTrace(for context: TypingContext) -> TouchTrace? {
        guard let trace = currentTouchTrace() else { return nil }
        guard let geometry = tapTraceGeometry, let defaults = keyboardDefaults, context.isConfirmed,
              practiceID(for: context.target) != nil, passiveLearningEnabled else { return trace }
        return KeyboardTouchCalibration.adjusted(trace, geometry: geometry, practice: true, in: defaults,
                                                 landscape: landscape)
    }

    private func stageOrConfirm(token: String, context: TypingContext, previous: StandingWord?) {
        let target = context.target
        guard isShown, !token.isEmpty, target.documentID != nil, target.documentID == lastDocumentID,
              target.selectedText.isEmpty, !target.cursorInsideWord, let wordLists, wordLists.isReady,
              !ProtectedSpanScanner.protectsEnd(of: target.beforeInputTail),
              let trace = currentTouchTrace(), trace.points(for: token) != nil,
              let generation = learnedWordsStore.currentGeneration, passiveLearningEnabled else { return }

        let practice = practiceID(for: target)
        if let previous, previous.generation == generation, stillPrecedes(token, at: context, staged: previous) {
            if let sample = previous.practice, sample.id == practice, let defaults = keyboardDefaults,
               sample.geometry == tapTraceGeometry, sample.landscape == landscape {
                KeyboardTouchCalibration.recordAccepted(sample.trace, geometry: sample.geometry, practice: true,
                    in: defaults, landscape: landscape, expectedGeneration: sample.generation)
            }
            if previous.practice == nil {
                learnedWordsStore.recordStandingWord(previous.word, sessionID: keyboardSessionID, generation: generation)
            }
        }

        let sample: PracticeSample?
        if let practice, let geometry = tapTraceGeometry, let defaults = keyboardDefaults,
           wordLists.contains(token) {
            sample = PracticeSample(id: practice, generation: KeyboardTouchCalibration.generation(in: defaults),
                                    trace: trace, geometry: geometry, landscape: landscape)
        } else {
            guard token.utf8.count <= LearnedWordsStore.maxWordBytes, token.count >= 3,
                  !learnedWordsStore.contains(token), !wordLists.contains(token),
                  !spellChecker.isWordValid(token, language: KeyboardAutocorrectEngine.ptBRLocale),
                  !spellChecker.isWordValid(token, language: KeyboardAutocorrectEngine.enUSLocale) else { return }
            sample = nil
        }
        let expected = TypingContext(context, replacing: 0, with: " ").target
        standingWord = StandingWord(word: token, generation: generation, afterSpace: expected, practice: sample)
    }

    private func insertCharacter(_ character: String) {
        dismissTransientChips()
        let isJoiner = KeyboardSmartPunctuation.isSuggestionJoiner(character)
        let isSmartTrigger = (character == "\"" || character == "'" || character == "-")
            && (smartQuotesEnabledForField || smartDashesEnabledForField)
        let hasPendingState = suggestionSpaceTarget != nil || pendingHeldSpaceTarget != nil || lastGlide != nil
        guard isJoiner || isSmartTrigger || hasPendingState else {
            hostText.insertText(character)
            lastAutocorrection = nil
            layoutEngine.didTypeCharacter()
            refreshAfterEdit(deferSpelling: character.first?.isLetter == true)
            return
        }
        let context = hostText.read()
        let hadSuggestionSpace = suggestionSpaceTarget == context.target
        let hadHeldSpace = pendingHeldSpaceTarget == context.target
        suggestionSpaceTarget = nil
        pendingHeldSpaceTarget = nil

        if isJoiner {
            if hadHeldSpace {
                hostText.insertText(character)
                lastAutocorrection = nil
            } else if hadSuggestionSpace, context.isConfirmed, context.before?.hasSuffix(" ") == true {
                hostText.deleteBackward()
                hostText.insertText(character)
                lastAutocorrection = nil
            } else {
                commitWordBoundary(character, context: context)
            }
        } else {
            let needsHeldSpace = hadHeldSpace && (character.first.map { !$0.isWhitespace && !KeyboardSmartPunctuation.closingMarks.contains($0) } ?? false)
            if !needsHeldSpace, context.isConfirmed, context.target.selectedText.isEmpty,
               KeyboardSmartPunctuation.shouldConvertDoubleHyphen(character, before: context.before, smartDashes: smartDashesEnabledForField) {
                hostText.deleteBackward()
                hostText.insertText(KeyboardSmartPunctuation.emDash)
            } else {
                let prevChar: Character? = needsHeldSpace ? " " : context.before?.last
                let rendered = smartQuotesEnabledForField
                    ? KeyboardSmartPunctuation.curledQuote(character, after: prevChar)
                    : character
                let separate = needsHeldSpace || (character.first?.isLetter == true && lastGlide.map { $0.expected == currentDocumentSnapshot() } == true)
                hostText.insertText(separate ? " " + rendered : rendered)
            }
            lastAutocorrection = nil
        }
        layoutEngine.didTypeCharacter()
        refreshAfterEdit(deferSpelling: character.first?.isLetter == true)
    }

    private func handleSpace() {
        dismissTransientChips()
        let returnToLetters: Bool = switch textDocumentProxy.keyboardType {
        case .numbersAndPunctuation?, .numberPad?, .phonePad?, .decimalPad?, .asciiCapableNumberPad?: false
        default: true
        }
        let context = hostText.read()
        let hadHeldSpace = pendingHeldSpaceTarget == context.target
        suggestionSpaceTarget = nil
        pendingHeldSpaceTarget = nil
        if !context.isConfirmed || context.target != expectedAfterSpace { layoutEngine.resetTapSequence() }
        expectedAfterSpace = nil
        let allowPeriod: Bool
        switch textDocumentProxy.keyboardType {
        case .URL?, .emailAddress?: allowPeriod = false
        default: allowPeriod = true
        }
        if layoutEngine.handleSpaceTap(contextBefore: context.before, returnToLetters: returnToLetters, allowPeriod: allowPeriod) {
            standingWord = nil
            hostText.deleteBackward()
            hostText.insertText(". ")
            lastAutocorrection = nil
            suppressedAutocorrectWord = nil
            clearTapTrace()
        } else if !hadHeldSpace, context.isConfirmed,
                  let last = context.before?.last, !last.isWhitespace,
                  KeyboardSmartPunctuation.textAfterSeparates(context.target.afterInputHead) {
            // Avoid inserting a second space mid-sentence before an existing space or closing mark.
            commitWordBoundary("", context: context)
            pendingHeldSpaceTarget = hostText.read().target
        } else {
            commitWordBoundary(" ", context: context)
            expectedAfterSpace = hostText.written?.target
        }
        refreshAfterEdit()
    }

    private func handleReturn() {
        clearTapTrace()
        dismissTransientChips()
        KeyboardDiagnostics.event("mark.return")
        if (textDocumentProxy.returnKeyType ?? .default) == .default {
            commitWordBoundary("\n")
        } else {
            // An app takes only a lone Return for Search or Send. iOS would join it with a correction, and on a later turn it can
            // overtake the corrected word in a web page.
            hostText.insertText("\n")
            lastAutocorrection = nil
            suppressedAutocorrectWord = nil
        }
        refreshAfterEdit()
    }

    private func handleBackspace(isRepeat: Bool) {
        dismissTransientChips()
        suggestionSpaceTarget = nil
        pendingHeldSpaceTarget = nil
        if !isRepeat, canUndoGlide, let glide = lastGlide {
            KeyboardDiagnostics.event("glide.undo")
            for _ in glide.inserted { hostText.deleteBackward() }
            refreshAfterEdit()
            return
        }
        let context = hostText.read()
        if !isRepeat, context.isConfirmed, let correction = lastAutocorrection,
           correction.revert(at: context.target, before: context.before, keepBoundary: false, input: hostText) {
            lastAutocorrection = nil
            suppressedAutocorrectWord = correction.edit.originalWord
            if passiveLearningEnabled, context.target.documentID != nil, let correctionGeneration {
                learnedWordsStore.recordCorrectionRejection(typed: correction.edit.originalWord,
                                                            correction: correction.edit.correctedWord, generation: correctionGeneration)
            }
            KeyboardDiagnostics.event("ac.revert", KeyboardDiagnostics.practiceActive ? "to=\(correction.edit.originalWord)" : "")
            refreshAfterEdit()
            stripView.flashConfirmation(KeyboardCopy.reverted(correction.edit.originalWord, uiLanguage))
            return
        }
        hostText.deleteBackward()
        lastAutocorrection = nil
        refreshAfterEdit(deferSpelling: true)
    }

    private func deleteWordBackward() {
        suggestionSpaceTarget = nil
        pendingHeldSpaceTarget = nil
        let context = hostText.read()
        // The app may have refused the last word, so only one letter is sure to be there.
        if !context.isConfirmed || !context.target.selectedText.isEmpty {
            hostText.deleteBackward()
            lastAutocorrection = nil
            suppressedAutocorrectWord = nil
            refreshAfterEdit()
            return
        }
        let chars = Array(context.before ?? "")
        var index = chars.count - 1
        var count = 0
        while index >= 0, chars[index].isWhitespace {
            count += 1
            index -= 1
        }
        while index >= 0, chars[index].isLetter || chars[index].isNumber || chars[index] == "'" || chars[index] == "’" || chars[index] == "-" {
            count += 1
            index -= 1
        }
        if count == 0, !chars.isEmpty { count = 1 }
        for _ in 0..<count { hostText.deleteBackward() }
        lastAutocorrection = nil
        suppressedAutocorrectWord = nil
        refreshAfterEdit()
    }

    private func applySuggestion(_ suggestion: KeyboardSuggestion) {
        standingWord = nil
        let context = hostText.read()
        if let pendingSuggestionTarget {
            refreshSuggestions(context: context)
            guard pendingSuggestionTarget == context.target else { return }
        }
        guard currentSuggestions.contains(suggestion), context.isConfirmed, stripTarget == context.target,
              suggestionTarget == nil || canPredictNextWord else {
            refreshSuggestions()
            return
        }
        cancelPrediction()
        clearTapTrace()
        layoutEngine.resetTapSequence()
        dismissTransientChips()
        let hadHeldSpace = pendingHeldSpaceTarget == context.target
        suggestionSpaceTarget = nil
        pendingHeldSpaceTarget = nil
        let separatesAfter = KeyboardSmartPunctuation.textAfterSeparates(context.target.afterInputHead)
        switch suggestion.kind {
        case .revert:
            guard let correction = lastAutocorrection,
                  correction.revert(at: context.target, before: context.before, keepBoundary: true, input: hostText) else {
                lastAutocorrection = nil
                refreshAfterEdit()
                return
            }
            if passiveLearningEnabled, context.target.documentID != nil, let correctionGeneration {
                learnedWordsStore.recordCorrectionRejection(typed: correction.edit.originalWord,
                                                            correction: correction.edit.correctedWord, generation: correctionGeneration)
            }
            lastAutocorrection = nil
        case .keepLiteral:
            if prefs.typing.learnsTyping, canLearnTypedWords, context.target.documentID != nil, let suggestionGeneration {
                if let primary = currentSuggestions.first(where: \.willAutoReplace) {
                    learnedWordsStore.recordCorrectionRejection(typed: suggestion.replacement,
                                                                correction: primary.replacement, generation: suggestionGeneration)
                }
                learnedWordsStore.learnExplicitly(suggestion.replacement, generation: suggestionGeneration)
            }
            if separatesAfter {
                pendingHeldSpaceTarget = hostText.read().target
            } else {
                hostText.insertText(" ")
                suggestionSpaceTarget = hostText.read().target
            }
            lastAutocorrection = nil
        case .primary, .secondary:
            if separatesAfter {
                hostText.replace(autocorrectEngine.currentWordPrefix(in: context.before), with: suggestion.replacement)
                pendingHeldSpaceTarget = hostText.read().target
            } else {
                hostText.replace(autocorrectEngine.currentWordPrefix(in: context.before), with: suggestion.replacement + " ")
                suggestionSpaceTarget = hostText.read().target
            }
            lastAutocorrection = nil
        case .nextWord:
            let needsLeadingSpace = hadHeldSpace || (context.before?.last.map { ".,;:!?…".contains($0) } ?? false)
            let prefix = needsLeadingSpace ? " " : ""
            if separatesAfter {
                hostText.insertText(prefix + suggestion.replacement)
                pendingHeldSpaceTarget = hostText.read().target
            } else {
                hostText.insertText(prefix + suggestion.replacement + " ")
                suggestionSpaceTarget = hostText.read().target
            }
            lastAutocorrection = nil
        }
        suppressedAutocorrectWord = nil
        refreshAfterEdit()
    }

    private func configureHistoryMenu() {
        let title = uiLanguage.resolvedIsPortuguese ? "Ditados recentes" : "Recent dictations"
        guard hasFullAccess else {
            stripView.setHistoryMenu(nil, title: title)
            return
        }
        // Fetch only on an explicit tap. Never sample the system clipboard for history.
        let recent = UIDeferredMenuElement.uncached { [weak self] completion in
            Task { @MainActor in
                guard let self, self.isShown, self.hasFullAccess, !self.isAIPromptMode,
                      self.textDocumentProxy.isSecureTextEntry != true else { completion([]); return }
                let target = self.currentDocumentSnapshot()
                let entries = await self.historyStore.loadEntries()
                guard self.isShown, target.matchesForInsertion(self.currentDocumentSnapshot()) else {
                    completion([])
                    return
                }
                let texts = entries.lazy.map(\.finalText).filter { !$0.isEmpty }.prefix(5)
                let actions = Array(texts).map { self.historyAction(text: $0, target: target) }
                let empty = self.uiLanguage.resolvedIsPortuguese ? "Nenhum ditado salvo" : "No saved dictations"
                completion(actions.isEmpty ? [UIAction(title: empty, attributes: .disabled) { _ in }] : actions)
            }
        }
        stripView.setHistoryMenu(UIMenu(title: title, children: [recent]), title: title)
    }

    private func historyAction(text: String, target: KeyboardDocumentSnapshot) -> UIAction {
        let label = String(text.prefix(64)).replacingOccurrences(of: "\n", with: " ")
        return UIAction(title: label + (text.count > 64 ? "…" : "")) { [weak self] _ in
            guard let self, let current = self.insertionContext(),
                  target.matchesForInsertion(current.target) else { return }
            self.dismissTransientChips()
            self.undoInsertion = (target, text)
            self.hostText.insertText(text)
            self.lastAutocorrection = nil
            self.refreshAfterEdit()
            self.showUndoChip()
        }
    }

    private func handlePasteTap() {
        stripView.hideChip(.paste)
        let context = hostText.read()
        let hadHeldSpace = pendingHeldSpaceTarget == context.target
        suggestionSpaceTarget = nil
        pendingHeldSpaceTarget = nil
        guard canOfferPaste(at: context.target),
              let text = UIPasteboard.general.string, !text.isEmpty else { return }
        hostText.insertText((hadHeldSpace ? " " : "") + text)
        refreshAfterEdit()
    }

    private func dismissTransientChips() {
        invalidateOffer()
        if stripView.activeChip == .undoDictation {
            stripView.hideChip(.undoDictation)
            interactionMachine.apply(.clearUndoOrDismissHint)
        }
        undoInsertion = nil
        if styleMenuVisible { closeStyleMenu() }
    }

    private func showUndoChip() {
        stripView.showChip(.undoDictation, message: nil, actionTitle: L10n.kbdUndoDictation(uiLanguage), dismissible: true)
    }

    private func handleUndoDictation() {
        stripView.hideChip(.undoDictation)
        interactionMachine.apply(.clearUndoOrDismissHint)
        pendingReceipt = nil
        guard hasFullAccess, isShown, let undo = undoInsertion else { return }
        undoInsertion = nil
        let context = hostText.read()
        guard context.isConfirmed, undo.target.canUndo(undo.text, current: context.target, beforeInput: context.before) else { return }
        for _ in undo.text { hostText.deleteBackward() }
        refreshAfterEdit()
    }

    private func showStatusMessage(_ text: String) {
        if isAIPromptMode {
            aiPromptStatus = text
            refreshAIPromptBar()
            return
        }
        stripView.showChip(.message, message: text, actionTitle: nil, dismissible: true, autoHideAfter: .seconds(3))
    }

    // MARK: - Apple Intelligence Prompt Mode

    private func toggleAIPromptBar() {
        if isAIPromptMode {
            closeAIPromptBar()
            return
        }
        guard let documentID = insertionContext(allowCopy: true)?.target.documentID else {
            showStatusMessage(KeyboardCopy.aiUnavailable(uiLanguage))
            return
        }
        cancelPrediction()
        aiPromptDocumentID = documentID
        aiPromptStatus = nil
        showEmojiPanel = false
        if layoutEngine.plane == .lettersUpper {
            layoutEngine.plane = .lettersLower
        }
        applyModeVisibility()
        refreshAIPromptBar()
    }

    private func resetAIPrompt() {
        aiPromptTask?.cancel()
        aiPromptTask = nil
        aiPromptDocumentID = nil
        aiPromptBuffer = ""
        aiPromptStatus = nil
        stripView.hideChip(.aiPrompt)
    }

    private func closeAIPromptBar() {
        resetAIPrompt()
        rebuildKeys()
        refreshSuggestions()
    }

    private func refreshAIPromptBar() {
        guard isAIPromptMode else {
            stripView.hideChip(.aiPrompt)
            return
        }
        let trimmed = aiPromptBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        let message: String
        if aiPromptTask != nil {
            message = KeyboardCopy.aiWorking(uiLanguage)
        } else if let aiPromptStatus {
            message = aiPromptStatus
        } else if aiPromptBuffer.isEmpty {
            message = KeyboardCopy.aiPromptPlaceholder(uiLanguage)
        } else {
            message = aiPromptBuffer
        }
        let canSend = !trimmed.isEmpty && aiPromptTask == nil
        stripView.showChip(
            .aiPrompt,
            message: message,
            actionTitle: canSend ? KeyboardCopy.aiSend(uiLanguage) : nil,
            dismissible: true
        )
    }

    /// Routes key-plane actions into the prompt buffer while AI prompt mode is active.
    private func handleAIPromptAction(_ action: SussurroKeyPlaneView.Action) -> Bool {
        guard allowsTextDelivery, aiPromptDocumentID == KeyboardDocumentProxySafety.documentIdentifier(of: textDocumentProxy) else {
            closeAIPromptBar()
            return true
        }
        switch action {
        case let .character(value):
            aiPromptBuffer.append(value)
            layoutEngine.didTypeCharacter()
            rebuildKeys()
        case .space:
            aiPromptBuffer.append(" ")
            if layoutEngine.plane == .numbers || layoutEngine.plane == .symbols {
                layoutEngine.plane = .lettersLower
                rebuildKeys()
            }
        case .backspace:
            if !aiPromptBuffer.isEmpty { aiPromptBuffer.removeLast() }
        case .deleteWord:
            while let last = aiPromptBuffer.last, last.isWhitespace {
                aiPromptBuffer.removeLast()
            }
            while let last = aiPromptBuffer.last, !last.isWhitespace {
                aiPromptBuffer.removeLast()
            }
        case .returnKey:
            submitAIPrompt()
            return true
        case .moveCursor, .trackpadBegan, .trackpadEnded:
            return true
        case .shift, .shiftDown, .shiftUp, .layerSwitch, .globe, .emoji:
            return false
        }
        // Editing replaces the submitted draft. A late reply must not erase the new text.
        aiPromptTask?.cancel()
        aiPromptTask = nil
        aiPromptStatus = nil
        refreshAIPromptBar()
        return true
    }

    private func submitAIPrompt() {
        let prompt = aiPromptBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, aiPromptTask == nil else { return }
        guard allowsTextDelivery, let aiPromptDocumentID else {
            closeAIPromptBar()
            return
        }
        let context = hostText.read()
        guard context.isConfirmed, context.target.documentID == aiPromptDocumentID else {
            closeAIPromptBar()
            return
        }
        let availability = FoundationModelsPolisher.availability()
        guard availability.isAvailable else {
            aiPromptStatus = L10n.intelligenceStatus(availability, uiLanguage)
            refreshAIPromptBar()
            return
        }

        aiPromptStatus = nil
        let surrounding = context.before
        let targetSnapshot = context.target
        let lang = appSettings.language

        aiPromptTask = Task { @MainActor [weak self] in
            let generated = await FoundationModelsPolisher.generatePromptResponse(
                prompt,
                surroundingContext: surrounding,
                language: lang
            )
            guard !Task.isCancelled, let self else { return }
            self.aiPromptTask = nil
            guard KeyboardDocumentProxySafety.documentIdentifier(of: self.textDocumentProxy) == aiPromptDocumentID else {
                self.closeAIPromptBar()
                return
            }
            if let generated, !generated.isEmpty {
                self.closeAIPromptBar()
                self.deliverGeneratedReply(generated, startedAt: context.isConfirmed ? targetSnapshot : nil)
            } else {
                self.aiPromptStatus = KeyboardCopy.aiUnavailable(self.uiLanguage)
                self.refreshAIPromptBar()
            }
        }
        refreshAIPromptBar()
    }

    // MARK: - Voice Key, Status & Style Menu

    private var hapticIntensity: CGFloat? {
        hasFullAccess ? prefs.hapticStrength.intensity : nil
    }

    private func triggerHaptic() {
        guard let intensity = hapticIntensity else { return }
        voiceHaptic.impactOccurred(intensity: intensity)
    }

    private func updateVoiceKey() {
        let status: KeyboardVoiceStatus
        if isTranscribing {
            status = .transcribing
        } else if isDictating {
            status = isStartingDictation ? .starting : .recording
        } else if !hasFullAccess {
            status = .needsAccess
        } else if let warmUntil = bridge.readSnapshot()?.warmUntil, warmUntil > Date().timeIntervalSince1970 {
            status = .warm
        } else {
            status = dictationEngine.isCircuitOpen ? .degraded : .ready
        }
        stripView.setVoiceKey(
            status: status,
            language: appSettings.language,
            uiLanguage: uiLanguage
        )
    }

    private func refreshVoiceStatus() {
        updateVoiceKey()
        applyModeVisibility()
    }

    private var styleMenuVisible: Bool {
        styleMenu?.isHidden == false
    }

    private func openStyleMenu() {
        let menu = ensureStyleMenu()
        menu.configure(selected: prefs.formatting.style, language: uiLanguage, palette: palette)
        menu.isHidden = false
        stripView.accessibilityElementsHidden = true
        overlayHost.bringSubviewToFront(menu)
    }

    private func closeStyleMenu() {
        guard styleMenuVisible else { return }
        styleMenu?.isHidden = true
        stripView.accessibilityElementsHidden = false
        interactionMachine.apply(.closeStyleMenu)
    }

    private func selectStyle(_ style: DictationStyle) {
        prefs.formatting.style = style
        persistStyle()
        triggerHaptic()
        closeStyleMenu()
    }

    private func showTemporaryFullAccessBanner() {
        stripView.showFullAccessHint(in: uiLanguage)
    }

    private func handleDictateTap() {
        guard hasFullAccess else {
            showTemporaryFullAccessBanner()
            return
        }
        guard !isStoppingLocalCapture, !isTranscribing else { return }
        if isDictating {
            stopInKeyboardDictation()
        } else {
            startInKeyboardDictation()
        }
    }

    private func autoStartDictationBarIfEligible() {
        guard isShown,
              !memoryWarned,
              hasFullAccess,
              prefs.presentationMode == .dictationBar,
              !isDictating,
              !isStartingDictation,
              !isStoppingLocalCapture,
              !isTranscribing,
              prefs.autoStart == .always else {
            return
        }
        startInKeyboardDictation()
    }

    // MARK: - Recording & Transcription Routing

    private func currentDocumentSnapshot() -> KeyboardDocumentSnapshot {
        hostText.read().target
    }

    private var allowsTextDelivery: Bool {
        guard isShown, hasFullAccess, !isDictating, !isTranscribing,
              textDocumentProxy.isSecureTextEntry != true else { return false }
        guard let type = textDocumentProxy.textContentType ?? nil else { return true }
        return ![UITextContentType.password, .newPassword, .oneTimeCode, .creditCardNumber, .creditCardSecurityCode].contains(type)
    }

    private func insertionContext(allowCopy: Bool = false) -> TypingContext? {
        guard !isAIPromptMode, allowsTextDelivery else { return nil }
        let context = hostText.read()
        guard context.isConfirmed, context.target.documentID != nil,
              allowCopy || (context.target.selectedText.isEmpty && !context.target.cursorInsideWord) else { return nil }
        return context
    }

    private func invalidateOffer() {
        offerExpiry?.cancel()
        offerExpiry = nil
        offer = nil
        stripView.hideChip(.fieldChanged)
        stripView.hideChip(.copyReply)
    }

    /// Only the final from an already committed history entry reaches this method.
    func deliverPersistedTranscript(_ text: String, startedAt: KeyboardDocumentSnapshot?) {
        dictationDocumentSnapshot = nil
        timings.mark(.persisted, since: .stop)
        endPreview()
        deliverOrOffer(text, startedAt: startedAt, isDictation: true)
        if isShown && UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement,
                                 argument: uiLanguage.resolvedIsPortuguese ? "Ditado salvo" : "Dictation saved")
        }
    }

    func deliverGeneratedReply(_ text: String, startedAt: KeyboardDocumentSnapshot?) {
        deliverOrOffer(text, startedAt: startedAt, isDictation: false)
    }

    private func deliveryRefused(isDictation: Bool) {
        if isDictation { timings.mark(.refused, since: .stop) }
        guard isShown, !isDictating, !isTranscribing, !isAIPromptMode else { return }
        let pt = uiLanguage.resolvedIsPortuguese
        showStatusMessage(isDictation ? (pt ? "Ditado salvo no Histórico" : "Dictation saved in History")
                                      : (pt ? "Resposta não inserida" : "Reply not inserted"))
    }

    private func deliverOrOffer(_ text: String, startedAt: KeyboardDocumentSnapshot?, isDictation: Bool) {
        invalidateOffer()
        pendingReceipt = nil
        guard let destination = insertionContext(allowCopy: !isDictation) else {
            deliveryRefused(isDictation: isDictation)
            return
        }
        let copyReply = !isDictation && (!destination.target.selectedText.isEmpty || destination.target.cursorInsideWord)
        if !copyReply, startedAt?.matchesForInsertion(destination.target) == true {
            insertResult(text, at: destination, isDictation: isDictation)
            return
        }
        if isDictation { timings.mark(.offered, since: .stop) }
        offer = InsertionOffer(target: destination.target, text: text, isDictation: isDictation,
                               expires: .now + .seconds(12))
        let pt = uiLanguage.resolvedIsPortuguese
        let message = isDictation ? (pt ? "Ditado salvo" : "Dictation saved") : (pt ? "Resposta pronta" : "Reply ready")
        let action = copyReply ? (pt ? "Copiar" : "Copy") : (pt ? "Inserir aqui" : "Insert here")
        stripView.showChip(copyReply ? .copyReply : .fieldChanged, message: message, actionTitle: action, dismissible: true)
        offerExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled else { return }
            guard let self else { return }
            let expiredReply = offer?.isDictation == false && (stripView.activeChip == .copyReply || stripView.activeChip == .fieldChanged)
            invalidateOffer()
            if expiredReply { deliveryRefused(isDictation: false) }
        }
    }

    private func insertResult(_ text: String, at context: TypingContext, isDictation: Bool) {
        standingWord = nil
        suggestionSpaceTarget = nil
        pendingHeldSpaceTarget = nil
        let payload = isDictation
            ? KeyboardSmartPunctuation.dictationInsertionText(text, before: context.before, after: context.target.afterInputHead)
            : text
        guard !payload.isEmpty else { return }
        undoInsertion = (context.target, payload)
        if isDictation {
            let expected = TypingContext(context, replacing: 0, with: payload)
            pendingReceipt = (expected.target, PracticeDictationReceipt.activeID)
            timings.mark(.requested, since: .stop)
        }
        hostText.insertText(payload)
        lastAutocorrection = nil
        refreshAfterEdit()
        showUndoChip()
    }

    private func observeDelivery(_ context: TypingContext) {
        guard let pendingReceipt, context.isConfirmed else { return }
        self.pendingReceipt = nil
        guard pendingReceipt.target == context.target else {
            timings.mark(.unknown, since: .stop)
            return
        }
        timings.mark(.observed, since: .stop)
        successfulDictations += 1
        if let practice = pendingReceipt.practiceID, practice == PracticeDictationReceipt.activeID {
            PracticeDictationReceipt.markDelivered()
        }
    }

    private func endPreview() {
        speechPreview.stop()
        previewView.display(nil)
    }

    private func beginPreview(jobID: String) {
        #if DEBUG || SUSSURRO_DIAGNOSTICS
        guard prefs.typing.previewLocalDictation, !isDictationBarMode, let start = dictationDocumentSnapshot,
              let settings = recordingSettings else { return }
        speechPreview.start(jobID: jobID, language: settings.language, isEligible: { [weak self] in
            guard let self, self.isShown, self.hasFullAccess, self.activeJobID == jobID,
                  self.interactionMachine.state == .recordingInKeyboard, !self.isDictationBarMode,
                  self.prefs.typing.previewLocalDictation, self.canLearnTypedWords,
                  self.dictationDocumentSnapshot == start,
                  KeyboardLaunchWork.allowsOptionalWork(headroomBytes: self.availableMemoryBytes(),
                                                       memoryWarned: self.memoryWarned) else { return false }
            let current = self.hostText.read()
            return current.isConfirmed && start.matchesForInsertion(current.target)
        }, onUpdate: { [weak self] transcript in
            guard let self else { return }
            if transcript != nil, self.previewView.isHidden {
                self.timings.mark(.firstWord, since: .speech)
                self.timings.sample(.preview)
            }
            self.previewView.display(transcript)
        })
        #endif
    }

    private func startInKeyboardDictation() {
        guard isShown, hasFullAccess, !isDictating, !isTranscribing else { return }
        cancelPrediction()
        triggerHaptic()
        stripView.hideChip(.undoDictation)
        closeStyleMenu()
        if isAIPromptMode { closeAIPromptBar() }
        keyPlane.resetTouches(reason: "dictationStart")
        invalidateOffer()
        standingWord = nil
        pendingReceipt = nil
        endPreview()
        timings.begin(.speech)
        // No automatic insertion or live words without a confirmed initial destination.
        dictationDocumentSnapshot = insertionContext()?.target
        recordingSettings = appSettings
        recordingPreferences = prefs

        let warm = (bridge.readSnapshot()?.warmUntil ?? 0) > Date().timeIntervalSince1970
        let headroom = KeyboardMemoryBudget.allowsCaptureStart(
            headroomBytes: availableMemoryBytes(),
            isWarmCapture: KeyboardWebCapturePool.shared.hasWarmCapture,
            memoryWarned: memoryWarned
        )
        // Recheck at commit, including hands-free starts and warm expiry during a hold.
        interactionMachine.apply(.cancel)
        interactionMachine.apply(.clearUndoOrDismissHint)
        interactionMachine.apply(.updateEnv(hasFullAccess: true, availableMemOK: headroom, warmHostActive: warm))
        interactionMachine.apply(.hexTouchDown)
        interactionMachine.apply(isPushToTalkActive ? .hexHoldFired : .hexTapReleased)
        if isWarmRemoteActive {
            let jobID = UUID().uuidString
            activeJobID = jobID
            issuedJobs.record(jobID: jobID)
            bridge.writeCommand(KeyboardCommand(
                kind: .start,
                jobID: jobID,
                language: appSettings.language,
                mode: appSettings.transcriptMode
            ))
            bridge.postDarwinNotification(KeyboardBridgeStore.commandIssuedNotification)
            monitorWarmAudio(jobID: jobID)
            refreshVoiceStatus()
            return
        }

        guard isStartingDictation else {
            dictationDocumentSnapshot = nil
            interactionMachine.apply(.cancel)
            showStatusMessage(L10n.kbdLowMemory(uiLanguage))
            return
        }
        guard let transport = KeyboardWebCapturePool.shared.acquireForCapture(
            ownerID: keyboardID,
            host: view,
            memoryWarned: memoryWarned
        ), transport.isAvailable else {
            dictationDocumentSnapshot = nil
            interactionMachine.apply(.cancel)
            KeyboardWebCapturePool.shared.endCapture(ownerID: keyboardID)
            if KeyboardCaptureAvailability().isUnavailable {
                stripView.showLockdownHint(in: uiLanguage)
            } else {
                handleAppHopTap()
            }
            return
        }
        Self.allowHapticsWhileRecordingAsync()

        let jobID = UUID().uuidString
        activeCapture = transport
        activeJobID = jobID
        capturedSamples.removeAll(keepingCapacity: true)
        startWALWriter(for: jobID)
        refreshVoiceStatus()

        transport.startCapture(
            uiLanguage: uiLanguage,
            onSamples: { [weak self] chunk, level in
                guard let self, (self.isDictating || self.isStoppingLocalCapture),
                      !self.isWarmRemoteActive, self.activeJobID == jobID else { return }
                if self.isStartingDictation {
                    self.interactionMachine.apply(.firstAudioChunkArrived)
                    self.timings.mark(.firstPCM, since: .speech)
                    self.timings.sample(.capture)
                    self.beginPreview(jobID: jobID)
                    self.refreshVoiceStatus()
                }
                self.stripView.setLevel(level)
                let remaining = KeyboardMemoryBudget.maxInKeyboardSampleCount - self.capturedSamples.count
                if remaining > 0 {
                    let slice = chunk.count <= remaining ? chunk : Array(chunk.prefix(remaining))
                    self.capturedSamples.append(contentsOf: slice)
                    self.walContinuation?.yield(slice)
                    self.speechPreview.append(slice, jobID: jobID)
                }
                if self.isDictating, self.capturedSamples.count >= KeyboardMemoryBudget.maxInKeyboardSampleCount {
                    self.stopInKeyboardDictation()
                }
            },
            onFailure: { [weak self] reason in
                guard let self, self.activeJobID == jobID else { return }
                if self.capturedSamples.count >= KeyboardAudioStream.minimumSpeechSamples {
                    self.stopInKeyboardDictation()
                    return
                }
                self.dictationDocumentSnapshot = nil
                self.finishWALWriter(discardJobID: jobID)
                self.activeJobID = nil
                self.activeCapture = nil
                KeyboardWebCapturePool.shared.endCapture(ownerID: self.keyboardID)
                self.capturedSamples.removeAll(keepingCapacity: false)
                self.interactionMachine.apply(.cancel)
                self.refreshVoiceStatus()
                self.showStatusMessage(reason)
            }
        )
    }

    private func startWALWriter(for jobID: String) {
        walContinuation?.finish()
        walDrainTask?.cancel()
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        walContinuation = continuation
        let writer = walWriter
        walDrainTask = Task.detached(priority: .utility) {
            for await chunk in stream {
                try? await writer.append(samples: chunk, jobID: jobID)
            }
            if Task.isCancelled { await writer.finish(jobID: jobID) }
        }
    }

    private func finishWALWriter(discardJobID: String?) {
        walContinuation?.finish()
        walContinuation = nil
        let drain = walDrainTask
        walDrainTask = nil
        if let discardJobID {
            let writer = walWriter
            Task.detached(priority: .utility) {
                await drain?.value
                await writer.discard(jobID: discardJobID)
            }
        }
    }

    private func monitorWarmAudio(jobID: String) {
        warmMeterTask?.cancel()
        warmMeterTask = Task { [weak self] in
            var lastProgress = ContinuousClock.now
            var lastUpdate: TimeInterval = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self, self.isWarmRemoteActive, self.activeJobID == jobID else { return }
                let snapshot = self.bridge.readSnapshot()
                if let snap = snapshot, snap.jobID == jobID, snap.state == .failed {
                    self.cancelDictation()
                    self.showStatusMessage(snap.errorMessage ?? L10n.noSpeechCaptured(self.uiLanguage))
                    return
                }
                if let snap = snapshot, snap.jobID == jobID,
                   snap.state == .recording, snap.updatedAt > lastUpdate, let level = snap.level {
                    lastUpdate = snap.updatedAt
                    lastProgress = .now
                    self.stripView.setLevel(level)
                } else if lastProgress.duration(to: .now) >= .seconds(5) {
                    self.cancelDictation()
                    self.showStatusMessage(L10n.noSpeechCaptured(self.uiLanguage))
                    return
                }
            }
        }
    }

    private func handleAppHopTap() {
        let jobID = UUID().uuidString
        let req = KeyboardLaunchRequest.startRecording(
            jobID: jobID,
            requestedAt: Date().timeIntervalSince1970,
            language: appSettings.language
        )
        bridge.issueRecordingHandoff(jobID: jobID)
        issuedJobs.record(jobID: jobID)
        openContainingApp(request: req)
    }

    /// Cancel button: tells the warm host to cancel, or stops capture and discards the WAL.
    private func cancelDictation() {
        guard isDictating || isStoppingLocalCapture else { return }
        endPreview()
        warmMeterTask?.cancel()
        if isWarmRemoteActive {
            let jobID = activeJobID ?? UUID().uuidString
            bridge.writeCommand(KeyboardCommand(
                kind: .cancel,
                jobID: jobID,
                language: appSettings.language,
                mode: appSettings.transcriptMode
            ))
            bridge.postDarwinNotification(KeyboardBridgeStore.commandIssuedNotification)
        } else {
            activeCapture?.stopCapture(discardPendingBuffer: true, completion: nil)
            activeCapture = nil
            KeyboardWebCapturePool.shared.endCapture(ownerID: keyboardID)
            if !isShown {
                KeyboardWebCapturePool.shared.park(ownerID: keyboardID)
            }
            finishWALWriter(discardJobID: activeJobID)
            capturedSamples.removeAll(keepingCapacity: false)
        }
        activeJobID = nil
        isPushToTalkActive = false
        dictationDocumentSnapshot = nil
        interactionMachine.apply(isTranscribing ? .transcriptionFailed : .cancel)
        refreshVoiceStatus()
    }

    private func stopInKeyboardDictation() {
        guard isDictating else { return }
        if isStartingDictation {
            // Stopping before first audio is a quick accidental tap: end quietly without an error toast.
            cancelDictation()
            return
        }
        timings.begin(.stop)
        speechPreview.stop()
        let warm = isWarmRemoteActive
        warmMeterTask?.cancel()
        interactionMachine.apply(.stopDictation)
        if warm {
            let jobID = activeJobID ?? UUID().uuidString
            bridge.writeCommand(KeyboardCommand(
                kind: .stop,
                jobID: jobID,
                language: appSettings.language,
                mode: appSettings.transcriptMode
            ))
            bridge.postDarwinNotification(KeyboardBridgeStore.commandIssuedNotification)
            refreshVoiceStatus()
            waitForWarmTranscript(jobID: jobID)
            return
        }

        refreshVoiceStatus()

        if let transport = activeCapture {
            transport.stopCapture(discardPendingBuffer: false) { [weak self] in
                self?.finalizeLocalInKeyboardDictation()
            }
        } else {
            finalizeLocalInKeyboardDictation()
        }
    }

    private func finalizeLocalInKeyboardDictation() {
        guard isTranscribing, let jobID = activeJobID else { return }
        activeCapture = nil
        KeyboardWebCapturePool.shared.endCapture(ownerID: keyboardID)
        if !isShown {
            KeyboardWebCapturePool.shared.park(ownerID: keyboardID)
        }
        let settings = recordingSettings ?? appSettings
        let options = recordingPreferences ?? prefs
        let samples = capturedSamples
        capturedSamples.removeAll(keepingCapacity: false)
        activeJobID = nil
        guard samples.count >= KeyboardAudioStream.minimumSpeechSamples else {
            finishWALWriter(discardJobID: jobID)
            dictationDocumentSnapshot = nil
            interactionMachine.apply(.transcriptionFailed)
            refreshVoiceStatus()
            return
        }

        walContinuation?.finish()
        walContinuation = nil
        let drain = walDrainTask
        walDrainTask = nil
        refreshVoiceStatus()
        Task { [weak self] in
            guard let self else { return }
            await drain?.value
            await self.speechPreview.waitForRelease()
            self.timings.sample(.recognition)
            self.reloadPreferences()
            do {
                let result: TranscriptionResult
                if self.hasFullAccess, options.hasConfirmedCompanionConsent,
                   options.companionPreferenceRaw != CompanionEnginePreference.localOnly.rawValue,
                   let paired = CompanionKeychainStore().load(),
                   prefs.hasConfirmedCompanionConsent,
                   prefs.companionPreferenceRaw != CompanionEnginePreference.localOnly.rawValue {
                    await self.companionClient.configure(with: paired)
                    if let remoteRes = try? await self.companionClient.transcribe(
                        samples: samples,
                        language: settings.language,
                        mode: settings.transcriptMode,
                        timestamps: false,
                        quantization: .int4,
                        encoder: .gpu
                    ) {
                        result = remoteRes
                    } else {
                        result = try await self.transcribeOnDeviceInKeyboard(samples: samples, settings: settings)
                    }
                } else {
                    result = try await self.transcribeOnDeviceInKeyboard(samples: samples, settings: settings)
                }

                self.timings.mark(.finalText, since: .stop)
                let replaced = ReplacementDictionary.apply(
                    result.text,
                    rules: settings.replacementRules,
                    vocabulary: settings.personalVocabulary
                )
                let styled = DictationStyleFormatter.format(
                    replaced,
                    options: options.formatting,
                    language: settings.language
                )
                let text = styled.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    let entry = HistoryEntry(
                        id: UUID(uuidString: jobID) ?? UUID(),
                        rawText: result.text,
                        finalText: text,
                        language: settings.language,
                        mode: settings.transcriptMode,
                        polishMode: .off,
                        quantization: .int8,
                        sourceName: L10n.keyboardTitle(self.uiLanguage),
                        words: result.words,
                        timing: result.timing
                    )
                    // Zero-Vanishing-Text: persist BEFORE any insertion attempt.
                    try await self.historyStore.prepend(entry, maxEntries: 200)
                    await self.walWriter.discard(jobID: jobID)
                    self.interactionMachine.apply(.transcriptionSucceeded(persistedBeforeInsert: true))
                    self.deliverPersistedTranscript(text, startedAt: self.dictationDocumentSnapshot)
                    self.reportPresence(isVisible: true, force: true)
                } else {
                    await self.walWriter.discard(jobID: jobID)
                    self.dictationDocumentSnapshot = nil
                    self.interactionMachine.apply(.transcriptionFailed)
                    self.showStatusMessage(L10n.noSpeechCaptured(self.uiLanguage))
                }
                self.refreshVoiceStatus()
            } catch {
                await self.walWriter.finish(jobID: jobID)
                self.dictationDocumentSnapshot = nil
                self.interactionMachine.apply(.transcriptionFailed)
                self.refreshVoiceStatus()
                self.showStatusMessage(L10n.message(for: error, self.uiLanguage))
            }
        }
    }

    private func abandonWarmWait() {
        guard let task = warmWaitTask else { return }
        task.cancel()
        warmWaitTask = nil
        dictationDocumentSnapshot = nil
        interactionMachine.apply(.transcriptionFailed)
    }

    private func waitForWarmTranscript(jobID: String) {
        warmWaitTask?.cancel()
        warmWaitTask = Task { @MainActor [weak self] in
            for _ in 0..<80 {
                guard let self, !Task.isCancelled else { return }
                let snapshot = self.bridge.readSnapshot()
                if snapshot?.jobID == jobID, snapshot?.state == .failed {
                    self.abandonWarmWait()
                    self.refreshVoiceStatus()
                    self.showStatusMessage(snapshot?.errorMessage ?? L10n.noSpeechCaptured(self.uiLanguage))
                    return
                }
                if let snap = snapshot, snap.jobID == jobID,
                   snap.state == .ready,
                   let text = snap.transcript,
                   !text.isEmpty,
                   snap.jobID != self.lastInsertedSnapshotID {
                    self.warmWaitTask = nil
                    self.lastInsertedSnapshotID = jobID
                    // Consumed here, so a recreated keyboard does not insert the same transcript again.
                    guard self.issuedJobs.claim(jobID: jobID) else {
                        self.interactionMachine.apply(.transcriptionFailed)
                        self.dictationDocumentSnapshot = nil
                        self.refreshVoiceStatus()
                        return
                    }
                    // The host persists to HistoryStore before publishing `.ready` (Zero-Vanishing-Text).
                    self.interactionMachine.apply(.transcriptionSucceeded(persistedBeforeInsert: true))
                    self.deliverPersistedTranscript(text, startedAt: self.dictationDocumentSnapshot)
                    self.refreshVoiceStatus()
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let self, !Task.isCancelled else { return }
            self.warmWaitTask = nil
            self.dictationDocumentSnapshot = nil
            self.interactionMachine.apply(.transcriptionFailed)
            self.refreshVoiceStatus()
        }
    }

    private func transcribeOnDeviceInKeyboard(samples: [Float], settings: AppSettings) async throws -> TranscriptionResult {
        let warnedAgo = memoryWarnedAt.map { Date().timeIntervalSince($0) }
        return try await dictationEngine.transcribeOnDevice(
            samples: samples,
            settings: settings,
            headroomBytes: availableMemoryBytes(),
            memoryWarned: memoryWarned,
            memoryWarnedAgo: warnedAgo,
            allowModelLoad: !speechPreview.isReleasing
        )
    }

    private func deliverPendingHostTranscriptIfFresh() {
        guard hasFullAccess,
              let snapshot = bridge.readSnapshot(),
              KeyboardBridgeStore.isDeliverable(snapshot),
              let text = snapshot.transcript,
              let jobID = snapshot.jobID,
              jobID != lastInsertedSnapshotID,
              issuedJobs.claim(jobID: jobID) else {
            return
        }
        lastInsertedSnapshotID = jobID
        deliverPersistedTranscript(text, startedAt: nil)
    }

    private func openContainingApp(request: KeyboardLaunchRequest) {
        let url = request.url()
        if ContainingAppOpener.open(url, from: self) { return }
        extensionContext?.open(url, completionHandler: nil)
    }
}

// MARK: - Key Plane Delegate

extension KeyboardViewController: SussurroKeyPlaneDelegate {
    var canUndoGlide: Bool {
        guard let lastGlide else { return false }
        let context = hostText.read()
        return context.isConfirmed && context.target == lastGlide.expected
    }

    var glideTarget: KeyboardDocumentSnapshot? {
        (hostText.written?.target).flatMap { acceptsGlide(at: $0) ? $0 : nil }
    }

    var startsWord: Bool {
        guard let target = hostText.written?.target else { return false }
        return target == lastGlide?.expected || target.beforeInputTail.last.map { !$0.isLetter && !$0.isNumber } ?? true
    }

    private func acceptsGlide(at target: KeyboardDocumentSnapshot) -> Bool {
        // A deliberate gesture is text entry. It does not require passive learning or spell checking.
        prefs.typing.swipeTyping && isShown && !isDictationBarMode && !isAIPromptMode && !showEmojiPanel
            && !isDictating && !isStoppingLocalCapture && !isTranscribing && !UIAccessibility.isVoiceOverRunning
            && wordLists != nil && target.selectedText.isEmpty && target.documentID != nil && !target.cursorInsideWord
            && isProseKeyboard && (textDocumentProxy.textContentType ?? nil) == nil
    }

    var glideDiagnosticReason: String {
        var reasons: [String] = []
        if !prefs.typing.swipeTyping { reasons.append("swipeOff") }
        if !isShown { reasons.append("hidden") }
        if isDictationBarMode || isAIPromptMode || showEmojiPanel { reasons.append("panelMode") }
        if isDictating || isStoppingLocalCapture || isTranscribing { reasons.append("dictation") }
        if UIAccessibility.isVoiceOverRunning { reasons.append("voiceOver") }
        if wordLists == nil { reasons.append("noVocabulary") }
        if let target = hostText.written?.target {
            if !target.selectedText.isEmpty { reasons.append("selection") }
            if target.documentID == nil { reasons.append("noDocumentID") }
            if target.cursorInsideWord { reasons.append("insideWord") }
        } else {
            reasons.append("unread")
        }
        if !isProseKeyboard { reasons.append("notProse") }
        if (textDocumentProxy.textContentType ?? nil) != nil { reasons.append("contentType") }
        return reasons.isEmpty ? "none" : reasons.joined(separator: ",")
    }

    /// Writes the word of a finished swipe. The app may have changed the text since `target`, but the field must be the same.
    func finishGlide(_ path: [CGPoint], centers: [Character: CGPoint], target: KeyboardDocumentSnapshot) {
        standingWord = nil
        let stroke = KeyboardDiagnostics.stroke
        let context = hostText.read()
        guard let wordLists, acceptsGlide(at: context.target), context.target.documentID == target.documentID else {
            KeyboardDiagnostics.event("glide.drop", "reason=target id=\(stroke) why=\(glideDiagnosticReason)"
                + " \(KeyboardDiagnostics.difference(target, context.target))")
            return
        }
        let before = context.before ?? ""
        #if DEBUG || SUSSURRO_DIAGNOSTICS
        let decoder = KeyboardGlideDecoder(languagePolicy: prefs.typing.testSwipeGeometry ? .geometry : .fixed)
        #else
        let decoder = KeyboardGlideDecoder()
        #endif
        let words = decoder.words(
            along: path, centers: centers, lexicon: wordLists, after: before,
            primary: prefs.typing.language.resolve(dictation: appSettings.language),
            personal: (prefs.typing.learnsTyping && canLearnTypedWords ? learnedWordsStore.suggestionSnapshot().words : []) + appSettings.personalVocabulary + lexiconWords
        )
        timings.mark(.swipeRanked, since: .lift)
        let choices = words.enumerated().map { index, word in
            let text = switch shiftState {
            // “iPhone” keeps its spelling at the start of a sentence.
            case .upper where word == word.lowercased(): word.prefix(1).uppercased() + word.dropFirst()
            case .lower, .upper: word
            case .capsLock: word.uppercased()
            }
            return KeyboardSuggestion(displayText: text, replacement: text,
                                      kind: index == 0 ? .primary(autoReplace: false) : .secondary)
        }
        guard let word = choices.first?.replacement else {
            KeyboardDiagnostics.event("glide.drop", "reason=decoderEmpty id=\(stroke)")
            return
        }
        KeyboardDiagnostics.event("glide.ok", "id=\(stroke) n=\(choices.count)"
            + (KeyboardDiagnostics.practiceActive ? " top=" + choices.map(\.replacement).joined(separator: "|") : ""))
        dismissTransientChips()
        let needsSpace = before.last.map { !$0.isWhitespace && !"([{“‘".contains($0) } ?? false
        let insertion = needsSpace ? " " + word : word
        lastAutocorrection = nil
        suppressedAutocorrectWord = nil
        hostText.insertText(insertion)
        layoutEngine.didTypeCharacter()
        refreshAfterEdit(swiped: SwipedWord(expected: TypingContext(context, replacing: 0, with: insertion).target,
                                            inserted: insertion, choices: choices))
    }

    func keyPlane(_ plane: SussurroKeyPlaneView, didPerform action: SussurroKeyPlaneView.Action) {
        if action != .space { expectedAfterSpace = nil }
        if action != .shift && action != .shiftDown && action != .shiftUp && action != .space {
            layoutEngine.resetTapSequence()
        }
        if isAIPromptMode, handleAIPromptAction(action) {
            return
        }
        switch action {
        case .character, .space, .shift, .shiftDown, .shiftUp: break
        default: standingWord = nil
        }
        timings.sample(.typing)
        timings.begin(.edit)
        defer { timings.mark(.keyWork, since: .edit) }
        noteTapTrace(for: action, plane: plane)
        switch action {
        case let .character(value):
            insertCharacter(value)
        case .shift:
            layoutEngine.toggleShift()
            rebuildKeys()
        case .shiftDown:
            layoutEngine.toggleShift(held: true)
            rebuildKeys()
        case .shiftUp:
            layoutEngine.releaseShift()
            rebuildKeys()
        case let .layerSwitch(layer):
            switch layer {
            case .letters:
                layoutEngine.plane = .lettersLower
                syncCapitalization(before: hostText.read().before)
            case .numbers:
                layoutEngine.plane = .numbers
            case .symbols:
                layoutEngine.plane = .symbols
            }
            rebuildKeys()
        case .globe:
            advanceToNextInputMode()
        case .emoji:
            cancelPrediction()
            dismissTransientChips()
            showEmojiPanel = true
            timings.sample(.emoji)
            refreshSuggestions()
            applyModeVisibility()
        case .space:
            handleSpace()
        case .returnKey:
            handleReturn()
        case let .backspace(isRepeat):
            handleBackspace(isRepeat: isRepeat)
        case .deleteWord:
            deleteWordBackward()
        case let .moveCursor(offset):
            textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
            hostText.forget()
            lastAutocorrection = nil
        case .trackpadBegan:
            cancelPrediction()
            dismissTransientChips()
        case .trackpadEnded:
            refreshAfterEdit()
        }
    }
}

// MARK: - Strip Delegate (suggestions, chips, Voice Key)

extension KeyboardViewController: SussurroStripViewDelegate {
    func strip(_ strip: SussurroStripView, didSelect suggestion: KeyboardSuggestion) {
        applySuggestion(suggestion)
    }

    func strip(_ strip: SussurroStripView, didRequestLearn word: String) {
        // Same field policy as passive learning: a long-press in a password/OTP/email field never persists the token.
        let context = hostText.read()
        guard prefs.typing.learnsTyping, canLearnTypedWords, context.isConfirmed, context.target.documentID != nil,
              let suggestionGeneration, context.target == stripTarget,
              currentSuggestions.contains(where: { $0.replacement == word }) else { return }
        learnedWordsStore.learnExplicitly(word, generation: suggestionGeneration)
        triggerHaptic()
        if learnedWordsStore.contains(word) {
            strip.flashConfirmation(KeyboardCopy.learned(word, uiLanguage))
        }
    }

    func strip(_ strip: SussurroStripView, didTapChipAction chip: SussurroStripView.Chip) {
        switch chip {
        case .undoDictation:
            handleUndoDictation()
        case .paste:
            handlePasteTap()
        case .fullAccessHint:
            strip.hideChip(.fullAccessHint)
            interactionMachine.apply(.clearUndoOrDismissHint)
            openContainingApp(request: .setup)
        case .lockdownHint:
            strip.hideChip(.lockdownHint)
            handleAppHopTap()
        case .copyReply:
            guard strip.activeChip == .copyReply, let pending = offer, !pending.isDictation else { return }
            invalidateOffer()
            guard ContinuousClock.now < pending.expires, let current = insertionContext(allowCopy: true),
                  pending.target.matchesForInsertion(current.target) else {
                deliveryRefused(isDictation: false)
                return
            }
            UIPasteboard.general.setItems(
                [["public.utf8-plain-text": pending.text]],
                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]
            )
            strip.flashConfirmation(uiLanguage.resolvedIsPortuguese ? "Resposta copiada" : "Reply copied")
        case .fieldChanged:
            let pending = offer
            invalidateOffer()
            guard let pending else { return }
            guard ContinuousClock.now < pending.expires, let destination = insertionContext(),
                  pending.target.matchesForInsertion(destination.target) else {
                deliveryRefused(isDictation: pending.isDictation)
                return
            }
            insertResult(pending.text, at: destination, isDictation: pending.isDictation)
        case .message:
            strip.hideChip(.message)
        case .aiPrompt:
            submitAIPrompt()
        }
    }

    func strip(_ strip: SussurroStripView, didDismissChip chip: SussurroStripView.Chip) {
        switch chip {
        case .undoDictation, .fullAccessHint:
            interactionMachine.apply(.clearUndoOrDismissHint)
        case .fieldChanged, .copyReply:
            invalidateOffer()
        case .aiPrompt:
            closeAIPromptBar()
        case .paste, .message, .lockdownHint:
            break
        }
    }

    func stripCancelDictation(_ strip: SussurroStripView) {
        cancelDictation()
    }

    func stripVoiceKeyTouchDown(_ strip: SussurroStripView) {
        isPushToTalkActive = false
        let warmUntil = bridge.readSnapshot()?.warmUntil ?? 0
        let memOK = KeyboardMemoryBudget.allowsCaptureStart(
            headroomBytes: availableMemoryBytes(),
            isWarmCapture: KeyboardWebCapturePool.shared.hasWarmCapture,
            memoryWarned: memoryWarned
        )
        interactionMachine.apply(.updateEnv(
            hasFullAccess: hasFullAccess,
            availableMemOK: memOK,
            warmHostActive: warmUntil > Date().timeIntervalSince1970
        ))
        interactionMachine.apply(.hexTouchDown)
    }

    func stripVoiceKeyHoldFired(_ strip: SussurroStripView) {
        guard hasFullAccess, !isDictating, !isTranscribing else { return }
        isPushToTalkActive = true
        startInKeyboardDictation()
    }

    func stripVoiceKeyReleased(_ strip: SussurroStripView, afterHold: Bool) {
        if isPushToTalkActive {
            isPushToTalkActive = false
            if isDictating { stopInKeyboardDictation() }
            return
        }
        guard !isTranscribing else { return }
        handleDictateTap()
    }

    func stripVoiceKeySlideUp(_ strip: SussurroStripView) {
        guard !isDictating else { return }
        interactionMachine.apply(.hexSlidePastThreshold)
        if hasFullAccess {
            openStyleMenu()
        } else {
            showTemporaryFullAccessBanner()
        }
    }

    func strip(_ strip: SussurroStripView, voiceKeyDragMovedToWindowPoint point: CGPoint) {
        guard styleMenuVisible, let styleMenu else { return }
        let local = overlayHost.convert(point, from: nil)
        styleMenu.highlight(styleMenu.style(atHostPoint: local, in: overlayHost) ?? prefs.formatting.style)
    }

    func strip(_ strip: SussurroStripView, voiceKeyDragEndedAtWindowPoint point: CGPoint) {
        guard styleMenuVisible, let styleMenu else { return }
        let local = overlayHost.convert(point, from: nil)
        if let style = styleMenu.style(atHostPoint: local, in: overlayHost) {
            selectStyle(style)
        } else {
            // Released away from the capsule: keep the menu open for a direct tap.
            styleMenu.highlight(prefs.formatting.style)
        }
    }

    func stripVoiceKeyCancelled(_ strip: SussurroStripView) {
        isPushToTalkActive = false
        if isDictating { cancelDictation() }
        else if !isTranscribing { interactionMachine.apply(.cancel) }
    }
}

// MARK: - Legacy Emoji Extension Removed (see KeyboardEmojiController.swift)

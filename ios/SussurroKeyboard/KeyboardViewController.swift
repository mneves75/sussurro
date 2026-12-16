import AVFAudio
import Foundation
import notify
import os
import SussurroCore
import Synchronization
import UIKit
import UniformTypeIdentifiers

private final class EmojiGridCell: UICollectionViewCell {
    static let reuseIdentifier = "EmojiCell"

    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.frame = contentView.bounds
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 30)
        isAccessibilityElement = true
        accessibilityTraits = .button
        contentView.addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(emoji: String) {
        label.text = emoji
        accessibilityLabel = emoji
    }
}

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
    private let loadGuard = LoadGuard(modelKey: "cohereCoreML")
    private let coreMLActor = CohereCoreMLActor()
    private let appleSpeechActor = AppleSpeechActor()
    private let companionClient = CompanionClient()
    private let learnedWordsStore = LearnedWordsStore()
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
    private var isTranscribingCoreML = false
    private var releaseCoreMLAfterTranscription = false
    private var verifiedCoreMLANE: Bool?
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
    private var pendingRedirectText: String?
    private var isPushToTalkActive = false
    private var interactionMachine = KeyboardInteractionMachine()
    private lazy var voiceHaptic = UIImpactFeedbackGenerator(style: .rigid)

    // Apple Intelligence prompt state
    private var isAIPromptMode = false
    private var isRunningAIPrompt = false
    private var aiPromptBuffer = ""
    private var aiPromptStatus: String?
    private var aiPromptTask: Task<Void, Never>?

    // Typing state
    private var lexiconWords: [String] = []
    private var currentSuggestions: [KeyboardSuggestion] = []
    private var suggestionsToken = ""
    private var glideVocabulary: GlideVocabulary?
    private var lastGlide: (target: KeyboardDocumentSnapshot, inserted: String, choices: [KeyboardSuggestion])?
    private var stripTarget: KeyboardDocumentSnapshot?
    private var suggestionTarget: KeyboardDocumentSnapshot?
    private var settingsToken: Int32 = -1
    private var suggestionTask: Task<Void, Never>?
    private var pendingSuggestionTarget: KeyboardDocumentSnapshot?
    private var predictionTask: Task<Void, Never>?
    private var lastAutocorrection: PendingKeyboardCorrection?
    private var expectedAfterSpace: KeyboardDocumentSnapshot?
    private var suppressedAutocorrectWord: String?
    private var lastDocumentID: UUID?
    private var showEmojiPanel = false
    private var presenceTimer: Timer?

    // Views (styleMenu and emojiContainer are created lazily and evicted on disappear/memory warning)
    private let stripView = SussurroStripView()
    private let keyPlane = SussurroKeyPlaneView()
    private var styleMenu: SussurroStyleMenuOverlay?
    private let overlayHost = KeyboardOverlayHostView()
    private var emojiContainer: UIView?
    private var emojiPanel: UICollectionView?
    private var emojiToolbar: UIStackView?
    private var emojiButtons: [UIButton] = []
    private var visibleEmojis: [String] = []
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
        isShown = false
        lastAutocorrection = nil
        expectedAfterSpace = nil
        suppressedAutocorrectWord = nil
        lastGlide = nil
        stripTarget = nil
        undoInsertion = nil
        pendingRedirectText = nil
        stripView.hideChip(.fieldChanged)
        stripView.hideChip(.undoDictation)
        cancelLaunchWork()
        abandonWarmWait()
        aiPromptTask?.cancel()
        aiPromptTask = nil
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
        loadGuard.noteLaunch()
        reloadPreferences()
        syncCapitalization(before: textDocumentProxy.documentContextBeforeInput)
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
        keyboardSessionID = Int(Date().timeIntervalSince1970)
        reloadPreferences()
        logFieldTraits("appear")
        layoutEngine = KeyboardLayoutEngine()
        syncCapitalization(before: textDocumentProxy.documentContextBeforeInput)
        learnedWordsStore.reload(prunePersisted: true)
        applyPalette()
        updateVoiceKey()
        applyModeVisibility()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        configureHistoryMenu()
        deliverPendingHostTranscriptIfFresh()
        refreshVoiceStatus()
        if SharedUITextCheckerBox.shared.isWarmed || autocorrectEngine.currentWordPrefix(in: textDocumentProxy.documentContextBeforeInput).isEmpty {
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
        let context = TypingContext(textDocumentProxy)
        if context.target.documentID != lastDocumentID {
            lastDocumentID = context.target.documentID
            expectedAfterSpace = nil
            layoutEngine = KeyboardLayoutEngine()
            keyPlane.resetTouches(reason: "documentIDChanged")
            logFieldTraits("documentIDChanged")
            lastGlide = nil
            lastAutocorrection = nil
            suppressedAutocorrectWord = nil
            stripTarget = nil
            cancelPendingSuggestions()
        }
        syncCapitalization(before: context.before)
        rebuildKeys()
        // UIKit can report a single edit through both text and selection callbacks.
        guard context.target != (pendingSuggestionTarget ?? stripTarget) else { return }
        if context.target != expectedAfterSpace { layoutEngine.resetTapSequence() }
        refreshSuggestions(context: context)
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        memoryWarned = true
        memoryWarnedAt = Date()
        cancelLaunchWork()
        glideVocabulary = nil
        if isShown { loadGlideVocabularyIfNeeded() }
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
        if isTranscribingCoreML {
            releaseCoreMLAfterTranscription = true
        } else {
            Task { await coreMLActor.unload() }
        }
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
        loadGlideVocabularyIfNeeded()
    }

    private func loadGlideVocabularyIfNeeded() {
        guard !isDictationBarMode, glideVocabulary == nil else { return }
        // The small mapped indexes can recover independently of dictation and prediction.
        let bundle = nibBundle ?? .main
        launchTasks.append(Task { @MainActor [weak self] in
            if self?.memoryWarned == true {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let available = self?.availableMemoryBytes(),
                      available >= KeyboardLaunchWork.optionalHeadroomNeeded else { return }
            }
            let vocabulary = await GlideVocabulary.readIndexes(in: bundle)
            guard !Task.isCancelled, let self, self.isShown else { return }
            self.glideVocabulary = vocabulary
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
        guard previous != prefs || settings != appSettings else { return }
        if previous.showNumberRow != prefs.showNumberRow || previous.showEmojiKey != prefs.showEmojiKey
            || previous.presentationMode != prefs.presentationMode || previous.typing.swipeTyping != prefs.typing.swipeTyping {
            keyPlane.resetTouches(reason: "prefsChanged")
        }
        if previous.typing.swipeTyping != prefs.typing.swipeTyping || previous.presentationMode != prefs.presentationMode {
            loadGlideVocabularyIfNeeded()
        }
        if !prefs.typing.swipeTyping { lastGlide = nil }
        applyPalette()
        syncCapitalization(before: textDocumentProxy.documentContextBeforeInput)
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
        if let emojiContainer {
            return emojiContainer
        }
        let container = UIView()
        let flow = UICollectionViewFlowLayout()
        flow.minimumInteritemSpacing = 0
        flow.minimumLineSpacing = 0
        let collection = UICollectionView(frame: .zero, collectionViewLayout: flow)
        collection.backgroundColor = .clear
        collection.contentInsetAdjustmentBehavior = .never
        collection.topEdgeEffect.isHidden = true
        collection.bottomEdgeEffect.isHidden = true
        collection.showsVerticalScrollIndicator = false
        collection.dataSource = self
        collection.delegate = self
        collection.register(EmojiGridCell.self, forCellWithReuseIdentifier: EmojiGridCell.reuseIdentifier)
        container.addSubview(collection)

        let toolbar = UIStackView()
        toolbar.distribution = .fillEqually
        toolbar.tintColor = palette.textBase
        container.addSubview(toolbar)
        let pt = uiLanguage.resolvedIsPortuguese
        let abcButton = UIButton(type: .system)
        abcButton.setTitle("ABC", for: .normal)
        abcButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        abcButton.titleLabel?.adjustsFontSizeToFitWidth = true
        abcButton.accessibilityLabel = pt ? "Voltar às letras" : "Back to letters"
        abcButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.tearDownEmojiPanel()
            self.layoutEngine.plane = .lettersLower
            self.syncCapitalization(before: self.textDocumentProxy.documentContextBeforeInput)
            self.applyModeVisibility()
            self.refreshSuggestions()
        }, for: .touchUpInside)
        toolbar.addArrangedSubview(abcButton)
        if needsInputModeSwitchKey {
            let globe = UIButton(type: .system)
            globe.setImage(UIImage(systemName: "globe"), for: .normal)
            globe.accessibilityLabel = pt ? "Mudar teclado" : "Switch keyboard"
            globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
            toolbar.addArrangedSubview(globe)
        }

        for group in KeyboardLayoutEngine.EmojiGroup.allCases {
            let (symbol, name) = switch group {
            case .all: ("clock", pt ? "Recentes e todos" : "Recents and all")
            case .faces: ("face.smiling", pt ? "Rostos" : "Faces")
            case .gestures: ("hand.wave", pt ? "Gestos" : "Gestures")
            case .symbols: ("heart", pt ? "Símbolos e objetos" : "Symbols and objects")
            }
            // System buttons invert selected images on top of our selection fill.
            let button = UIButton(type: .custom)
            button.setImage(UIImage(systemName: symbol)?.withRenderingMode(.alwaysTemplate), for: .normal)
            button.accessibilityLabel = name
            button.layer.cornerRadius = 9
            button.addAction(UIAction { [weak self, weak button] _ in
                self?.selectEmojiGroup(group, button: button)
            }, for: .touchUpInside)
            emojiButtons.append(button)
            toolbar.addArrangedSubview(button)
        }

        let deleteButton = UIButton(type: .system)
        deleteButton.setImage(UIImage(systemName: "delete.left"), for: .normal)
        deleteButton.accessibilityIdentifier = "emoji.delete"
        deleteButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.isAIPromptMode, self.handleAIPromptAction(.backspace(isRepeat: false)) { return }
            self.handleBackspace(isRepeat: false)
        }, for: .touchUpInside)
        deleteButton.accessibilityLabel = pt ? "Apagar" : "Delete"
        toolbar.addArrangedSubview(deleteButton)

        container.isHidden = true
        view.insertSubview(container, belowSubview: overlayHost)
        (view as? KeyboardInputView)?.noteMountedSubview(container)

        emojiContainer = container
        emojiPanel = collection
        emojiToolbar = toolbar
        selectEmojiGroup(.all, button: emojiButtons.first)
        layoutChrome()
        return container
    }

    private func selectEmojiGroup(_ group: KeyboardLayoutEngine.EmojiGroup, button: UIButton?) {
        for item in emojiButtons {
            item.isSelected = item === button
            item.backgroundColor = item.isSelected ? palette.selectionFill : .clear
        }
        // Freeze the order while typing so repeated taps insert the same emoji.
        visibleEmojis = group.orderedItems(recents: prefs.recentEmojis)
        emojiPanel?.reloadData()
        emojiPanel?.setContentOffset(.zero, animated: false)
    }

    private func tearDownEmojiPanel() {
        showEmojiPanel = false
        emojiPanel?.dataSource = nil
        emojiPanel?.delegate = nil
        emojiContainer?.removeFromSuperview()
        emojiContainer = nil
        emojiPanel = nil
        emojiToolbar = nil
        emojiButtons.removeAll()
        visibleEmojis.removeAll()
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
        overlayHost.frame = bounds

        if let emojiContainer, let emojiPanel, let emojiToolbar {
            emojiContainer.frame = keyArea
            let bottom = max(0, keyArea.height - 44 - metrics.keysBottom)
            let width = max(0, keyArea.width - 2 * metrics.side)
            let grid = KeyboardLayoutEngine.emojiGrid(width: width, height: bottom, isPad: metrics.isPad)
            let frame = CGRect(x: metrics.side, y: floor((bottom - grid.height) / 2),
                               width: width, height: grid.height)
            if let flow = emojiPanel.collectionViewLayout as? UICollectionViewFlowLayout,
               flow.itemSize != grid.cell || emojiPanel.frame != frame {
                emojiPanel.frame = frame
                flow.itemSize = grid.cell
                flow.invalidateLayout()
                emojiPanel.setContentOffset(.zero, animated: false)
            }
            emojiToolbar.frame = CGRect(x: metrics.side, y: bottom, width: width, height: 44)
        }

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
        stripView.apply(palette: palette)
        emojiToolbar?.tintColor = palette.textBase
        for button in emojiButtons where button.isSelected {
            button.backgroundColor = palette.selectionFill
        }
        if let styleMenu, !styleMenu.isHidden {
            styleMenu.configure(selected: prefs.formatting.style, language: uiLanguage, palette: palette)
        }
    }

    private func applyModeVisibility() {
        // Keep the insertion point stable until the persisted transcript is delivered.
        let dictationActive = isDictating || isTranscribing
        keyPlane.isHidden = showEmojiPanel && !dictationActive
        keyPlane.isUserInteractionEnabled = !dictationActive
        keyPlane.accessibilityElementsHidden = dictationActive
        if showEmojiPanel && !dictationActive {
            let container = ensureEmojiContainer()
            container.isHidden = false
        } else {
            emojiContainer?.isHidden = true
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
            + " vocabulary=\(glideVocabulary != nil) practice=\(KeyboardDiagnostics.practiceActive)")
    }

    private func cancelPendingSuggestions() {
        suggestionTask?.cancel()
        suggestionTask = nil
        pendingSuggestionTarget = nil
    }

    private func refreshSuggestions(context supplied: TypingContext? = nil, forcePasteboardCheck: Bool = false) {
        cancelPendingSuggestions()
        cancelPrediction()
        guard !keyPlane.isTrackpadActive else { return }
        if showEmojiPanel {
            stripView.hideChip(.paste)
            stripView.setSuggestions([])
            return
        }
        let context = supplied ?? TypingContext(textDocumentProxy)
        let target = context.target
        stripTarget = target
        if let lastGlide, lastGlide.target == target {
            currentSuggestions = lastGlide.choices
            suggestionsToken = ""
            stripView.setSuggestions(currentSuggestions)
            updatePasteChip(target: target, forceCheck: false)
            return
        }
        lastGlide = nil
        let before = context.before
        // The immediate read after insertText may still describe the pre-edit field.
        if let correction = lastAutocorrection, target != correction.original,
           !correction.canRevert(at: target, before: before) {
            lastAutocorrection = nil
        }
        guard target != lastAutocorrection?.original, target.selectedText.isEmpty, !target.cursorInsideWord else {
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
        currentSuggestions = autocorrectEngine.suggestions(
            contextBefore: before,
            primaryLanguage: language,
            checker: spellChecker,
            learnedWords: learnedWordsStore.allWords(),
            personalVocabulary: appSettings.personalVocabulary,
            replacementRules: appSettings.replacementRules,
            lexiconTerms: lexiconWords,
            pendingRevert: lastAutocorrection?.edit,
            bundledCorrection: glideVocabulary?.correction(for:)
        )
        if KeyboardDiagnostics.enabled, KeyboardDiagnostics.practiceActive, !suggestionsToken.isEmpty {
            KeyboardDiagnostics.event("ac.slots", "token=\(suggestionsToken) auto=\(autocorrectEngine.isAutocorrectEnabled) "
                + currentSuggestions.map { $0.replacement + ($0.willAutoReplace ? "*" : "") }.joined(separator: "|"))
        }
        // Generic next words would otherwise occupy the strip before the first keystroke.
        let initialPredictions = (before ?? "").isEmpty && currentSuggestions.allSatisfy { $0.kind == .nextWord }
        stripView.setSuggestions(initialPredictions ? [] : currentSuggestions)
        updatePasteChip(target: target, forceCheck: forcePasteboardCheck)
        guard prefs.typing.predictWithAppleIntelligence, suggestionsToken.isEmpty,
              lastAutocorrection == nil, canPredictNextWord else { return }
        guard let context = KeyboardNextWord.context(from: target) else { return }
        predictionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
            guard self?.canPredictNextWord == true,
                  self?.currentDocumentSnapshot() == target,
                  let output = await KeyboardNextWord.predict(context: context, language: language),
                  !Task.isCancelled, let self, self.canPredictNextWord,
                  self.currentDocumentSnapshot() == target else { return }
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
        layoutEngine.applyAutoCapitalization(contextBefore: before, mode: mode)
    }

    private func refreshAfterEdit(deferSpelling: Bool = false) {
        let context = TypingContext(textDocumentProxy)
        syncCapitalization(before: context.before)
        rebuildKeys()
        guard deferSpelling, isShown else {
            refreshSuggestions(context: context)
            return
        }

        // Let UIKit draw the key first. A boundary flushes the last edit synchronously.
        cancelPrediction()
        suggestionTask?.cancel()
        pendingSuggestionTarget = context.target
        suggestionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
            guard let self, self.isShown else { return }
            self.refreshSuggestions()
        }
    }

    /// Space / closing punctuation / return: applies an active `primary(autoReplace: true)` correction.
    private func commitWordBoundary(_ boundary: String, context supplied: TypingContext? = nil) {
        let proxy = textDocumentProxy
        let context = supplied ?? TypingContext(proxy)
        if context.target == lastAutocorrection?.original {
            // Another boundary arrived before the host acknowledged the previous replacement.
            proxy.insertText(boundary)
            return
        }
        let before = context.before
        let token = autocorrectEngine.currentWordPrefix(in: before)
        if !token.isEmpty, prefs.typing.autocorrection, autocorrectEnabledForField,
           context.target.documentID == lastDocumentID,
           suggestionTask != nil || (stripTarget != context.target && token != suggestionsToken) {
            refreshSuggestions(context: context)
        }
        let suppressed = suppressedAutocorrectWord?.lowercased() == token.lowercased()
        suppressedAutocorrectWord = nil

        if let primary = currentSuggestions.first(where: \.willAutoReplace),
           !suppressed, prefs.typing.autocorrection, autocorrectEnabledForField,
           token == suggestionsToken, let target = stripTarget,
           let correction = primary.commit(token: token, boundary: boundary, target: target,
                                           current: currentDocumentSnapshot(), before: before, input: proxy) {
            lastAutocorrection = correction
            KeyboardDiagnostics.event("ac.commit", KeyboardDiagnostics.practiceActive ? "from=\(token) to=\(primary.replacement)" : "")
            return
        }
        if KeyboardDiagnostics.enabled, !token.isEmpty {
            let why = suppressed ? "suppressed" : !prefs.typing.autocorrection ? "prefOff" : !autocorrectEnabledForField ? "fieldOff"
                : token != suggestionsToken ? "staleToken" : currentSuggestions.contains(where: \.willAutoReplace) ? "commitRefused" : "noAuto"
            KeyboardDiagnostics.event("ac.keep", "why=\(why)" + (KeyboardDiagnostics.practiceActive ? " token=\(token)" : ""))
        }

        if !token.isEmpty, context.target.selectedText.isEmpty, !context.target.cursorInsideWord {
            recordStandingWordIfNeeded(token)
        }
        proxy.insertText(boundary)
        lastAutocorrection = nil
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

    private func recordStandingWordIfNeeded(_ token: String) {
        guard canLearnTypedWords else { return }
        guard !learnedWordsStore.contains(token) else { return }
        let known = spellChecker.isWordValid(token, language: KeyboardAutocorrectEngine.ptBRLocale)
            || spellChecker.isWordValid(token, language: KeyboardAutocorrectEngine.enUSLocale)
        guard !known else { return }
        learnedWordsStore.recordStandingWord(token, sessionID: keyboardSessionID)
    }

    private func insertCharacter(_ character: String) {
        dismissTransientChips()
        if [".", ",", "!", "?", ":", ";"].contains(character) {
            commitWordBoundary(character)
        } else {
            let separate = character.first?.isLetter == true && lastGlide != nil
                && lastGlide?.target == currentDocumentSnapshot()
            textDocumentProxy.insertText(separate ? " " + character : character)
            lastAutocorrection = nil
        }
        layoutEngine.didTypeCharacter()
        refreshAfterEdit(deferSpelling: character.first?.isLetter == true)
    }

    private func handleSpace() {
        dismissTransientChips()
        let proxy = textDocumentProxy
        let returnToLetters: Bool = switch proxy.keyboardType {
        case .numbersAndPunctuation?, .numberPad?, .phonePad?, .decimalPad?, .asciiCapableNumberPad?: false
        default: true
        }
        let context = TypingContext(proxy)
        if context.target != expectedAfterSpace { layoutEngine.resetTapSequence() }
        expectedAfterSpace = nil
        if layoutEngine.handleSpaceTap(contextBefore: context.before, returnToLetters: returnToLetters) {
            proxy.deleteBackward()
            proxy.insertText(". ")
            lastAutocorrection = nil
            suppressedAutocorrectWord = nil
        } else {
            commitWordBoundary(" ", context: context)
            expectedAfterSpace = lastAutocorrection?.expected ?? KeyboardDocumentSnapshot(
                documentID: context.target.documentID, beforeInput: (context.before ?? "") + " ",
                selectedText: nil, afterInput: context.target.afterInputHead
            )
        }
        refreshAfterEdit()
    }

    private func handleReturn() {
        dismissTransientChips()
        KeyboardDiagnostics.event("mark.return")
        commitWordBoundary("\n")
        refreshAfterEdit()
    }

    private func handleBackspace(isRepeat: Bool) {
        dismissTransientChips()
        let proxy = textDocumentProxy
        if !isRepeat, canUndoGlide, let glide = lastGlide {
            KeyboardDiagnostics.event("glide.undo")
            lastGlide = nil
            for _ in glide.inserted { proxy.deleteBackward() }
            refreshAfterEdit()
            return
        }
        if !isRepeat,
           let correction = lastAutocorrection,
           correction.revert(at: currentDocumentSnapshot(), before: proxy.documentContextBeforeInput,
                             keepBoundary: false, input: proxy) {
            lastAutocorrection = nil
            suppressedAutocorrectWord = correction.edit.originalWord
            KeyboardDiagnostics.event("ac.revert", KeyboardDiagnostics.practiceActive ? "to=\(correction.edit.originalWord)" : "")
            refreshAfterEdit()
            stripView.flashConfirmation(KeyboardCopy.reverted(correction.edit.originalWord, uiLanguage))
            return
        }
        proxy.deleteBackward()
        lastAutocorrection = nil
        refreshAfterEdit(deferSpelling: true)
    }

    private func deleteWordBackward() {
        if let selected = textDocumentProxy.selectedText, !selected.isEmpty {
            textDocumentProxy.deleteBackward()
            lastAutocorrection = nil
            suppressedAutocorrectWord = nil
            refreshAfterEdit()
            return
        }
        let chars = Array(textDocumentProxy.documentContextBeforeInput ?? "")
        var index = chars.count - 1
        var count = 0
        while index >= 0, chars[index].isWhitespace {
            count += 1
            index -= 1
        }
        while index >= 0, chars[index].isLetter || chars[index].isNumber || chars[index] == "'" || chars[index] == "-" {
            count += 1
            index -= 1
        }
        if count == 0, !chars.isEmpty { count = 1 }
        for _ in 0..<count {
            textDocumentProxy.deleteBackward()
        }
        lastAutocorrection = nil
        suppressedAutocorrectWord = nil
        refreshAfterEdit()
    }

    private func applySuggestion(_ suggestion: KeyboardSuggestion) {
        if let pendingSuggestionTarget {
            let context = TypingContext(textDocumentProxy)
            refreshSuggestions(context: context)
            guard pendingSuggestionTarget == context.target else { return }
        }
        guard currentSuggestions.contains(suggestion), stripTarget == currentDocumentSnapshot(),
              suggestionTarget == nil || canPredictNextWord else {
            refreshSuggestions()
            return
        }
        cancelPrediction()
        layoutEngine.resetTapSequence()
        dismissTransientChips()
        let proxy = textDocumentProxy
        switch suggestion.kind {
        case .revert:
            guard let correction = lastAutocorrection,
                  correction.revert(at: currentDocumentSnapshot(), before: proxy.documentContextBeforeInput,
                                    keepBoundary: true, input: proxy) else {
                lastAutocorrection = nil
                refreshAfterEdit()
                return
            }
            if canLearnTypedWords {
                learnedWordsStore.recordStandingWord(correction.edit.originalWord, sessionID: keyboardSessionID)
            }
            lastAutocorrection = nil
        case .keepLiteral:
            if canLearnTypedWords {
                learnedWordsStore.learnExplicitly(suggestion.replacement)
            }
            proxy.insertText(" ")
            lastAutocorrection = nil
        case .primary, .secondary:
            let token = autocorrectEngine.currentWordPrefix(in: proxy.documentContextBeforeInput)
            for _ in 0..<token.count {
                proxy.deleteBackward()
            }
            proxy.insertText(suggestion.replacement + " ")
            lastAutocorrection = nil
        case .nextWord:
            proxy.insertText(autocorrectEngine.nextWordInsertion(suggestion.replacement, contextBefore: proxy.documentContextBeforeInput))
            lastAutocorrection = nil
        }
        suppressedAutocorrectWord = nil
        refreshAfterEdit()
    }

    /// Dictated or AI text copied for the redirect chip: device-local (no Universal Clipboard) and self-expiring.
    private func copyEphemeral(_ text: String) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]
        )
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
            guard let self, self.isShown, self.hasFullAccess, !self.isDictating,
                  !self.isTranscribing, !self.isAIPromptMode,
                  self.textDocumentProxy.isSecureTextEntry != true,
                  target.matchesForInsertion(self.currentDocumentSnapshot()) else { return }
            self.dismissTransientChips()
            self.undoInsertion = (target, text)
            self.textDocumentProxy.insertText(text)
            self.lastAutocorrection = nil
            self.refreshAfterEdit()
            self.showUndoChip()
        }
    }

    private func handlePasteTap() {
        stripView.hideChip(.paste)
        guard canOfferPaste(at: currentDocumentSnapshot()),
              let text = UIPasteboard.general.string, !text.isEmpty else { return }
        textDocumentProxy.insertText(text)
        refreshAfterEdit()
    }

    private func dismissTransientChips() {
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
        guard let undo = undoInsertion else { return }
        undoInsertion = nil
        guard undo.target.canUndo(undo.text, current: currentDocumentSnapshot(),
                                   beforeInput: textDocumentProxy.documentContextBeforeInput) else { return }
        for _ in undo.text { textDocumentProxy.deleteBackward() }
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
        cancelPrediction()
        isAIPromptMode = true
        aiPromptStatus = nil
        showEmojiPanel = false
        if layoutEngine.plane == .lettersUpper {
            layoutEngine.plane = .lettersLower
        }
        applyModeVisibility()
        refreshAIPromptBar()
    }

    private func closeAIPromptBar() {
        aiPromptTask?.cancel()
        aiPromptTask = nil
        isAIPromptMode = false
        isRunningAIPrompt = false
        aiPromptBuffer = ""
        aiPromptStatus = nil
        refreshAIPromptBar()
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
        if isRunningAIPrompt {
            message = KeyboardCopy.aiWorking(uiLanguage)
        } else if let aiPromptStatus {
            message = aiPromptStatus
        } else if aiPromptBuffer.isEmpty {
            message = KeyboardCopy.aiPromptPlaceholder(uiLanguage)
        } else {
            message = aiPromptBuffer
        }
        let canSend = !trimmed.isEmpty && !isRunningAIPrompt
        stripView.showChip(
            .aiPrompt,
            message: message,
            actionTitle: canSend ? KeyboardCopy.aiSend(uiLanguage) : nil,
            dismissible: true
        )
    }

    /// Routes key-plane actions into the prompt buffer while AI prompt mode is active.
    private func handleAIPromptAction(_ action: SussurroKeyPlaneView.Action) -> Bool {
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
        case .shift, .layerSwitch, .globe, .emoji:
            return false
        }
        aiPromptStatus = nil
        refreshAIPromptBar()
        return true
    }

    private func submitAIPrompt() {
        let prompt = aiPromptBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isRunningAIPrompt else { return }
        let availability = FoundationModelsPolisher.availability()
        guard availability.isAvailable else {
            aiPromptStatus = availability.label
            refreshAIPromptBar()
            return
        }

        isRunningAIPrompt = true
        aiPromptStatus = nil
        refreshAIPromptBar()
        let surrounding = textDocumentProxy.documentContextBeforeInput
        let targetSnapshot = currentDocumentSnapshot()
        let lang = appSettings.language

        aiPromptTask?.cancel()
        aiPromptTask = Task { @MainActor [weak self] in
            let generated = await FoundationModelsPolisher.generatePromptResponse(
                prompt,
                surroundingContext: surrounding,
                language: lang
            )
            guard !Task.isCancelled, let self else { return }
            self.isRunningAIPrompt = false
            if let generated, !generated.isEmpty {
                self.closeAIPromptBar()
                if !targetSnapshot.matchesForInsertion(self.currentDocumentSnapshot()) {
                    self.pendingRedirectText = generated
                    if self.hasFullAccess {
                        self.copyEphemeral(generated)
                    }
                    self.stripView.showChip(
                        .fieldChanged,
                        message: KeyboardCopy.fieldChangedCopied(self.uiLanguage),
                        actionTitle: L10n.kbdPaste(self.uiLanguage),
                        dismissible: true,
                        autoHideAfter: .seconds(8)
                    )
                    return
                }
                self.undoInsertion = (targetSnapshot, generated)
                self.textDocumentProxy.insertText(generated)
                self.showUndoChip()
                self.refreshAfterEdit()
            } else {
                self.aiPromptStatus = KeyboardCopy.aiUnavailable(self.uiLanguage)
                self.refreshAIPromptBar()
            }
        }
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
            status = loadGuard.isCircuitOpen ? .degraded : .ready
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
        stripView.showChip(
            .fullAccessHint,
            message: L10n.kbdFullAccessBanner(uiLanguage),
            actionTitle: L10n.kbdOpenApp(uiLanguage),
            dismissible: true,
            autoHideAfter: .seconds(8)
        )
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

    private struct TypingContext {
        let before: String?
        let target: KeyboardDocumentSnapshot

        @MainActor init(_ proxy: any UITextDocumentProxy) {
            before = proxy.documentContextBeforeInput
            target = KeyboardDocumentSnapshot(
                documentID: KeyboardDocumentProxySafety.documentIdentifier(of: proxy),
                beforeInput: before, selectedText: proxy.selectedText, afterInput: proxy.documentContextAfterInput
            )
        }
    }

    private func currentDocumentSnapshot() -> KeyboardDocumentSnapshot {
        TypingContext(textDocumentProxy).target
    }

    /// Inserts an already-persisted transcript only if the field/cursor is unchanged since dictation
    /// began; otherwise copies it and offers Paste (the text is already safe in `HistoryStore`).
    private func deliverPersistedTranscript(_ text: String) {
        let inserted = text + " "
        let startSnapshot = dictationDocumentSnapshot
        dictationDocumentSnapshot = nil
        guard isShown, hasFullAccess else { return }
        if let startSnapshot, !startSnapshot.matchesForInsertion(currentDocumentSnapshot()) {
            pendingRedirectText = inserted
            if hasFullAccess {
                copyEphemeral(text)
            }
            stripView.showChip(
                .fieldChanged,
                message: KeyboardCopy.fieldChangedCopied(uiLanguage),
                actionTitle: L10n.kbdPaste(uiLanguage),
                dismissible: true,
                autoHideAfter: .seconds(8)
            )
            return
        }
        undoInsertion = (currentDocumentSnapshot(), inserted)
        textDocumentProxy.insertText(inserted)
        lastAutocorrection = nil
        refreshAfterEdit()
        showUndoChip()
    }

    private func startInKeyboardDictation() {
        guard isShown, hasFullAccess, !isDictating, !isTranscribing else { return }
        cancelPrediction()
        triggerHaptic()
        stripView.hideChip(.undoDictation)
        closeStyleMenu()
        if isAIPromptMode { closeAIPromptBar() }
        keyPlane.resetTouches(reason: "dictationStart")
        // Capture the target field BEFORE any async capture/transcription starts.
        dictationDocumentSnapshot = currentDocumentSnapshot()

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
            handleAppHopTap()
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
            onSamples: { [weak self] chunk, level in
                guard let self, (self.isDictating || self.isStoppingLocalCapture),
                      !self.isWarmRemoteActive, self.activeJobID == jobID else { return }
                if self.isStartingDictation {
                    self.interactionMachine.apply(.firstAudioChunkArrived)
                    self.refreshVoiceStatus()
                }
                self.stripView.setLevel(level)
                let remaining = KeyboardMemoryBudget.maxInKeyboardSampleCount - self.capturedSamples.count
                if remaining > 0 {
                    let slice = chunk.count <= remaining ? chunk : Array(chunk.prefix(remaining))
                    self.capturedSamples.append(contentsOf: slice)
                    self.walContinuation?.yield(slice)
                }
                if self.isDictating, self.capturedSamples.count >= KeyboardMemoryBudget.maxInKeyboardSampleCount {
                    self.stopInKeyboardDictation()
                }
            },
            onFailure: { [weak self] reason in
                guard let self, self.activeJobID == jobID else { return }
                if !self.capturedSamples.isEmpty {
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
            cancelDictation()
            showStatusMessage(L10n.noSpeechCaptured(uiLanguage))
            return
        }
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
        let samples = capturedSamples
        capturedSamples.removeAll(keepingCapacity: false)
        activeJobID = nil
        guard !samples.isEmpty else {
            finishWALWriter(discardJobID: jobID)
            dictationDocumentSnapshot = nil
            interactionMachine.apply(.transcriptionFailed)
            refreshVoiceStatus()
            showStatusMessage(L10n.noSpeechCaptured(uiLanguage))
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
            self.reloadPreferences()
            do {
                let result: TranscriptionResult
                if let paired = CompanionKeychainStore().load(),
                   prefs.hasConfirmedCompanionConsent,
                   prefs.companionPreferenceRaw != CompanionEnginePreference.localOnly.rawValue {
                    await self.companionClient.configure(with: paired)
                    if let remoteRes = try? await self.companionClient.transcribe(
                        samples: samples,
                        language: self.appSettings.language,
                        mode: self.appSettings.transcriptMode,
                        timestamps: false,
                        quantization: .int4,
                        encoder: .gpu
                    ) {
                        result = remoteRes
                    } else {
                        result = try await self.transcribeOnDeviceInKeyboard(samples: samples, settings: self.appSettings)
                    }
                } else {
                    result = try await self.transcribeOnDeviceInKeyboard(samples: samples, settings: self.appSettings)
                }

                let replaced = ReplacementDictionary.apply(
                    result.text,
                    rules: self.appSettings.replacementRules,
                    vocabulary: self.appSettings.personalVocabulary
                )
                let styled = DictationStyleFormatter.format(
                    replaced,
                    options: self.prefs.formatting,
                    language: self.appSettings.language
                )
                let text = styled.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    let entry = HistoryEntry(
                        id: UUID(uuidString: jobID) ?? UUID(),
                        rawText: result.text,
                        finalText: text,
                        language: self.appSettings.language,
                        mode: self.appSettings.transcriptMode,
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
                    self.deliverPersistedTranscript(text)
                    self.successfulDictations += 1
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
                self.showStatusMessage(error.localizedDescription)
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
                    self.deliverPersistedTranscript(text)
                    self.successfulDictations += 1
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
        let audioSeconds = Double(samples.count) / 16_000.0
        let warnedAgo = memoryWarnedAt.map { Date().timeIntervalSince($0) }
        if !loadGuard.isCircuitOpen,
           CohereCoreMLActor.hasNeuralEngine,
           CohereCoreMLModelStore.isKeyboardEligible(),
           KeyboardMemoryBudget.allowsCoreMLTranscription(
               headroomBytes: availableMemoryBytes(),
               memoryWarned: memoryWarned,
               memoryWarnedAgo: warnedAgo,
               audioSeconds: audioSeconds
           ),
           let installed = CohereCoreMLModelStore.installed() {
            if verifiedCoreMLANE == nil {
                let ratio = await CohereCoreMLActor.encoderNeuralEngineRatio(encoderURL: installed.encoder)
                verifiedCoreMLANE = ratio >= 0.5
            }
            if verifiedCoreMLANE == true {
                isTranscribingCoreML = true
                loadGuard.beginAttempt()
                do {
                    let res = try await coreMLActor.transcribe(
                        samples: samples,
                        language: settings.language,
                        mode: settings.transcriptMode,
                        timestamps: false,
                        quantization: .int8,
                        encoder: .neuralEngine
                    )
                    loadGuard.endAttempt(succeeded: true)
                    isTranscribingCoreML = false
                    if releaseCoreMLAfterTranscription {
                        releaseCoreMLAfterTranscription = false
                        await coreMLActor.unload()
                    }
                    return res
                } catch {
                    loadGuard.endAttempt(succeeded: false)
                    isTranscribingCoreML = false
                    if releaseCoreMLAfterTranscription {
                        releaseCoreMLAfterTranscription = false
                        await coreMLActor.unload()
                    }
                    // Fall back to on-device Apple Speech if Cohere CoreML fails inside the extension.
                }
            }
        }
        return try await appleSpeechActor.transcribe(
            samples: samples,
            language: settings.language,
            mode: settings.transcriptMode,
            timestamps: false,
            quantization: .int8,
            encoder: .neuralEngine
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
        // After an app switch the destination may have changed. Require an explicit paste.
        pendingRedirectText = text + " "
        stripView.showChip(.fieldChanged,
                           message: uiLanguage.resolvedIsPortuguese ? "Ditado pronto" : "Dictation ready",
                           actionTitle: L10n.kbdPaste(uiLanguage), dismissible: true,
                           autoHideAfter: .seconds(15))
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
        guard let lastGlide, lastGlide.target == currentDocumentSnapshot() else { return false }
        return textDocumentProxy.documentContextBeforeInput?.hasSuffix(lastGlide.inserted) == true
    }

    var glideTarget: KeyboardDocumentSnapshot? {
        guard prefs.typing.swipeTyping, isShown, !isDictationBarMode, !isAIPromptMode, !showEmojiPanel,
              !isDictating, !isStoppingLocalCapture, !isTranscribing, !UIAccessibility.isVoiceOverRunning,
              glideVocabulary != nil, let target = pendingSuggestionTarget ?? stripTarget,
              target.selectedText.isEmpty, target.documentID != nil, !target.cursorInsideWord,
              isProseKeyboard, (textDocumentProxy.textContentType ?? nil) == nil else { return nil }
        // A deliberate gesture is text entry. It does not require passive learning or spell checking.
        return target
    }

    var glideDiagnosticReason: String {
        var reasons: [String] = []
        if !prefs.typing.swipeTyping { reasons.append("swipeOff") }
        if !isShown { reasons.append("hidden") }
        if isDictationBarMode || isAIPromptMode || showEmojiPanel { reasons.append("panelMode") }
        if isDictating || isStoppingLocalCapture || isTranscribing { reasons.append("dictation") }
        if UIAccessibility.isVoiceOverRunning { reasons.append("voiceOver") }
        if glideVocabulary == nil { reasons.append("noVocabulary") }
        if let target = pendingSuggestionTarget ?? stripTarget {
            if !target.selectedText.isEmpty { reasons.append("selection") }
            if target.documentID == nil { reasons.append("noDocumentID") }
            if target.cursorInsideWord { reasons.append("insideWord") }
        } else {
            reasons.append("noStripTarget")
        }
        if !isProseKeyboard { reasons.append("notProse") }
        if (textDocumentProxy.textContentType ?? nil) != nil { reasons.append("contentType") }
        return reasons.isEmpty ? "none" : reasons.joined(separator: ",")
    }

    func finishGlide(_ path: [CGPoint], centers: [Character: CGPoint], target: KeyboardDocumentSnapshot) {
        let stroke = KeyboardDiagnostics.stroke
        guard let glideVocabulary else {
            KeyboardDiagnostics.event("glide.drop", "reason=noVocabulary id=\(stroke)")
            return
        }
        guard let current = glideTarget else {
            KeyboardDiagnostics.event("glide.drop", "reason=targetNil id=\(stroke) why=\(glideDiagnosticReason)")
            return
        }
        guard current == target else {
            KeyboardDiagnostics.event("glide.drop", "reason=targetChanged id=\(stroke) \(KeyboardDiagnostics.difference(target, current))")
            return
        }
        let document = currentDocumentSnapshot()
        guard document == target else {
            KeyboardDiagnostics.event("glide.drop", "reason=documentChanged id=\(stroke) \(KeyboardDiagnostics.difference(target, document))")
            return
        }
        let language = prefs.typing.language.resolve(dictation: appSettings.language)
        let words = glideVocabulary.suggestions(path: path, centers: centers, language: language)
        let choices = words.enumerated().map { index, word in
            let text = switch shiftState {
            case .lower: word
            case .upper: word.prefix(1).uppercased() + word.dropFirst()
            case .capsLock: word.uppercased()
            }
            return KeyboardSuggestion(displayText: text, replacement: text,
                                      kind: index == 0 ? .primary(autoReplace: false) : .secondary)
        }
        guard let word = choices.first?.replacement else {
            KeyboardDiagnostics.event("glide.drop", "reason=decoderEmpty id=\(stroke) language=\(language.rawValue) "
                + glideVocabulary.diagnose(path: path, centers: centers, language: language))
            return
        }
        KeyboardDiagnostics.event("glide.ok", "id=\(stroke) n=\(choices.count)"
            + (KeyboardDiagnostics.practiceActive ? " top=" + choices.map(\.replacement).joined(separator: "|") : ""))
        dismissTransientChips()
        let needsSpace = target.beforeInputTail.last.map { !$0.isWhitespace && !"([{“‘".contains($0) } ?? false
        let insertion = needsSpace ? " " + word : word
        lastAutocorrection = nil
        suppressedAutocorrectWord = nil
        textDocumentProxy.insertText(insertion)
        let result = currentDocumentSnapshot()
        if result.documentID == target.documentID, result.beforeInputTail.hasSuffix(insertion) {
            lastGlide = (result, insertion, choices)
        }
        layoutEngine.didTypeCharacter()
        refreshAfterEdit()
    }

    func keyPlane(_ plane: SussurroKeyPlaneView, didPerform action: SussurroKeyPlaneView.Action) {
        if action != .space { expectedAfterSpace = nil }
        if action != .shift && action != .space { layoutEngine.resetTapSequence() }
        if isAIPromptMode, handleAIPromptAction(action) {
            return
        }
        switch action {
        case let .character(value):
            insertCharacter(value)
        case .shift:
            layoutEngine.toggleShift()
            rebuildKeys()
        case let .layerSwitch(layer):
            switch layer {
            case .letters:
                layoutEngine.plane = .lettersLower
                syncCapitalization(before: textDocumentProxy.documentContextBeforeInput)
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
        guard canLearnTypedWords else { return }
        learnedWordsStore.learnExplicitly(word)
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
        case .fieldChanged:
            strip.hideChip(.fieldChanged)
            if let text = pendingRedirectText {
                pendingRedirectText = nil
                undoInsertion = (currentDocumentSnapshot(), text)
                textDocumentProxy.insertText(text)
                showUndoChip()
                refreshAfterEdit()
            }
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
        case .fieldChanged:
            pendingRedirectText = nil
        case .aiPrompt:
            closeAIPromptBar()
        case .paste, .message:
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

// MARK: - Emoji Panel

extension KeyboardViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard let flow = emojiPanel?.collectionViewLayout as? UICollectionViewFlowLayout else { return }
        let row = flow.itemSize.height
        let end = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        targetContentOffset.pointee.y = min(end, max(0, (targetContentOffset.pointee.y / row).rounded() * row))
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        visibleEmojis.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: EmojiGridCell.reuseIdentifier,
            for: indexPath
        ) as? EmojiGridCell else {
            return collectionView.dequeueReusableCell(withReuseIdentifier: EmojiGridCell.reuseIdentifier, for: indexPath)
        }
        cell.configure(emoji: visibleEmojis[indexPath.item])
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard visibleEmojis.indices.contains(indexPath.item) else { return }
        let emoji = visibleEmojis[indexPath.item]
        collectionView.deselectItem(at: indexPath, animated: false)
        if isAIPromptMode {
            aiPromptBuffer.append(emoji)
            refreshAIPromptBar()
        } else {
            textDocumentProxy.insertText(emoji)
            lastAutocorrection = nil
        }
        prefs.recentEmojis.removeAll { $0 == emoji }
        prefs.recentEmojis.insert(emoji, at: 0)
        if prefs.recentEmojis.count > 12 {
            prefs.recentEmojis = Array(prefs.recentEmojis.prefix(12))
        }
        if let defaults = keyboardDefaults {
            var latest = IOSKeyboardPreferences.load(from: defaults)
            latest.recentEmojis = prefs.recentEmojis
            latest.save(to: defaults)
        }
        refreshSuggestions(forcePasteboardCheck: false)
    }
}

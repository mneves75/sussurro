import Foundation
import SussurroCore
import UIKit

/// App Review 4.4.1 daily-driver custom keyboard inspired by Hex:
/// - Full QWERTY (optional number row, dynamic localized Return key, localized `espaço`/`space`,
///   color themes, key pop-ups, configurable haptics, emoji picker, accents, spacebar trackpad,
///   backspace word swipe, iPadOS 44pt docked clearance, and offline `UITextChecker` + `UILexicon`).
/// - Dictation Bar mode when selected AND Full Access is ON (falls back to Full Keyboard otherwise).
/// - With Full Access ON: Hex key supports Tap, Push-to-Talk (0.35 s hold), and Style Menu (slide or button),
///   routing across Host Warm Session -> Companion -> CohereCoreML (ANE) -> AppleSpeech,
///   with WAL recovery and `ZeroVanishingText` persistence BEFORE insertion.
final class KeyboardViewController: UIInputViewController {
    private var layoutEngine = KeyboardLayoutEngine(plane: .lettersUpper)
    private var captureTransport: WebKitKeyboardCapture?
    private let bridge = KeyboardBridgeStore()
    private let wal = AudioCaptureWAL(directory: AudioCaptureWAL.defaultDirectory())
    private let historyStore: HistoryStore
    private let loadGuard = LoadGuard(modelKey: "cohereCoreML")
    private let coreMLActor = CohereCoreMLActor()
    private let appleSpeechActor = AppleSpeechActor()
    private let companionClient = CompanionClient()

    private let processStartTime = Date().timeIntervalSince1970
    private var prefs = IOSKeyboardPreferences()
    private var appSettings = AppSettings()
    private var uiLanguage: AppUILanguage = .system

    private var isDictating = false
    private var isStartingDictation = false
    private var activeJobID: String?
    private var isWarmRemoteActive = false
    private var warmWaitTask: Task<Void, Never>?
    private var capturedSamples: [Float] = []
    private var lastInsertedSnapshotID: String?
    private var lastInsertedTextLength = 0
    private var successfulDictations = 0
    private var lexiconWords: [String] = []
    private var currentSuggestions: [String] = []
    private var activeAccentChoices: [String] = []
    private var showStyleMenu = false
    private var showEmojiPanel = false
    private var fullAccessBannerDismissTask: Task<Void, Never>?
    private var presenceTimer: Timer?
    private var spaceTrackpadAccumulatedX: CGFloat = 0

    private var hexKeyTouchDownPoint: CGPoint?
    private var hexKeyHoldTask: Task<Void, Never>?
    private var isPushToTalkActive = false

    private let stackView = UIStackView()
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var topSpacerHeightConstraint: NSLayoutConstraint?
    private let topSpacer = UIView()
    private let voiceBar = UIStackView()
    private let fullAccessHintBar = UIStackView()
    private let styleMenuBar = UIStackView()
    private let suggestionBar = UIStackView()
    private let accentBar = UIStackView()
    private let dictationBarContainer = UIStackView()
    private let emojiPanel = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    private let rowsStack = UIStackView()

    private let dictateButton = UIButton(type: .system)
    private let styleChipButton = UIButton(type: .system)
    private let undoChipButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private let waveformStack = UIStackView()
    private let startingSpinner = UIActivityIndicatorView(style: .medium)
    private let keyPopupLabel = UILabel()
    private let textChecker = UITextChecker()

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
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

    override func viewDidLoad() {
        super.viewDidLoad()
        loadGuard.noteLaunch()
        reloadPreferences()
        setupLayout()
        applyModeVisibility()
        rebuildKeyRows()
        refreshVoiceStatus()
        loadLexiconAsync()
        reportPresence(isVisible: true)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        reloadPreferences()
        updateDockClearance()
        applyModeVisibility()
        deliverPendingHostTranscriptIfFresh()
        refreshVoiceStatus()
        reportPresence(isVisible: true)
        startPresenceTimer()
        maybeAutoStartDictationBar()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopPresenceTimer()
        reportPresence(isVisible: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateDockClearance()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        if prefs.autoCapitalization {
            layoutEngine.applyAutoCapitalization(contextBefore: textDocumentProxy.documentContextBeforeInput)
        }
        refreshSuggestions()
        rebuildKeyRows()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        Task { await coreMLActor.unload() }
    }

    private func reloadPreferences() {
        if let defaults = bridge.sharedDefaults {
            prefs = IOSKeyboardPreferences.load(from: defaults)
            appSettings = AppSettings.load(from: defaults)
        } else {
            prefs = IOSKeyboardPreferences()
            appSettings = AppSettings()
        }
        uiLanguage = AppUILanguage(rawValue: prefs.uiLanguageCode) ?? .system
    }

    private func persistPreferences() {
        guard let defaults = bridge.sharedDefaults else { return }
        prefs.save(to: defaults)
        appSettings.save(to: defaults)
    }

    private func reportPresence(isVisible: Bool) {
        guard hasFullAccess else {
            // Without Full Access the App Group container may be non-writable; fail softly.
            return
        }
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
                self?.reportPresence(isVisible: true)
            }
        }
    }

    private func stopPresenceTimer() {
        presenceTimer?.invalidate()
        presenceTimer = nil
    }

    // MARK: - Layout Setup

    private func setupLayout() {
        stackView.axis = .vertical
        stackView.spacing = 6
        stackView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            stackView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            stackView.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            stackView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
        ])

        let spacerConstraint = topSpacer.heightAnchor.constraint(equalToConstant: 0)
        spacerConstraint.isActive = true
        topSpacerHeightConstraint = spacerConstraint
        stackView.addArrangedSubview(topSpacer)

        let heightConstraint = view.heightAnchor.constraint(equalToConstant: 266)
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
        keyboardHeightConstraint = heightConstraint

        setupVoiceBar()
        setupFullAccessHintBar()
        setupStyleMenuBar()

        suggestionBar.axis = .horizontal
        suggestionBar.spacing = 6
        suggestionBar.distribution = .fillEqually
        suggestionBar.isHidden = true
        stackView.addArrangedSubview(suggestionBar)

        accentBar.axis = .horizontal
        accentBar.spacing = 4
        accentBar.distribution = .fillEqually
        accentBar.isHidden = true
        stackView.addArrangedSubview(accentBar)

        setupDictationBar()
        setupEmojiPanel()

        rowsStack.axis = .vertical
        rowsStack.spacing = 6
        rowsStack.distribution = .fillEqually
        stackView.addArrangedSubview(rowsStack)

        keyPopupLabel.isHidden = true
        keyPopupLabel.textAlignment = .center
        keyPopupLabel.font = .systemFont(ofSize: 24, weight: .semibold)
        keyPopupLabel.layer.cornerRadius = 10
        keyPopupLabel.clipsToBounds = true
        keyPopupLabel.layer.borderWidth = 0.5
        keyPopupLabel.layer.borderColor = UIColor.separator.cgColor
        view.addSubview(keyPopupLabel)
    }

    private func setupVoiceBar() {
        voiceBar.axis = .horizontal
        voiceBar.spacing = 8
        voiceBar.alignment = .center
        voiceBar.heightAnchor.constraint(equalToConstant: 36).isActive = true

        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12)
        dictateButton.configuration = cfg
        dictateButton.addTarget(self, action: #selector(hexKeyTouchDown(_:event:)), for: .touchDown)
        dictateButton.addTarget(self, action: #selector(hexKeyTouchDrag(_:event:)), for: .touchDragInside)
        dictateButton.addTarget(self, action: #selector(hexKeyTouchUp(_:event:)), for: .touchUpInside)
        dictateButton.addTarget(self, action: #selector(hexKeyTouchCancel), for: [.touchUpOutside, .touchCancel])

        styleChipButton.titleLabel?.font = .preferredFont(forTextStyle: .caption1)
        styleChipButton.addTarget(self, action: #selector(toggleStyleMenu), for: .touchUpInside)

        undoChipButton.setTitle(L10n.kbdUndoDictation(uiLanguage), for: .normal)
        undoChipButton.titleLabel?.font = .preferredFont(forTextStyle: .caption1)
        undoChipButton.isHidden = true
        undoChipButton.addTarget(self, action: #selector(handleUndoDictation), for: .touchUpInside)

        startingSpinner.hidesWhenStopped = true

        waveformStack.axis = .horizontal
        waveformStack.spacing = 3
        waveformStack.alignment = .center
        waveformStack.isHidden = true
        for _ in 0..<8 {
            let bar = UIView()
            bar.backgroundColor = .systemRed
            bar.layer.cornerRadius = 1.5
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.widthAnchor.constraint(equalToConstant: 3).isActive = true
            bar.heightAnchor.constraint(equalToConstant: 8).isActive = true
            waveformStack.addArrangedSubview(bar)
        }

        statusLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabel
        statusLabel.lineBreakMode = .byTruncatingMiddle

        voiceBar.addArrangedSubview(dictateButton)
        voiceBar.addArrangedSubview(startingSpinner)
        voiceBar.addArrangedSubview(waveformStack)
        voiceBar.addArrangedSubview(styleChipButton)
        voiceBar.addArrangedSubview(statusLabel)
        voiceBar.addArrangedSubview(UIView())
        voiceBar.addArrangedSubview(undoChipButton)
        stackView.addArrangedSubview(voiceBar)
    }

    private func setupFullAccessHintBar() {
        fullAccessHintBar.axis = .horizontal
        fullAccessHintBar.spacing = 8
        fullAccessHintBar.alignment = .center
        fullAccessHintBar.isHidden = true

        let msg = UILabel()
        msg.font = .preferredFont(forTextStyle: .caption2)
        msg.textColor = .secondaryLabel
        msg.numberOfLines = 2
        msg.text = L10n.kbdFullAccessBanner(uiLanguage)

        let openBtn = UIButton(type: .system)
        openBtn.setTitle(L10n.kbdOpenApp(uiLanguage), for: .normal)
        openBtn.titleLabel?.font = .preferredFont(forTextStyle: .caption1)
        openBtn.addTarget(self, action: #selector(handleOpenSetupTap), for: .touchUpInside)

        let dismissBtn = UIButton(type: .system)
        dismissBtn.setTitle("✕", for: .normal)
        dismissBtn.addTarget(self, action: #selector(dismissFullAccessBanner), for: .touchUpInside)

        fullAccessHintBar.addArrangedSubview(msg)
        fullAccessHintBar.addArrangedSubview(openBtn)
        fullAccessHintBar.addArrangedSubview(dismissBtn)
        stackView.addArrangedSubview(fullAccessHintBar)
    }

    private func setupStyleMenuBar() {
        styleMenuBar.axis = .horizontal
        styleMenuBar.spacing = 6
        styleMenuBar.distribution = .fillEqually
        styleMenuBar.isHidden = true
        stackView.addArrangedSubview(styleMenuBar)
        rebuildStyleMenuChips()
    }

    private func rebuildStyleMenuChips() {
        for sub in styleMenuBar.arrangedSubviews {
            styleMenuBar.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        for style in DictationStyle.allCases {
            let btn = UIButton(type: .system)
            btn.setTitle(L10n.styleName(style, uiLanguage), for: .normal)
            let isSelected = prefs.formatting.style == style
            btn.backgroundColor = isSelected ? UIColor.systemBlue.withAlphaComponent(0.22) : .tertiarySystemFill
            btn.layer.cornerRadius = 6
            btn.titleLabel?.font = .preferredFont(forTextStyle: .caption1)
            btn.tag = DictationStyle.allCases.firstIndex(of: style) ?? 0
            btn.addTarget(self, action: #selector(selectStyleFromMenu(_:)), for: .touchUpInside)
            styleMenuBar.addArrangedSubview(btn)
        }
        let openBtn = UIButton(type: .system)
        openBtn.setTitle(L10n.kbdOpenApp(uiLanguage), for: .normal)
        openBtn.backgroundColor = .tertiarySystemFill
        openBtn.layer.cornerRadius = 6
        openBtn.titleLabel?.font = .preferredFont(forTextStyle: .caption2)
        openBtn.addTarget(self, action: #selector(handleOpenHomeTap), for: .touchUpInside)
        styleMenuBar.addArrangedSubview(openBtn)
    }

    private func setupDictationBar() {
        dictationBarContainer.axis = .horizontal
        dictationBarContainer.spacing = 8
        dictationBarContainer.distribution = .fillEqually
        dictationBarContainer.isHidden = true

        let keys = ["🌐", L10n.kbdSpace(uiLanguage), "⌫", L10n.kbdReturn(uiLanguage, typeCode: textDocumentProxy.returnKeyType?.rawValue ?? 0)]
        for label in keys {
            let b = UIButton(type: .system)
            b.setTitle(label, for: .normal)
            b.backgroundColor = .secondarySystemFill
            b.layer.cornerRadius = 8
            b.heightAnchor.constraint(equalToConstant: 44).isActive = true
            b.addTarget(self, action: #selector(handleUtilityKeyTitle(_:)), for: .touchUpInside)
            dictationBarContainer.addArrangedSubview(b)
        }
        stackView.addArrangedSubview(dictationBarContainer)
    }

    private func setupEmojiPanel() {
        if let flow = emojiPanel.collectionViewLayout as? UICollectionViewFlowLayout {
            flow.itemSize = CGSize(width: 38, height: 38)
            flow.minimumInteritemSpacing = 6
            flow.minimumLineSpacing = 6
            flow.sectionInset = UIEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        }
        emojiPanel.backgroundColor = .clear
        emojiPanel.dataSource = self
        emojiPanel.delegate = self
        emojiPanel.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "EmojiCell")
        emojiPanel.heightAnchor.constraint(equalToConstant: 170).isActive = true
        emojiPanel.isHidden = true
        stackView.addArrangedSubview(emojiPanel)
    }

    private func applyModeVisibility() {
        let barMode = hasFullAccess && prefs.presentationMode == .dictationBar
        rowsStack.isHidden = barMode || showEmojiPanel
        emojiPanel.isHidden = !showEmojiPanel
        dictationBarContainer.isHidden = !barMode
        styleChipButton.setTitle(L10n.styleName(prefs.formatting.style, uiLanguage), for: .normal)
        updateKeyboardHeight()
    }

    private func updateKeyboardHeight() {
        let topClearance = topSpacerHeightConstraint?.constant ?? 0
        let barMode = hasFullAccess && prefs.presentationMode == .dictationBar
        let contentHeight: CGFloat
        if barMode {
            contentHeight = 112
        } else if showEmojiPanel {
            contentHeight = 266
        } else if prefs.showNumberRow && (layoutEngine.plane == .lettersLower || layoutEngine.plane == .lettersUpper || layoutEngine.plane == .capsLock) {
            contentHeight = 310
        } else {
            contentHeight = 266
        }
        keyboardHeightConstraint?.constant = contentHeight + topClearance
    }

    private func updateDockClearance() {
        let isPad = traitCollection.userInterfaceIdiom == .pad
        let isFloating = isPad && view.bounds.width < 520
        topSpacerHeightConstraint?.constant = KeyboardLayoutEngine.topClearancePoints(
            isPad: isPad,
            isFloating: isFloating
        )
        updateKeyboardHeight()
    }

    private func loadLexiconAsync() {
        // UIKit calls back on a background XPC queue; @Sendable prevents Swift 6 @MainActor
        // executor assertion (EXC_BREAKPOINT / SIGTRAP) before hopping onto MainActor.
        requestSupplementaryLexicon { @Sendable [weak self] lexicon in
            let words = lexicon.entries.map(\.userInput).filter { !$0.isEmpty }
            Task { @MainActor [weak self] in
                self?.lexiconWords = words
            }
        }
    }

    private func refreshSuggestions() {
        let prefix = KeyboardLayoutEngine.currentWordPrefix(in: textDocumentProxy.documentContextBeforeInput)
        let isFieldEmpty = (textDocumentProxy.documentContextBeforeInput ?? "").isEmpty
            && (textDocumentProxy.documentContextAfterInput ?? "").isEmpty

        let checkerLang = uiLanguage.resolvedIsPortuguese ? "pt_BR" : "en_US"
        currentSuggestions = KeyboardLayoutEngine.offlineSuggestions(
            prefix: prefix,
            checker: textChecker,
            lexiconEntries: lexiconWords,
            language: checkerLang
        )
        for sub in suggestionBar.arrangedSubviews {
            suggestionBar.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        if currentSuggestions.isEmpty && isFieldEmpty && hasFullAccess && UIPasteboard.general.hasStrings {
            suggestionBar.isHidden = false
            let pasteBtn = UIButton(type: .system)
            pasteBtn.setTitle(L10n.kbdPaste(uiLanguage), for: .normal)
            pasteBtn.backgroundColor = .tertiarySystemFill
            pasteBtn.layer.cornerRadius = 6
            pasteBtn.titleLabel?.font = .preferredFont(forTextStyle: .footnote)
            pasteBtn.addTarget(self, action: #selector(handlePasteTap), for: .touchUpInside)
            suggestionBar.addArrangedSubview(pasteBtn)
            return
        }

        suggestionBar.isHidden = currentSuggestions.isEmpty
        for word in currentSuggestions {
            let btn = UIButton(type: .system)
            btn.setTitle(word, for: .normal)
            btn.backgroundColor = .tertiarySystemFill
            btn.layer.cornerRadius = 6
            btn.titleLabel?.font = .preferredFont(forTextStyle: .footnote)
            btn.addTarget(self, action: #selector(handleSuggestionTap(_:)), for: .touchUpInside)
            suggestionBar.addArrangedSubview(btn)
        }
    }

    @objc private func handlePasteTap() {
        guard hasFullAccess, let text = UIPasteboard.general.string, !text.isEmpty else { return }
        textDocumentProxy.insertText(text)
        refreshSuggestions()
    }

    @objc private func handleSuggestionTap(_ sender: UIButton) {
        guard let replacement = sender.title(for: .normal) else { return }
        let prefix = KeyboardLayoutEngine.currentWordPrefix(in: textDocumentProxy.documentContextBeforeInput)
        for _ in 0..<prefix.count {
            textDocumentProxy.deleteBackward()
        }
        textDocumentProxy.insertText(replacement + " ")
        refreshSuggestions()
    }

    @objc private func handleUndoDictation() {
        guard lastInsertedTextLength > 0 else { return }
        for _ in 0..<lastInsertedTextLength {
            textDocumentProxy.deleteBackward()
        }
        lastInsertedTextLength = 0
        undoChipButton.isHidden = true
        refreshSuggestions()
    }

    private func refreshVoiceStatus() {
        let mem = MachMemoryTelemetry.sample()
        let memBadge = String(format: "%.0f/%.0fMB", mem.footprintMB, mem.limitMB)
        let palette = KeyboardThemePalette.palette(for: prefs.theme, traitCollection: traitCollection)

        if !hasFullAccess {
            statusLabel.text = L10n.kbdOfflineReady(uiLanguage)
            dictateButton.setTitle(L10n.dictateCTA(uiLanguage), for: .normal)
            dictateButton.configuration?.baseBackgroundColor = palette.accentBackground
            startingSpinner.stopAnimating()
            waveformStack.isHidden = true
        } else if isDictating {
            statusLabel.text = isStartingDictation
                ? L10n.startingStatus(uiLanguage)
                : "\(L10n.listeningStatus(uiLanguage)) · \(memBadge)"
            dictateButton.setTitle(L10n.done(uiLanguage), for: .normal)
            dictateButton.configuration?.baseBackgroundColor = .systemRed
            if isStartingDictation {
                startingSpinner.startAnimating()
                waveformStack.isHidden = true
            } else {
                startingSpinner.stopAnimating()
                waveformStack.isHidden = false
            }
        } else {
            let guardState = loadGuard.isCircuitOpen ? "ANE Guarded" : L10n.readyPill(uiLanguage)
            statusLabel.text = "\(guardState) · \(memBadge)"
            dictateButton.setTitle(L10n.dictateCTA(uiLanguage), for: .normal)
            dictateButton.configuration?.baseBackgroundColor = palette.accentBackground
            startingSpinner.stopAnimating()
            waveformStack.isHidden = true
        }
    }

    private func animateWaveform(chunk: [Float]) {
        guard !chunk.isEmpty else { return }
        let rms = sqrt(chunk.reduce(0) { $0 + $1 * $1 } / Float(chunk.count))
        let level = CGFloat(min(1.0, max(0.15, rms * 10.0)))
        for (i, bar) in waveformStack.arrangedSubviews.enumerated() {
            let scale = 6.0 + level * (12.0 + CGFloat((i % 3) * 4))
            for constraint in bar.constraints where constraint.firstAttribute == .height {
                constraint.constant = scale
            }
        }
    }

    // MARK: - Hex Key Gestures (Tap / 0.35s Push-to-Talk / Slide Menu)

    @objc private func hexKeyTouchDown(_ sender: UIButton, event: UIEvent) {
        hexKeyTouchDownPoint = event.allTouches?.first?.location(in: view)
        isPushToTalkActive = false
        hexKeyHoldTask?.cancel()

        guard hasFullAccess, !isDictating else { return }
        hexKeyHoldTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self, !self.isDictating else { return }
            self.isPushToTalkActive = true
            self.triggerHaptic()
            self.startInKeyboardDictation()
        }
    }

    @objc private func hexKeyTouchDrag(_ sender: UIButton, event: UIEvent) {
        guard let start = hexKeyTouchDownPoint,
              let cur = event.allTouches?.first?.location(in: view) else {
            return
        }
        let dist = hypot(cur.x - start.x, cur.y - start.y)
        if dist > 10.0 && !isDictating {
            hexKeyHoldTask?.cancel()
            hexKeyTouchDownPoint = nil
            if hasFullAccess && !showStyleMenu {
                showStyleMenu = true
                styleMenuBar.isHidden = false
                rebuildStyleMenuChips()
            } else if !hasFullAccess {
                showTemporaryFullAccessBanner()
            }
        }
    }

    @objc private func hexKeyTouchUp(_ sender: UIButton, event: UIEvent) {
        hexKeyHoldTask?.cancel()
        hexKeyTouchDownPoint = nil
        if isPushToTalkActive {
            isPushToTalkActive = false
            if isDictating { stopInKeyboardDictation() }
            return
        }
        handleDictateTap()
    }

    @objc private func hexKeyTouchCancel() {
        hexKeyHoldTask?.cancel()
        hexKeyTouchDownPoint = nil
        isPushToTalkActive = false
    }

    private func handleDictateTap() {
        guard hasFullAccess else {
            showTemporaryFullAccessBanner()
            return
        }
        if isDictating {
            stopInKeyboardDictation()
        } else {
            startInKeyboardDictation()
        }
    }

    private func showTemporaryFullAccessBanner() {
        fullAccessHintBar.isHidden = false
        fullAccessBannerDismissTask?.cancel()
        fullAccessBannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.fullAccessHintBar.isHidden = true
        }
    }

    @objc private func dismissFullAccessBanner() {
        fullAccessBannerDismissTask?.cancel()
        fullAccessHintBar.isHidden = true
    }

    @objc private func handleOpenSetupTap() {
        openContainingApp(request: .setup)
    }

    @objc private func handleOpenHomeTap() {
        openContainingApp(request: .home)
    }

    @objc private func toggleStyleMenu() {
        guard hasFullAccess else {
            showTemporaryFullAccessBanner()
            return
        }
        showStyleMenu.toggle()
        styleMenuBar.isHidden = !showStyleMenu
        if showStyleMenu {
            rebuildStyleMenuChips()
        }
    }

    @objc private func selectStyleFromMenu(_ sender: UIButton) {
        let idx = sender.tag
        guard DictationStyle.allCases.indices.contains(idx) else { return }
        prefs.formatting.style = DictationStyle.allCases[idx]
        persistPreferences()
        styleChipButton.setTitle(L10n.styleName(prefs.formatting.style, uiLanguage), for: .normal)
        showStyleMenu = false
        styleMenuBar.isHidden = true
    }

    private func maybeAutoStartDictationBar() {
        guard hasFullAccess,
              prefs.presentationMode == .dictationBar,
              !isDictating,
              prefs.autoStart == .always else {
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, !self.isDictating, self.prefs.presentationMode == .dictationBar else { return }
            self.startInKeyboardDictation()
        }
    }

    // MARK: - Recording & Transcription Routing

    private func startInKeyboardDictation() {
        triggerHaptic()
        undoChipButton.isHidden = true

        // 1. Warm session active in host app -> capture inside SussurroIOS (bundled CohereMetal 485 MB) with zero app switch!
        let now = Date().timeIntervalSince1970
        if let snap = bridge.readSnapshot(), let warmUntil = snap.warmUntil, warmUntil > now {
            let jobID = UUID().uuidString
            activeJobID = jobID
            isWarmRemoteActive = true
            isDictating = true
            isStartingDictation = false
            bridge.writeCommand(KeyboardCommand(
                kind: .start,
                jobID: jobID,
                language: appSettings.language,
                mode: appSettings.transcriptMode
            ))
            bridge.postDarwinNotification(KeyboardBridgeStore.commandIssuedNotification)
            refreshVoiceStatus()
            return
        }

        // 2. Standalone in-keyboard dictation (WebKit capture + ANE / Companion / AppleSpeech)
        let mem = MachMemoryTelemetry.sample()
        guard mem.availableBytes >= 32 * 1024 * 1024 else {
            statusLabel.text = L10n.kbdLowMemory(uiLanguage)
            return
        }
        if captureTransport == nil {
            captureTransport = WebKitKeyboardCapture()
        }
        guard let transport = captureTransport, transport.isAvailable else {
            handleAppHopTap()
            return
        }

        let jobID = UUID().uuidString
        activeJobID = jobID
        isWarmRemoteActive = false
        capturedSamples.removeAll(keepingCapacity: true)
        isDictating = true
        isStartingDictation = true
        refreshVoiceStatus()

        transport.startCapture(
            onSamples: { [weak self] chunk in
                guard let self, self.isDictating else { return }
                if self.isStartingDictation {
                    self.isStartingDictation = false
                    self.refreshVoiceStatus()
                }
                self.animateWaveform(chunk: chunk)
                self.capturedSamples.append(contentsOf: chunk)
                if let jobID = self.activeJobID {
                    try? self.wal.append(samples: chunk, jobID: jobID)
                }
            },
            onFailure: { [weak self] reason in
                guard let self else { return }
                self.isDictating = false
                self.isStartingDictation = false
                self.statusLabel.text = "\(reason)"
                self.refreshVoiceStatus()
            }
        )
    }

    private func handleAppHopTap() {
        let jobID = UUID().uuidString
        let req = KeyboardLaunchRequest.startRecording(
            jobID: jobID,
            requestedAt: Date().timeIntervalSince1970,
            language: appSettings.language
        )
        openContainingApp(request: req)
    }

    private func stopInKeyboardDictation() {
        if isWarmRemoteActive {
            let jobID = activeJobID ?? UUID().uuidString
            isWarmRemoteActive = false
            isDictating = false
            isStartingDictation = false
            bridge.writeCommand(KeyboardCommand(
                kind: .stop,
                jobID: jobID,
                language: appSettings.language,
                mode: appSettings.transcriptMode
            ))
            bridge.postDarwinNotification(KeyboardBridgeStore.commandIssuedNotification)
            statusLabel.text = L10n.transcribingPill(uiLanguage)
            waitForWarmTranscript(jobID: jobID)
            return
        }

        captureTransport?.stopCapture()
        isDictating = false
        isStartingDictation = false
        let samples = capturedSamples
        let jobID = activeJobID
        capturedSamples.removeAll(keepingCapacity: false)
        activeJobID = nil
        refreshVoiceStatus()

        guard !samples.isEmpty else {
            if let jobID { wal.discard(jobID: jobID) }
            statusLabel.text = L10n.noSpeechCaptured(uiLanguage)
            return
        }

        statusLabel.text = L10n.transcribingPill(uiLanguage)
        Task { [weak self] in
            guard let self else { return }
            self.reloadPreferences()
            do {
                let result: TranscriptionResult
                if let paired = CompanionKeychainStore().load(),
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

                let replaced = ReplacementDictionary.apply(result.text, rules: self.appSettings.replacementRules)
                let styled = DictationStyleFormatter.format(
                    replaced,
                    options: self.prefs.formatting,
                    language: self.appSettings.language
                )
                let text = styled.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    var entries = await self.historyStore.loadEntries()
                    let entry = HistoryEntry(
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
                    entries.insert(entry, at: 0)
                    try await self.historyStore.saveEntries(entries, maxEntries: 200)
                    if let jobID { self.wal.discard(jobID: jobID) }
                    let inserted = text + " "
                    self.textDocumentProxy.insertText(inserted)
                    self.lastInsertedTextLength = inserted.count
                    self.undoChipButton.isHidden = false
                    self.successfulDictations += 1
                    self.reportPresence(isVisible: true)
                } else if let jobID {
                    self.wal.discard(jobID: jobID)
                }
                self.refreshVoiceStatus()
            } catch {
                self.statusLabel.text = error.localizedDescription
            }
        }
    }

    private func waitForWarmTranscript(jobID: String) {
        warmWaitTask?.cancel()
        warmWaitTask = Task { @MainActor [weak self] in
            for _ in 0..<80 {
                guard let self, !Task.isCancelled else { return }
                if let snap = self.bridge.readSnapshot(),
                   snap.jobID == jobID,
                   snap.state == .ready,
                   let text = snap.transcript,
                   !text.isEmpty,
                   snap.jobID != self.lastInsertedSnapshotID {
                    self.lastInsertedSnapshotID = jobID
                    let inserted = text + " "
                    self.textDocumentProxy.insertText(inserted)
                    self.lastInsertedTextLength = inserted.count
                    self.undoChipButton.isHidden = false
                    self.successfulDictations += 1
                    self.refreshVoiceStatus()
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            self?.refreshVoiceStatus()
        }
    }

    private func transcribeOnDeviceInKeyboard(samples: [Float], settings: AppSettings) async throws -> TranscriptionResult {
        if !loadGuard.isCircuitOpen,
           CohereCoreMLModelStore.isKeyboardEligible(),
           CohereCoreMLModelStore.installed() != nil {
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
                return res
            } catch {
                loadGuard.endAttempt(succeeded: false)
                throw error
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
              snapshot.jobID != lastInsertedSnapshotID else {
            return
        }
        lastInsertedSnapshotID = snapshot.jobID
        let inserted = text + " "
        textDocumentProxy.insertText(inserted)
        lastInsertedTextLength = inserted.count
        undoChipButton.isHidden = false
    }

    private func openContainingApp(request: KeyboardLaunchRequest) {
        let url = request.url()
        var responder: UIResponder? = self
        while let current = responder {
            if let app = current as? UIApplication {
                app.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }

    // MARK: - Keyboard Planes, Theme, Popups, Haptics, Accents & Gestures

    private func triggerHaptic() {
        guard hasFullAccess else { return }
        let style: UIImpactFeedbackGenerator.FeedbackStyle? = switch prefs.hapticStrength {
        case .off: nil
        case .light: .light
        case .medium: .medium
        case .strong: .heavy
        }
        if let style {
            UIImpactFeedbackGenerator(style: style).impactOccurred()
        }
    }

    private func rebuildKeyRows() {
        for sub in rowsStack.arrangedSubviews {
            rowsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let palette = KeyboardThemePalette.palette(for: prefs.theme, traitCollection: traitCollection)
        let rows = layoutEngine.rowsForCurrentPlane(
            includeNumberRow: prefs.showNumberRow,
            includeEmojiKey: prefs.showEmojiKey
        )

        for row in rows {
            let rowView = UIStackView()
            rowView.axis = .horizontal
            rowView.spacing = 5
            rowView.distribution = .fillProportionally
            rowView.heightAnchor.constraint(equalToConstant: 44).isActive = true
            for rawLabel in row {
                let isSpecial = ["⇧", "⇪", "123", "#+=", "ABC", "🌐", "😀", "⌫", "space", "return"].contains(rawLabel)
                let button = UIButton(type: .system)
                let displayTitle: String
                switch rawLabel {
                case "space":
                    displayTitle = L10n.kbdSpace(uiLanguage)
                case "return":
                    displayTitle = L10n.kbdReturn(uiLanguage, typeCode: textDocumentProxy.returnKeyType?.rawValue ?? 0)
                default:
                    displayTitle = rawLabel
                }

                button.setTitle(displayTitle, for: .normal)
                button.setTitleColor(palette.keyText, for: .normal)
                button.backgroundColor = isSpecial ? palette.specialKeyBackground : palette.keyBackground
                button.layer.cornerRadius = 7
                button.titleLabel?.font = .systemFont(ofSize: isSpecial ? 15 : 18, weight: .regular)
                button.accessibilityIdentifier = rawLabel
                button.accessibilityLabel = displayTitle
                button.addTarget(self, action: #selector(handleKeyTouchDown(_:)), for: .touchDown)
                button.addTarget(self, action: #selector(handleKeyTap(_:)), for: .touchUpInside)
                button.addTarget(self, action: #selector(hideKeyPopup), for: [.touchUpOutside, .touchCancel])

                if KeyboardLayoutEngine.accentVariants[rawLabel] != nil {
                    let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleAccentLongPress(_:)))
                    lp.minimumPressDuration = 0.32
                    button.addGestureRecognizer(lp)
                }
                if rawLabel == "space" {
                    let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSpaceTrackpad(_:)))
                    button.addGestureRecognizer(pan)
                }
                if rawLabel == "⌫" {
                    let swipe = UISwipeGestureRecognizer(target: self, action: #selector(handleBackspaceWordSwipe))
                    swipe.direction = .left
                    button.addGestureRecognizer(swipe)
                }
                rowView.addArrangedSubview(button)
            }
            rowsStack.addArrangedSubview(rowView)
        }
    }

    @objc private func handleKeyTouchDown(_ sender: UIButton) {
        triggerHaptic()
        guard prefs.keyPopups,
              let raw = sender.accessibilityIdentifier,
              raw.count == 1,
              !["🌐", "😀", "⌫", "⇧", "⇪"].contains(raw) else {
            return
        }
        let palette = KeyboardThemePalette.palette(for: prefs.theme, traitCollection: traitCollection)
        keyPopupLabel.text = raw
        keyPopupLabel.backgroundColor = palette.keyBackground
        keyPopupLabel.textColor = palette.keyText
        let frame = sender.convert(sender.bounds, to: view)
        keyPopupLabel.frame = CGRect(x: frame.midX - 24, y: max(2, frame.minY - 48), width: 48, height: 44)
        keyPopupLabel.isHidden = false
    }

    @objc private func hideKeyPopup() {
        keyPopupLabel.isHidden = true
    }

    @objc private func handleAccentLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              let btn = gesture.view as? UIButton,
              let key = btn.accessibilityIdentifier,
              let variants = KeyboardLayoutEngine.accentVariants[key] else {
            return
        }
        hideKeyPopup()
        showAccentBar(variants)
    }

    private func showAccentBar(_ variants: [String]) {
        activeAccentChoices = variants
        for sub in accentBar.arrangedSubviews {
            accentBar.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        accentBar.isHidden = variants.isEmpty
        for ch in variants {
            let b = UIButton(type: .system)
            b.setTitle(ch, for: .normal)
            b.backgroundColor = .tertiarySystemBackground
            b.layer.cornerRadius = 6
            b.addTarget(self, action: #selector(handleAccentPick(_:)), for: .touchUpInside)
            accentBar.addArrangedSubview(b)
        }
    }

    @objc private func handleAccentPick(_ sender: UIButton) {
        guard let ch = sender.title(for: .normal) else { return }
        textDocumentProxy.insertText(ch)
        lastInsertedTextLength = 0
        undoChipButton.isHidden = true
        layoutEngine.didTypeCharacter()
        showAccentBar([])
        rebuildKeyRows()
        refreshSuggestions()
    }

    @objc private func handleSpaceTrackpad(_ gesture: UIPanGestureRecognizer) {
        let deltaX = gesture.translation(in: gesture.view).x
        gesture.setTranslation(.zero, in: gesture.view)
        spaceTrackpadAccumulatedX += deltaX
        let step: CGFloat = 10.0
        while spaceTrackpadAccumulatedX >= step {
            textDocumentProxy.adjustTextPosition(byCharacterOffset: 1)
            spaceTrackpadAccumulatedX -= step
        }
        while spaceTrackpadAccumulatedX <= -step {
            textDocumentProxy.adjustTextPosition(byCharacterOffset: -1)
            spaceTrackpadAccumulatedX += step
        }
        if gesture.state == .ended || gesture.state == .cancelled {
            spaceTrackpadAccumulatedX = 0
        }
    }

    @objc private func handleBackspaceWordSwipe() {
        let word = KeyboardLayoutEngine.currentWordPrefix(in: textDocumentProxy.documentContextBeforeInput)
        let count = max(1, word.count)
        for _ in 0..<count {
            textDocumentProxy.deleteBackward()
        }
        lastInsertedTextLength = 0
        undoChipButton.isHidden = true
        refreshSuggestions()
    }

    @objc private func handleUtilityKeyTitle(_ sender: UIButton) {
        guard let title = sender.title(for: .normal) else { return }
        if title == "🌐" {
            advanceToNextInputMode()
        } else if title == "⌫" {
            textDocumentProxy.deleteBackward()
        } else if title == L10n.kbdSpace(uiLanguage) {
            textDocumentProxy.insertText(" ")
        } else {
            textDocumentProxy.insertText("\n")
        }
    }

    @objc private func handleKeyTap(_ sender: UIButton) {
        hideKeyPopup()
        let key = sender.accessibilityIdentifier ?? sender.title(for: .normal) ?? ""
        showAccentBar([])
        switch key {
        case "⇧", "⇪":
            layoutEngine.toggleShift()
            rebuildKeyRows()
        case "123":
            layoutEngine.plane = .numbers
            rebuildKeyRows()
        case "#+=":
            layoutEngine.plane = .symbols
            rebuildKeyRows()
        case "ABC":
            layoutEngine.plane = .lettersLower
            rebuildKeyRows()
        case "🌐":
            advanceToNextInputMode()
        case "😀":
            showEmojiPanel.toggle()
            applyModeVisibility()
        case "⌫":
            textDocumentProxy.deleteBackward()
            lastInsertedTextLength = 0
            undoChipButton.isHidden = true
            refreshSuggestions()
        case "space":
            if layoutEngine.handleSpaceTap(contextBefore: textDocumentProxy.documentContextBeforeInput) {
                textDocumentProxy.deleteBackward()
                textDocumentProxy.insertText(". ")
                if prefs.autoCapitalization {
                    layoutEngine.applyAutoCapitalization(contextBefore: textDocumentProxy.documentContextBeforeInput)
                }
                rebuildKeyRows()
            } else {
                textDocumentProxy.insertText(" ")
            }
            lastInsertedTextLength = 0
            undoChipButton.isHidden = true
            refreshSuggestions()
        case "return":
            textDocumentProxy.insertText("\n")
            if prefs.autoCapitalization {
                layoutEngine.applyAutoCapitalization(contextBefore: textDocumentProxy.documentContextBeforeInput)
            }
            rebuildKeyRows()
            lastInsertedTextLength = 0
            undoChipButton.isHidden = true
            refreshSuggestions()
        default:
            textDocumentProxy.insertText(key)
            layoutEngine.didTypeCharacter()
            lastInsertedTextLength = 0
            undoChipButton.isHidden = true
            rebuildKeyRows()
            refreshSuggestions()
        }
    }
}

extension KeyboardViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    private var combinedEmojis: [String] {
        let recents = prefs.recentEmojis.filter { !KeyboardLayoutEngine.emojiItems.contains($0) }
        return recents + KeyboardLayoutEngine.emojiItems
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        combinedEmojis.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "EmojiCell", for: indexPath)
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        let label = UILabel(frame: cell.contentView.bounds)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 26)
        label.text = combinedEmojis[indexPath.item]
        cell.contentView.addSubview(label)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let emoji = combinedEmojis[indexPath.item]
        textDocumentProxy.insertText(emoji)
        prefs.recentEmojis.removeAll { $0 == emoji }
        prefs.recentEmojis.insert(emoji, at: 0)
        if prefs.recentEmojis.count > 12 {
            prefs.recentEmojis = Array(prefs.recentEmojis.prefix(12))
        }
        persistPreferences()
        showEmojiPanel = false
        applyModeVisibility()
    }
}

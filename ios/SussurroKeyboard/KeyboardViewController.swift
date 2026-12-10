import Foundation
import SussurroCore
import UIKit

/// App Review 4.4.1 daily-driver custom keyboard:
/// - Full QWERTY, Shift/Caps Lock, Numbers/Symbols, Portuguese & European diacritic popups,
///   spacebar trackpad cursor drag, backspace word swipe, iPadOS 44pt docked clearance,
///   and offline `UITextChecker` + `UILexicon` suggestions working completely with Full Access OFF.
/// - With Full Access ON, routes voice dictation across Companion -> CohereCoreML (ANE) -> Apple Speech
///   with AudioCaptureWAL (`ZeroVanishingAudio`) and `HistoryStore` persistence before insertion (`ZeroVanishingText`).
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

    private var isDictating = false
    private var activeJobID: String?
    private var capturedSamples: [Float] = []
    private var lastInsertedSnapshotID: String?
    private var lexiconWords: [String] = []
    private var currentSuggestions: [String] = []
    private var activeAccentChoices: [String] = []
    private var spaceTrackpadAccumulatedX: CGFloat = 0

    private let stackView = UIStackView()
    private var topSpacerHeightConstraint: NSLayoutConstraint?
    private let topSpacer = UIView()
    private let voiceBar = UIStackView()
    private let suggestionBar = UIStackView()
    private let accentBar = UIStackView()
    private let dictateButton = UIButton(type: .system)
    private let appHopButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private let rowsStack = UIStackView()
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
        setupLayout()
        rebuildKeyRows()
        refreshVoiceStatus()
        loadLexiconAsync()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateDockClearance()
        deliverPendingHostTranscriptIfFresh()
        refreshVoiceStatus()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateDockClearance()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        layoutEngine.applyAutoCapitalization(contextBefore: textDocumentProxy.documentContextBeforeInput)
        refreshSuggestions()
        rebuildKeyRows()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        Task { await coreMLActor.unload() }
    }

    private func setupLayout() {
        stackView.axis = .vertical
        stackView.spacing = 5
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

        voiceBar.axis = .horizontal
        voiceBar.spacing = 8
        voiceBar.alignment = .center

        dictateButton.setTitle("Dictate", for: .normal)
        dictateButton.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
        dictateButton.addTarget(self, action: #selector(handleDictateTap), for: .touchUpInside)

        appHopButton.setTitle("Open App", for: .normal)
        appHopButton.titleLabel?.font = .preferredFont(forTextStyle: .caption1)
        appHopButton.addTarget(self, action: #selector(handleAppHopTap), for: .touchUpInside)

        statusLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabel
        statusLabel.lineBreakMode = .byTruncatingMiddle

        voiceBar.addArrangedSubview(dictateButton)
        voiceBar.addArrangedSubview(statusLabel)
        voiceBar.addArrangedSubview(UIView())
        voiceBar.addArrangedSubview(appHopButton)
        stackView.addArrangedSubview(voiceBar)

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

        rowsStack.axis = .vertical
        rowsStack.spacing = 6
        rowsStack.distribution = .fillEqually
        stackView.addArrangedSubview(rowsStack)
    }

    private func updateDockClearance() {
        let isPad = traitCollection.userInterfaceIdiom == .pad
        let isFloating = isPad && view.bounds.width < 520
        topSpacerHeightConstraint?.constant = KeyboardLayoutEngine.topClearancePoints(
            isPad: isPad,
            isFloating: isFloating
        )
    }

    private func loadLexiconAsync() {
        requestSupplementaryLexicon { [weak self] lexicon in
            let words = lexicon.entries.map(\.userInput).filter { !$0.isEmpty }
            Task { @MainActor [weak self] in
                self?.lexiconWords = words
            }
        }
    }

    private func refreshSuggestions() {
        let prefix = KeyboardLayoutEngine.currentWordPrefix(in: textDocumentProxy.documentContextBeforeInput)
        currentSuggestions = KeyboardLayoutEngine.offlineSuggestions(
            prefix: prefix,
            checker: textChecker,
            lexiconEntries: lexiconWords
        )
        for sub in suggestionBar.arrangedSubviews {
            suggestionBar.removeArrangedSubview(sub)
            sub.removeFromSuperview()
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

    @objc private func handleSuggestionTap(_ sender: UIButton) {
        guard let replacement = sender.title(for: .normal) else { return }
        let prefix = KeyboardLayoutEngine.currentWordPrefix(in: textDocumentProxy.documentContextBeforeInput)
        for _ in 0..<prefix.count {
            textDocumentProxy.deleteBackward()
        }
        textDocumentProxy.insertText(replacement + " ")
        refreshSuggestions()
    }

    private func refreshVoiceStatus() {
        let mem = MachMemoryTelemetry.sample()
        let memBadge = String(format: "%.0f/%.0fMB", mem.footprintMB, mem.limitMB)
        if !hasFullAccess {
            statusLabel.text = "Offline QWERTY · Allow Full Access for voice"
            dictateButton.setTitle("Voice", for: .normal)
        } else if isDictating {
            statusLabel.text = "Listening · \(memBadge)"
            dictateButton.setTitle("Stop", for: .normal)
        } else {
            let guardState = loadGuard.isCircuitOpen ? "ANE Guarded" : "Ready"
            statusLabel.text = "\(guardState) · \(memBadge)"
            dictateButton.setTitle("Dictate", for: .normal)
        }
    }

    @objc private func handleDictateTap() {
        guard hasFullAccess else {
            openContainingApp(request: .setup)
            return
        }
        if isDictating {
            stopInKeyboardDictation()
        } else {
            startInKeyboardDictation()
        }
    }

    @objc private func handleAppHopTap() {
        let jobID = UUID().uuidString
        let req = KeyboardLaunchRequest.startRecording(jobID: jobID, requestedAt: Date().timeIntervalSince1970, language: .pt)
        openContainingApp(request: req)
    }

    private func startInKeyboardDictation() {
        let mem = MachMemoryTelemetry.sample()
        guard mem.availableBytes >= 32 * 1024 * 1024 else {
            statusLabel.text = "Low RAM — tap Open App"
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
        capturedSamples.removeAll(keepingCapacity: true)
        isDictating = true
        refreshVoiceStatus()

        transport.startCapture(
            onSamples: { [weak self] chunk in
                guard let self, self.isDictating else { return }
                self.capturedSamples.append(contentsOf: chunk)
                if let jobID = self.activeJobID {
                    try? self.wal.append(samples: chunk, jobID: jobID)
                }
            },
            onFailure: { [weak self] reason in
                guard let self else { return }
                self.isDictating = false
                self.statusLabel.text = "Mic blocked (\(reason))"
                self.refreshVoiceStatus()
            }
        )
    }

    private func stopInKeyboardDictation() {
        captureTransport?.stopCapture()
        isDictating = false
        let samples = capturedSamples
        let jobID = activeJobID
        capturedSamples.removeAll(keepingCapacity: false)
        activeJobID = nil
        refreshVoiceStatus()

        guard !samples.isEmpty else {
            if let jobID { wal.discard(jobID: jobID) }
            statusLabel.text = "No audio captured"
            return
        }

        statusLabel.text = "Transcribing…"
        Task { [weak self] in
            guard let self else { return }
            let settings = AppSettings.load(from: self.bridge.sharedDefaults ?? .standard)
            do {
                let result: TranscriptionResult
                if let paired = CompanionKeychainStore().load() {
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

                let replaced = ReplacementDictionary.apply(result.text, rules: settings.replacementRules)
                let text = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    // Hard Invariant #3 (Zero-Vanishing-Text): persist BEFORE inserting, then discard WAL.
                    var entries = await self.historyStore.loadEntries()
                    let entry = HistoryEntry(
                        rawText: result.text,
                        finalText: text,
                        language: settings.language,
                        mode: settings.transcriptMode,
                        polishMode: .off,
                        quantization: .int8,
                        sourceName: "Keyboard Mic",
                        words: result.words,
                        timing: result.timing
                    )
                    entries.insert(entry, at: 0)
                    try await self.historyStore.saveEntries(entries, maxEntries: 200)
                    if let jobID { self.wal.discard(jobID: jobID) }
                    self.textDocumentProxy.insertText(text + " ")
                } else if let jobID {
                    self.wal.discard(jobID: jobID)
                }
                self.refreshVoiceStatus()
            } catch {
                self.statusLabel.text = "Failed: \(error.localizedDescription)"
            }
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
        textDocumentProxy.insertText(text)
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

    // MARK: - Keyboard Planes, Accents & Gestures

    private func rebuildKeyRows() {
        for sub in rowsStack.arrangedSubviews {
            rowsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        for row in layoutEngine.rowsForCurrentPlane() {
            let rowView = UIStackView()
            rowView.axis = .horizontal
            rowView.spacing = 4
            rowView.distribution = .fillProportionally
            for label in row {
                let button = UIButton(type: .system)
                button.setTitle(label, for: .normal)
                button.backgroundColor = .secondarySystemBackground
                button.layer.cornerRadius = 6
                button.titleLabel?.font = .systemFont(ofSize: 17, weight: .regular)
                button.accessibilityLabel = label
                button.addTarget(self, action: #selector(handleKeyTap(_:)), for: .touchUpInside)

                if KeyboardLayoutEngine.accentVariants[label] != nil {
                    let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleAccentLongPress(_:)))
                    lp.minimumPressDuration = 0.32
                    button.addGestureRecognizer(lp)
                }
                if label == "space" {
                    let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSpaceTrackpad(_:)))
                    button.addGestureRecognizer(pan)
                }
                if label == "⌫" {
                    let swipe = UISwipeGestureRecognizer(target: self, action: #selector(handleBackspaceWordSwipe))
                    swipe.direction = .left
                    button.addGestureRecognizer(swipe)
                }
                rowView.addArrangedSubview(button)
            }
            rowsStack.addArrangedSubview(rowView)
        }
    }

    @objc private func handleAccentLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              let btn = gesture.view as? UIButton,
              let key = btn.title(for: .normal),
              let variants = KeyboardLayoutEngine.accentVariants[key] else {
            return
        }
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
        refreshSuggestions()
    }

    @objc private func handleKeyTap(_ sender: UIButton) {
        guard let title = sender.title(for: .normal) else { return }
        showAccentBar([])
        switch title {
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
        case "⌫":
            textDocumentProxy.deleteBackward()
            refreshSuggestions()
        case "space":
            if layoutEngine.handleSpaceTap(contextBefore: textDocumentProxy.documentContextBeforeInput) {
                textDocumentProxy.deleteBackward()
                textDocumentProxy.insertText(". ")
                layoutEngine.applyAutoCapitalization(contextBefore: textDocumentProxy.documentContextBeforeInput)
                rebuildKeyRows()
            } else {
                textDocumentProxy.insertText(" ")
            }
            refreshSuggestions()
        case "return":
            textDocumentProxy.insertText("\n")
            layoutEngine.applyAutoCapitalization(contextBefore: textDocumentProxy.documentContextBeforeInput)
            rebuildKeyRows()
            refreshSuggestions()
        default:
            textDocumentProxy.insertText(title)
            layoutEngine.didTypeCharacter()
            rebuildKeyRows()
            refreshSuggestions()
        }
    }
}

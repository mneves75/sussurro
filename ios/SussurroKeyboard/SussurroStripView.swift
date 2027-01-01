import SussurroCore
import UIKit

@MainActor
protocol SussurroStripViewDelegate: AnyObject {
    func strip(_ strip: SussurroStripView, didSelect suggestion: KeyboardSuggestion)
    func strip(_ strip: SussurroStripView, didRequestLearn word: String)
    func strip(_ strip: SussurroStripView, didTapChipAction chip: SussurroStripView.Chip)
    func strip(_ strip: SussurroStripView, didDismissChip chip: SussurroStripView.Chip)
    func stripCancelDictation(_ strip: SussurroStripView)
    func stripVoiceKeyTouchDown(_ strip: SussurroStripView)
    func stripVoiceKeyHoldFired(_ strip: SussurroStripView)
    func stripVoiceKeyReleased(_ strip: SussurroStripView, afterHold: Bool)
    func stripVoiceKeySlideUp(_ strip: SussurroStripView)
    func strip(_ strip: SussurroStripView, voiceKeyDragMovedToWindowPoint point: CGPoint)
    func strip(_ strip: SussurroStripView, voiceKeyDragEndedAtWindowPoint point: CGPoint)
    func stripVoiceKeyCancelled(_ strip: SussurroStripView)
}

/// The 44pt strip shares space between voice status, predictions and transient actions.
/// The trailing voice key keeps the same hit target throughout a gesture.
final class SussurroStripView: UIView {
    enum Chip: Equatable {
        case undoDictation
        case paste
        case fullAccessHint
        case lockdownHint
        case fieldChanged
        case copyReply
        case message
        case aiPrompt
    }

    weak var delegate: SussurroStripViewDelegate?

    private let slots: [StripSlotControl] = (0..<3).map { _ in StripSlotControl() }
    private let dividers: [UIView] = (0..<2).map { _ in UIView() }
    private let autocorrectPill = UIView()
    private let chipContainer = UIView()
    private let chipCapsule = UIView()
    private let chipLabel = UILabel()
    private let chipActionButton = UIButton(type: .system)
    private let chipDismissButton = UIButton(type: .system)
    private let historyButton = UIButton(type: .system)
    private let voiceStatus = SussurroVoiceStatusView()
    private let voiceKey = SussurroVoiceKeyView()
    private var slotSuggestions: [KeyboardSuggestion?] = [nil, nil, nil]
    private(set) var activeChip: Chip?
    private var chipHideTask: Task<Void, Never>?

    var voiceLayout: KeyboardVoiceLayout {
        KeyboardVoiceLayout(
            size: bounds.size, capturing: voiceStatus.status.capturing,
            titleWidth: voiceStatus.titleWidth, showsHistory: !historyButton.isHidden
        )
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false

        addSubview(voiceStatus)
        voiceStatus.onCancel = { [weak self] in
            guard let self else { return }
            // A second finger can cancel while push-to-talk is still held.
            voiceKey.cancelPendingTouch()
            delegate?.stripCancelDictation(self)
        }
        autocorrectPill.isUserInteractionEnabled = false
        autocorrectPill.layer.cornerCurve = .continuous
        autocorrectPill.isHidden = true
        addSubview(autocorrectPill)

        for (index, slot) in slots.enumerated() {
            slot.tag = index
            slot.addTarget(self, action: #selector(slotTapped(_:)), for: .touchUpInside)
            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(slotLongPressed(_:)))
            longPress.minimumPressDuration = 0.45
            slot.addGestureRecognizer(longPress)
            addSubview(slot)
        }
        for divider in dividers {
            divider.isUserInteractionEnabled = false
            addSubview(divider)
        }

        historyButton.setImage(UIImage(systemName: "clock.arrow.circlepath"), for: .normal)
        historyButton.showsMenuAsPrimaryAction = true
        historyButton.isHidden = true
        addSubview(historyButton)
        setupChip()
        addSubview(voiceKey)
        wireVoiceKey()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            cancelPendingWork()
        }
    }

    func cancelPendingWork() {
        if chipHideTask != nil { hideChip() }
        voiceKey.cancelPendingTouch()
        voiceStatus.stopTimer()
    }

    func setHistoryMenu(_ menu: UIMenu?, title: String) {
        historyButton.menu = menu
        historyButton.accessibilityLabel = title
        refreshHighlight()
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let layout = voiceLayout
        voiceStatus.frame = bounds
        voiceStatus.arrange(layout)
        voiceKey.frame = layout.action
        let historyWidth: CGFloat = historyButton.isHidden ? 0 : 44
        let showingSuggestions = slotSuggestions.contains { $0 != nil }
        let historyEdge = showingSuggestions ? layout.action.minX : layout.middle.maxX
        historyButton.frame = CGRect(x: historyEdge - historyWidth, y: 0, width: historyWidth, height: bounds.height)
        let area = CGRect(x: 0, y: 0, width: max(0, layout.action.minX - historyWidth), height: bounds.height)
        let inlinePaste = activeChip == .paste && layout.middle.width >= 128
        chipContainer.frame = inlinePaste ? layout.middle : area
        voiceStatus.isHidden = !voiceStatus.status.occupiesStrip && !inlinePaste &&
            (activeChip != nil || showingSuggestions)
        // Keep slot identities stable for taps and VoiceOver. Empty slots need no space.
        let count = slotSuggestions.compactMap { $0 }.count
        let paired = count == 2 && slotSuggestions[1] != nil
        let share: CGFloat = paired ? 0.44 : 1 / CGFloat(max(count, 1))
        var x = area.minX
        for (index, slot) in slots.enumerated() {
            let fraction = paired && index == 1 ? 1 - share : share
            let width = slotSuggestions[index] == nil ? 0 : area.width * fraction
            slot.frame = CGRect(x: x, y: 0, width: width, height: area.height)
            x += width
        }
        let hairline = 1 / max(1, traitCollection.displayScale)
        for (index, divider) in dividers.enumerated() {
            let x = slots[index].frame.maxX - hairline / 2
            divider.frame = CGRect(x: x, y: (area.height - 24) / 2, width: hairline, height: 24)
        }
        autocorrectPill.frame = slots[1].frame.insetBy(dx: min(3, slots[1].bounds.width / 2),
                                                        dy: max(0, (area.height - 38) / 2))
        autocorrectPill.layer.cornerRadius = autocorrectPill.bounds.height / 2
    }

    // MARK: Appearance

    func apply(palette: SussurroKeyboardPalette) {
        for divider in dividers {
            divider.backgroundColor = palette.hairline
        }
        autocorrectPill.backgroundColor = palette.suggestionFill
        for slot in slots {
            slot.apply(palette: palette)
        }
        chipCapsule.backgroundColor = palette.keyFill
        chipLabel.textColor = palette.keyText
        chipActionButton.tintColor = palette.actionFill
        chipDismissButton.tintColor = palette.keyText.withAlphaComponent(0.72)
        historyButton.tintColor = palette.textBase
        voiceStatus.apply(palette: palette)
        voiceKey.apply(palette: palette)
        refreshHighlight()
    }

    func setVoiceKey(
        status: KeyboardVoiceStatus,
        language: SupportedLanguage,
        uiLanguage: AppUILanguage
    ) {
        let badge = KeyboardVoiceStatus.badge(for: language)
        chipDismissButton.accessibilityLabel = L10n.close(uiLanguage)
        voiceStatus.configure(status: status, language: uiLanguage, badgeText: badge)
        voiceKey.isHidden = status == .transcribing
        let styles = uiLanguage.resolvedIsPortuguese ? "Estilos de ditado" : "Dictation styles"
        voiceKey.accessibilityCustomActions = status.occupiesStrip ? nil : [
            UIAccessibilityCustomAction(name: styles) { [weak self] _ in
                guard let self else { return false }
                delegate?.stripVoiceKeyTouchDown(self)
                delegate?.stripVoiceKeySlideUp(self)
                return true
            }
        ]
        let detail = status == .warm
            ? (uiLanguage.resolvedIsPortuguese ? "Microfone ativo" : "Microphone active")
            : voiceStatus.displayedTitle
        voiceKey.configure(
            title: status.action(in: uiLanguage),
            recording: status.capturing,
            value: "\(detail), \(badge)",
            hint: status.capturing ? nil : KeyboardCopy.voiceKeyHint(uiLanguage)
        )
        refreshHighlight()
    }

    func setLevel(_ level: Float) {
        voiceStatus.setLevel(level)
    }

    // MARK: Suggestions

    /// Maps engine slots: keepLiteral → left, primary/revert → center, secondary → right, nextWord → in order.
    func setSuggestions(_ suggestions: [KeyboardSuggestion]) {
        var mapped: [KeyboardSuggestion?] = [nil, nil, nil]
        var overflow: [KeyboardSuggestion] = []
        for suggestion in suggestions {
            switch suggestion.kind {
            case .keepLiteral where mapped[0] == nil:
                mapped[0] = suggestion
            case .primary where mapped[1] == nil:
                mapped[1] = suggestion
            case .revert where mapped[1] == nil:
                mapped[1] = suggestion
            case .secondary where mapped[2] == nil:
                mapped[2] = suggestion
            default:
                overflow.append(suggestion)
            }
        }
        for suggestion in overflow {
            if let free = mapped.firstIndex(where: { $0 == nil }) {
                mapped[free] = suggestion
            }
        }
        guard mapped != slotSuggestions else { return }
        slotSuggestions = mapped
        for (index, slot) in slots.enumerated() {
            let suggestion = mapped[index]
            slot.setText(suggestion?.displayText ?? "")
            slot.isEnabled = suggestion != nil
            slot.accessibilityLabel = suggestion?.replacement
            slot.isAccessibilityElement = suggestion != nil
        }
        refreshHighlight()
    }

    var primarySuggestion: KeyboardSuggestion? {
        slotSuggestions[1]
    }

    private func refreshHighlight() {
        let occupied = voiceStatus.status.occupiesStrip
        let suggestionsVisible = !occupied && activeChip == nil && slotSuggestions.contains { $0 != nil }
        let autoReplace = slotSuggestions[1]?.willAutoReplace ?? false
        historyButton.isHidden = occupied || activeChip != nil || historyButton.menu == nil
        chipContainer.isHidden = occupied || activeChip == nil
        autocorrectPill.isHidden = !autoReplace || !suggestionsVisible
        if slots[1].isSelected != autoReplace { slots[1].isSelected = autoReplace }
        setNeedsLayout()
        for (index, divider) in dividers.enumerated() {
            divider.isHidden = autoReplace || !suggestionsVisible || slotSuggestions[index] == nil || slotSuggestions[index + 1] == nil
        }
        for (index, slot) in slots.enumerated() {
            slot.isHidden = !suggestionsVisible || slotSuggestions[index] == nil
        }
    }

    @objc private func slotTapped(_ sender: UIControl) {
        guard slotSuggestions.indices.contains(sender.tag), let suggestion = slotSuggestions[sender.tag] else { return }
        delegate?.strip(self, didSelect: suggestion)
    }

    @objc private func slotLongPressed(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              let slot = gesture.view as? StripSlotControl,
              slotSuggestions.indices.contains(slot.tag),
              let suggestion = slotSuggestions[slot.tag] else {
            return
        }
        slot.isHighlighted = false
        delegate?.strip(self, didRequestLearn: suggestion.replacement)
    }

    // MARK: Chips

    private func setupChip() {
        chipContainer.isHidden = true
        chipContainer.backgroundColor = .clear
        addSubview(chipContainer)

        chipCapsule.translatesAutoresizingMaskIntoConstraints = false
        chipCapsule.layer.cornerRadius = 15
        chipCapsule.layer.cornerCurve = .continuous
        chipCapsule.isUserInteractionEnabled = false
        chipContainer.addSubview(chipCapsule)

        chipLabel.font = .systemFont(ofSize: 14, weight: .regular)
        chipLabel.adjustsFontSizeToFitWidth = true
        chipLabel.minimumScaleFactor = 0.75
        chipLabel.numberOfLines = 1
        chipLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        var actionConfig = UIButton.Configuration.plain()
        actionConfig.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6)
        actionConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        chipActionButton.configuration = actionConfig
        chipActionButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        chipActionButton.addTarget(self, action: #selector(chipActionTapped), for: .touchUpInside)

        var dismissConfig = UIButton.Configuration.plain()
        dismissConfig.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        dismissConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        chipDismissButton.configuration = dismissConfig
        chipDismissButton.addTarget(self, action: #selector(chipDismissTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [chipLabel, chipActionButton, chipDismissButton])
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        // The background stays 30 pt tall. Its sibling buttons use the full strip.
        chipContainer.addSubview(stack)
        for button in [chipActionButton, chipDismissButton] {
            let minimum = button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44)
            minimum.priority = UILayoutPriority(999) // Hidden stack items collapse to zero.
            minimum.isActive = true
        }

        NSLayoutConstraint.activate([
            chipCapsule.centerXAnchor.constraint(equalTo: chipContainer.centerXAnchor),
            chipCapsule.centerYAnchor.constraint(equalTo: chipContainer.centerYAnchor),
            chipCapsule.heightAnchor.constraint(equalToConstant: 30),
            chipCapsule.leadingAnchor.constraint(greaterThanOrEqualTo: chipContainer.leadingAnchor, constant: 6),
            chipCapsule.trailingAnchor.constraint(lessThanOrEqualTo: chipContainer.trailingAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: chipCapsule.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: chipCapsule.trailingAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: chipContainer.topAnchor),
            stack.bottomAnchor.constraint(equalTo: chipContainer.bottomAnchor),
        ])
    }

    func showFullAccessHint(in language: AppUILanguage) {
        let pt = language.resolvedIsPortuguese
        showChip(.fullAccessHint, message: pt ? "Acesso Total" : "Full Access",
                 actionTitle: pt ? "Abrir" : "Open", dismissible: true, autoHideAfter: .seconds(8))
        chipLabel.accessibilityLabel = L10n.kbdFullAccessBanner(language)
        chipActionButton.accessibilityLabel = L10n.kbdOpenApp(language)
    }

    /// Explains why Lockdown Mode blocks WebKit audio in the keyboard without leaving the user's app unasked.
    func showLockdownHint(in language: AppUILanguage) {
        let pt = language.resolvedIsPortuguese
        showChip(.lockdownHint, message: pt ? "Isolamento ativo" : "Lockdown Mode",
                 actionTitle: pt ? "Abrir" : "Open", dismissible: true, autoHideAfter: .seconds(8))
        chipLabel.accessibilityLabel = pt
            ? "O Modo de Isolamento bloqueia o ditado no teclado. Use o app Sussurro para ditar."
            : "Lockdown Mode blocks dictation in the keyboard. Open Sussurro to dictate."
        chipActionButton.accessibilityLabel = L10n.kbdOpenApp(language)
    }

    /// Overlays a transient chip on the suggestion slots (strip height never changes).
    func showChip(
        _ chip: Chip,
        message: String?,
        actionTitle: String?,
        dismissible: Bool,
        autoHideAfter: Duration? = nil
    ) {
        activeChip = chip
        // Prompt buffers grow at the end, so keep the newest text visible.
        chipLabel.lineBreakMode = chip == .aiPrompt ? .byTruncatingHead : .byTruncatingTail
        chipLabel.adjustsFontSizeToFitWidth = chip != .aiPrompt
        chipLabel.text = message
        chipLabel.accessibilityLabel = message
        chipLabel.isHidden = (message ?? "").isEmpty
        chipActionButton.isHidden = actionTitle == nil
        if let actionTitle {
            var config = chipActionButton.configuration ?? .plain()
            config.title = actionTitle
            chipActionButton.configuration = config
        }
        chipActionButton.accessibilityLabel = actionTitle
        chipDismissButton.isHidden = !dismissible
        refreshHighlight()

        chipHideTask?.cancel()
        chipHideTask = nil
        if let autoHideAfter {
            chipHideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: autoHideAfter)
                guard !Task.isCancelled, let strip = self, strip.activeChip == chip else { return }
                strip.hideChip()
            }
        }
    }

    /// Hides the active chip (or only `chip`, when given and currently shown).
    func hideChip(_ chip: Chip? = nil) {
        if let chip, activeChip != chip { return }
        chipHideTask?.cancel()
        chipHideTask = nil
        activeChip = nil
        refreshHighlight()
    }

    func flashConfirmation(_ message: String) {
        showChip(.message, message: message, actionTitle: nil, dismissible: false, autoHideAfter: .milliseconds(1200))
    }

    @objc private func chipActionTapped() {
        guard let chip = activeChip else { return }
        delegate?.strip(self, didTapChipAction: chip)
    }

    @objc private func chipDismissTapped() {
        guard let chip = activeChip else { return }
        hideChip()
        delegate?.strip(self, didDismissChip: chip)
    }

    // MARK: Voice key wiring

    private func wireVoiceKey() {
        voiceKey.onTouchDown = { [weak self] in
            guard let self else { return }
            self.delegate?.stripVoiceKeyTouchDown(self)
        }
        voiceKey.onHoldFired = { [weak self] in
            guard let self else { return }
            self.delegate?.stripVoiceKeyHoldFired(self)
        }
        voiceKey.onReleased = { [weak self] afterHold in
            guard let self else { return }
            self.delegate?.stripVoiceKeyReleased(self, afterHold: afterHold)
        }
        voiceKey.onSlideUp = { [weak self] in
            guard let self else { return }
            self.delegate?.stripVoiceKeySlideUp(self)
        }
        voiceKey.onDragMoved = { [weak self] point in
            guard let self else { return }
            self.delegate?.strip(self, voiceKeyDragMovedToWindowPoint: point)
        }
        voiceKey.onDragEnded = { [weak self] point in
            guard let self else { return }
            self.delegate?.strip(self, voiceKeyDragEndedAtWindowPoint: point)
        }
        voiceKey.onCancelled = { [weak self] in
            guard let self else { return }
            self.delegate?.stripVoiceKeyCancelled(self)
        }
    }
}

// MARK: - Slot control

private final class StripSlotControl: UIControl {
    private let label = UILabel()
    private let pressedBackground = UIView()
    private var normalInk: UIColor = .label
    private var highlightedInk: UIColor = .label

    override init(frame: CGRect) {
        super.init(frame: frame)
        pressedBackground.isUserInteractionEnabled = false
        pressedBackground.layer.cornerRadius = 10
        pressedBackground.layer.cornerCurve = .continuous
        pressedBackground.isHidden = true
        addSubview(pressedBackground)

        label.font = .systemFont(ofSize: 17, weight: .regular)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.84
        label.lineBreakMode = .byTruncatingMiddle
        addSubview(label)
        accessibilityTraits = .keyboardKey
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let padding: CGFloat = bounds.width < 110 ? 4 : 8
        label.frame = bounds.insetBy(dx: min(padding, bounds.width / 2), dy: 0)
        pressedBackground.frame = bounds.insetBy(dx: min(3, bounds.width / 2), dy: min(3, bounds.height / 2))
    }

    override var isHighlighted: Bool {
        didSet { refreshAppearance() }
    }

    override var isSelected: Bool {
        didSet { refreshAppearance() }
    }

    func apply(palette: SussurroKeyboardPalette) {
        normalInk = traitCollection.accessibilityContrast == .high ? palette.textBase : palette.suggestionText
        highlightedInk = palette.textBase
        pressedBackground.backgroundColor = palette.suggestionFill
        refreshAppearance()
    }

    private func refreshAppearance() {
        label.textColor = isHighlighted || isSelected ? highlightedInk : normalInk
        pressedBackground.isHidden = !isHighlighted || isSelected
    }

    func setText(_ text: String) {
        guard label.text != text else { return }
        label.text = text
    }
}

// MARK: - Voice key

/// Trailing Sussurro Voice Key: tap = start/stop, hold ≥ 0.35 s = push-to-talk, drag up = style menu.
private final class SussurroVoiceKeyView: UIView {
    var onTouchDown: (() -> Void)?
    var onHoldFired: (() -> Void)?
    var onReleased: ((Bool) -> Void)?
    var onSlideUp: (() -> Void)?
    var onDragMoved: ((CGPoint) -> Void)?
    var onDragEnded: ((CGPoint) -> Void)?
    var onCancelled: (() -> Void)?

    private let title = UILabel()
    private var isRecording = false

    private var trackedTouch: UITouch?
    private var startPoint: CGPoint = .zero
    private var holdTask: Task<Void, Never>?
    private var holdFired = false
    private var slid = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
        backgroundColor = .clear

        title.isUserInteractionEnabled = false
        title.isAccessibilityElement = false
        title.textAlignment = .center
        title.textColor = .white
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.75
        title.layer.cornerCurve = .continuous
        title.clipsToBounds = true
        addSubview(title)

        isAccessibilityElement = true
        accessibilityTraits = [.button, .startsMediaSession]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            cancelPendingTouch()
        }
    }

    func cancelPendingTouch() {
        finishTracking()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let padding: CGFloat = bounds.width < 90 ? 5 : 8
        title.frame = bounds.insetBy(dx: min(padding, bounds.width / 2), dy: min(4, bounds.height / 2))
        title.layer.cornerRadius = title.bounds.height * 0.42
    }

    func apply(palette: SussurroKeyboardPalette) {
        title.font = UIFontMetrics(forTextStyle: .headline).scaledFont(
            for: .systemFont(ofSize: 17, weight: .semibold), maximumPointSize: 21, compatibleWith: traitCollection)
        title.textColor = palette.actionText
        setPressed(trackedTouch != nil && !slid)
    }

    func configure(title: String?, recording: Bool, value: String, hint: String?) {
        isRecording = recording
        self.title.text = title
        accessibilityLabel = title
        accessibilityValue = value
        accessibilityHint = hint
        setPressed(trackedTouch != nil && !slid)
    }

    private func setPressed(_ pressed: Bool) {
        // Semantic colors stay distinguishable even with green and red keycap themes.
        let highContrast = traitCollection.accessibilityContrast == .high
        let blue: UInt32 = pressed || highContrast ? 0x064C9D : 0x116ADD
        let red: UInt32 = pressed || highContrast ? 0xA41F2B : 0xCE2E3A
        title.backgroundColor = UIColor(sussurroHex: isRecording ? red : blue)
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard trackedTouch == nil, let touch = touches.first else { return }
        trackedTouch = touch
        startPoint = touch.location(in: self)
        holdFired = false
        slid = false
        setPressed(true)
        onTouchDown?()
        holdTask?.cancel()
        holdTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let key = self, key.trackedTouch != nil, !key.slid else { return }
            key.holdFired = true
            key.onHoldFired?()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        let point = touch.location(in: self)
        if !slid, !holdFired, (startPoint.y - point.y) > 12 {
            slid = true
            holdTask?.cancel()
            setPressed(false)
            onSlideUp?()
        }
        if slid {
            onDragMoved?(touch.location(in: nil))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        finishTracking()
        if slid {
            onDragEnded?(touch.location(in: nil))
        } else {
            onReleased?(holdFired)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        let wasHolding = holdFired
        finishTracking()
        if wasHolding {
            // Push-to-talk interrupted by the system: stop & transcribe so no audio is lost.
            onReleased?(true)
        } else {
            onCancelled?()
        }
    }

    private func finishTracking() {
        holdTask?.cancel()
        holdTask = nil
        trackedTouch = nil
        setPressed(false)
    }

    override func accessibilityActivate() -> Bool {
        onTouchDown?()
        onReleased?(false)
        return true
    }
}

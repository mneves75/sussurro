import SussurroCore
import UIKit

@MainActor
protocol SussurroStripViewDelegate: AnyObject {
    func strip(_ strip: SussurroStripView, didSelect suggestion: KeyboardSuggestion)
    func strip(_ strip: SussurroStripView, didRequestLearn word: String)
    func strip(_ strip: SussurroStripView, didTapChipAction chip: SussurroStripView.Chip)
    func strip(_ strip: SussurroStripView, didDismissChip chip: SussurroStripView.Chip)
    func stripVoiceKeyTouchDown(_ strip: SussurroStripView)
    func stripVoiceKeyHoldFired(_ strip: SussurroStripView)
    func stripVoiceKeyReleased(_ strip: SussurroStripView, afterHold: Bool)
    func stripVoiceKeySlideUp(_ strip: SussurroStripView)
    func strip(_ strip: SussurroStripView, voiceKeyDragMovedToWindowPoint point: CGPoint)
    func strip(_ strip: SussurroStripView, voiceKeyDragEndedAtWindowPoint point: CGPoint)
    func stripVoiceKeyCancelled(_ strip: SussurroStripView)
}

/// Apple-calibrated 44pt predictive bar: 3 equal slots, hairline dividers, autocorrect pill,
/// long-press-to-learn, transient action chips, and the trailing Sussurro Voice Key.
final class SussurroStripView: UIView {
    enum Chip: Equatable {
        case undoDictation
        case paste
        case fullAccessHint
        case fieldChanged
        case message
        case aiPrompt
    }

    enum WarmCoreState: Equatable {
        case off
        case warm
        case degraded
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
    private let voiceKey = SussurroVoiceKeyView()
    private var slotSuggestions: [KeyboardSuggestion?] = [nil, nil, nil]
    private var palette: SussurroKeyboardPalette?
    private(set) var activeChip: Chip?
    private var chipHideTask: Task<Void, Never>?

    static let voiceCellWidth: CGFloat = 54

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false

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
        chipHideTask?.cancel()
        chipHideTask = nil
        voiceKey.cancelPendingTouch()
    }

    // MARK: Layout

    func setHistoryMenu(_ menu: UIMenu?, title: String) {
        historyButton.menu = menu
        historyButton.accessibilityLabel = title
        historyButton.isHidden = menu == nil || activeChip != nil
        setNeedsLayout()
    }

    private var historyWidth: CGFloat { historyButton.isHidden ? 0 : 44 }

    private var suggestionArea: CGRect {
        CGRect(x: 0, y: 0, width: max(0, bounds.width - Self.voiceCellWidth - historyWidth), height: bounds.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = suggestionArea
        let slotWidth = area.width / 3
        for (index, slot) in slots.enumerated() {
            slot.frame = CGRect(x: area.minX + CGFloat(index) * slotWidth, y: 0, width: slotWidth, height: area.height)
        }
        let scale = max(1, traitCollection.displayScale)
        let hairline = 1 / scale
        for (index, divider) in dividers.enumerated() {
            let x = area.minX + CGFloat(index + 1) * slotWidth - hairline / 2
            divider.frame = CGRect(x: x, y: (area.height - 24) / 2, width: hairline, height: 24)
        }
        let pillHeight = min(38, area.height)
        autocorrectPill.frame = CGRect(
            x: area.minX + slotWidth + 3,
            y: (area.height - pillHeight) / 2,
            width: slotWidth - 6,
            height: pillHeight
        )
        autocorrectPill.layer.cornerRadius = pillHeight / 2

        chipContainer.frame = area
        historyButton.frame = CGRect(x: area.maxX, y: 0, width: historyWidth, height: bounds.height)
        voiceKey.frame = CGRect(x: area.maxX + historyWidth, y: 0, width: Self.voiceCellWidth, height: bounds.height)
    }

    // MARK: Appearance

    func apply(palette: SussurroKeyboardPalette) {
        self.palette = palette
        for divider in dividers {
            divider.backgroundColor = palette.hairline
        }
        autocorrectPill.backgroundColor = palette.keyFill
        for slot in slots {
            slot.apply(textColor: palette.textBase, pressedFill: palette.keyPressedFill)
        }
        chipCapsule.backgroundColor = palette.keyFill
        chipLabel.textColor = palette.textBase
        chipActionButton.tintColor = palette.actionFill
        chipDismissButton.tintColor = palette.textMuted
        historyButton.tintColor = palette.textBase
        voiceKey.apply(palette: palette)
        refreshHighlight()
    }

    func setVoiceKey(isRecording: Bool, warmCore: WarmCoreState, languageBadge: String, accessibilityLabel: String, hint: String) {
        voiceKey.configure(
            isRecording: isRecording,
            warmCore: warmCore,
            languageBadge: languageBadge,
            accessibilityLabel: accessibilityLabel,
            hint: hint
        )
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
            case .primary where mapped[1] == nil, .revert where mapped[1] == nil:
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
        let autoReplace = slotSuggestions[1]?.willAutoReplace ?? false
        autocorrectPill.isHidden = !autoReplace || activeChip != nil
        let suggestionsVisible = activeChip == nil
        historyButton.isHidden = !suggestionsVisible || historyButton.menu == nil
        setNeedsLayout()
        for divider in dividers {
            divider.isHidden = autoReplace || !suggestionsVisible
        }
        for slot in slots {
            slot.isHidden = !suggestionsVisible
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
        chipActionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        chipActionButton.addTarget(self, action: #selector(chipActionTapped), for: .touchUpInside)

        var dismissConfig = UIButton.Configuration.plain()
        dismissConfig.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        dismissConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        chipDismissButton.configuration = dismissConfig
        chipDismissButton.addTarget(self, action: #selector(chipDismissTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [chipLabel, chipActionButton, chipDismissButton])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        chipCapsule.addSubview(stack)

        NSLayoutConstraint.activate([
            chipCapsule.centerXAnchor.constraint(equalTo: chipContainer.centerXAnchor),
            chipCapsule.centerYAnchor.constraint(equalTo: chipContainer.centerYAnchor),
            chipCapsule.heightAnchor.constraint(equalToConstant: 30),
            chipCapsule.leadingAnchor.constraint(greaterThanOrEqualTo: chipContainer.leadingAnchor, constant: 6),
            chipCapsule.trailingAnchor.constraint(lessThanOrEqualTo: chipContainer.trailingAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: chipCapsule.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: chipCapsule.trailingAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: chipCapsule.topAnchor),
            stack.bottomAnchor.constraint(equalTo: chipCapsule.bottomAnchor),
        ])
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
        chipLabel.isHidden = (message ?? "").isEmpty
        chipActionButton.isHidden = actionTitle == nil
        if let actionTitle {
            var config = chipActionButton.configuration ?? .plain()
            config.title = actionTitle
            chipActionButton.configuration = config
        }
        chipDismissButton.isHidden = !dismissible
        chipContainer.isHidden = false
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
        chipContainer.isHidden = true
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
    private var pressedFill: UIColor = .clear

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
        label.frame = bounds.insetBy(dx: 8, dy: 0)
        pressedBackground.frame = bounds.insetBy(dx: 3, dy: 3)
    }

    override var isHighlighted: Bool {
        didSet {
            pressedBackground.backgroundColor = pressedFill
            pressedBackground.isHidden = !isHighlighted
        }
    }

    func apply(textColor: UIColor, pressedFill: UIColor) {
        label.textColor = textColor
        self.pressedFill = pressedFill
    }

    func setText(_ text: String) {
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

    private let circle = UIView()
    private let glyph = UIImageView()
    private let warmDot = UIView()
    private let badge = UILabel()
    private var palette: SussurroKeyboardPalette?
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

        circle.isUserInteractionEnabled = false
        circle.layer.cornerCurve = .continuous
        addSubview(circle)

        glyph.contentMode = .center
        glyph.isUserInteractionEnabled = false
        addSubview(glyph)

        warmDot.isUserInteractionEnabled = false
        warmDot.layer.cornerRadius = 3
        warmDot.isHidden = true
        addSubview(warmDot)

        badge.font = .systemFont(ofSize: 8, weight: .bold)
        badge.textAlignment = .center
        badge.isUserInteractionEnabled = false
        addSubview(badge)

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
        let side: CGFloat = min(38, bounds.height - 6)
        let circleFrame = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        circle.frame = circleFrame
        circle.layer.cornerRadius = side / 2
        glyph.frame = circleFrame
        warmDot.frame = CGRect(x: circleFrame.maxX - 7, y: circleFrame.minY + 1, width: 6, height: 6)
        badge.frame = CGRect(x: circleFrame.maxX - 15, y: circleFrame.maxY - 10, width: 20, height: 10)
    }

    func apply(palette: SussurroKeyboardPalette) {
        self.palette = palette
        refreshAppearance()
    }

    func configure(
        isRecording: Bool,
        warmCore: SussurroStripView.WarmCoreState,
        languageBadge: String,
        accessibilityLabel: String,
        hint: String
    ) {
        self.isRecording = isRecording
        switch warmCore {
        case .off:
            warmDot.isHidden = true
        case .warm:
            warmDot.isHidden = false
            warmDot.backgroundColor = .systemGreen
        case .degraded:
            warmDot.isHidden = false
            warmDot.backgroundColor = .systemOrange
        }
        badge.text = languageBadge
        badge.isHidden = isRecording || languageBadge.isEmpty
        self.accessibilityLabel = accessibilityLabel
        accessibilityHint = hint
        refreshAppearance()
    }

    private func refreshAppearance() {
        guard let palette else { return }
        let symbol = isRecording ? "stop.fill" : "waveform"
        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        glyph.image = UIImage(systemName: symbol, withConfiguration: config)
        glyph.tintColor = isRecording ? .white : palette.textBase
        circle.backgroundColor = isRecording ? palette.recordingTint : palette.keyFill
        badge.textColor = palette.textMuted
    }

    private func setPressed(_ pressed: Bool) {
        guard let palette, !isRecording else { return }
        circle.backgroundColor = pressed ? palette.functionHeldFill : palette.keyFill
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

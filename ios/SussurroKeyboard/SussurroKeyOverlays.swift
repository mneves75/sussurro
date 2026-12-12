import SussurroCore
import UIKit

// MARK: - Keyboard-local bilingual copy (strings not present in the shared `L10n`)

enum KeyboardCopy {
    static func learned(_ word: String, _ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Aprendida: \(word)" : "Learned: \(word)"
    }

    static func fieldChangedCopied(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Campo mudou — ditado salvo e copiado"
            : "Field changed — dictation saved & copied"
    }

    static func reverted(_ word: String, _ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Mantido: \(word)" : "Kept: \(word)"
    }

    static func cursorTrackpad(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Mover cursor" : "Move cursor"
    }

    static func voiceKeyHint(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Toque para ditar, segure para falar, deslize para cima para estilos"
            : "Tap to dictate, hold to talk, slide up for styles"
    }

    static func aiPromptPlaceholder(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese
            ? "Peça à Apple Intelligence para escrever ou responder…"
            : "Ask Apple Intelligence to write or reply…"
    }

    static func aiSend(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "✨ Enviar" : "✨ Send"
    }

    static func aiWorking(_ l: AppUILanguage) -> String {
        "Apple Intelligence…"
    }

    static func aiUnavailable(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Prompt de IA indisponível" : "AI prompt unavailable"
    }

    static func aiPromptButton(_ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Prompt da Apple Intelligence" : "Apple Intelligence prompt"
    }
}

// MARK: - Key magnifier callout

/// Opaque iOS 26/27 key magnifier floating directly above a held letter key on iPhone.
final class KeyCalloutView: UIView {
    private var text = ""
    private var bubbleRect: CGRect = .zero
    private var stemRect: CGRect = .zero
    private var fill: UIColor = .white
    private var textColor: UIColor = .black
    private var border: UIColor = .clear
    private let font = UIFont.systemFont(ofSize: 34, weight: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isHidden = true
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 1.5)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `keyFrame` and `hostBounds` are expressed in the superview's coordinate space.
    func show(text: String, keyFrame: CGRect, hostBounds: CGRect, palette: SussurroKeyboardPalette) {
        self.text = text
        fill = palette.popupFill
        textColor = palette.keyText
        border = palette.isDark ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0, alpha: 0.12)

        let expand: CGFloat = 11
        let bubbleHeight = max(36, keyFrame.height * 1.08)
        var bubble = CGRect(
            x: keyFrame.minX - expand,
            y: keyFrame.minY - bubbleHeight - 6,
            width: keyFrame.width + expand * 2,
            height: bubbleHeight
        )
        if bubble.minX < hostBounds.minX + 1 { bubble.origin.x = hostBounds.minX + 1 }
        if bubble.maxX > hostBounds.maxX - 1 { bubble.origin.x = hostBounds.maxX - 1 - bubble.width }
        if bubble.minY < hostBounds.minY {
            let overflow = hostBounds.minY - bubble.minY
            bubble.origin.y = hostBounds.minY
            bubble.size.height = max(30, bubble.height - overflow)
        }
        let stem = CGRect(x: keyFrame.minX, y: bubble.maxY, width: keyFrame.width, height: max(8, keyFrame.maxY - bubble.maxY))
        let union = bubble.union(stem)
        frame = union
        bubbleRect = bubble.offsetBy(dx: -union.minX, dy: -union.minY)
        stemRect = stem.offsetBy(dx: -union.minX, dy: -union.minY)
        layer.shadowPath = calloutPath().cgPath
        isHidden = false
        setNeedsDisplay()
    }

    func hide() {
        isHidden = true
    }

    override func draw(_ rect: CGRect) {
        let path = calloutPath()
        fill.setFill()
        path.fill()
        border.setStroke()
        path.lineWidth = 0.5
        path.stroke()

        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let size = (text as NSString).size(withAttributes: attrs)
        let origin = CGPoint(x: bubbleRect.midX - size.width / 2, y: bubbleRect.midY - size.height / 2)
        (text as NSString).draw(at: origin, withAttributes: attrs)
    }

    private func calloutPath() -> UIBezierPath {
        let b = bubbleRect
        let s = stemRect
        let r: CGFloat = 10
        let kr: CGFloat = 7.9
        let neck = min(10, max(2, s.height - kr - 1))
        let path = UIBezierPath()
        path.move(to: CGPoint(x: b.minX + r, y: b.minY))
        path.addLine(to: CGPoint(x: b.maxX - r, y: b.minY))
        path.addQuadCurve(to: CGPoint(x: b.maxX, y: b.minY + r), controlPoint: CGPoint(x: b.maxX, y: b.minY))
        path.addLine(to: CGPoint(x: b.maxX, y: b.maxY - r))
        path.addCurve(
            to: CGPoint(x: s.maxX, y: s.minY + neck),
            controlPoint1: CGPoint(x: b.maxX, y: b.maxY),
            controlPoint2: CGPoint(x: s.maxX, y: b.maxY)
        )
        path.addLine(to: CGPoint(x: s.maxX, y: s.maxY - kr))
        path.addQuadCurve(to: CGPoint(x: s.maxX - kr, y: s.maxY), controlPoint: CGPoint(x: s.maxX, y: s.maxY))
        path.addLine(to: CGPoint(x: s.minX + kr, y: s.maxY))
        path.addQuadCurve(to: CGPoint(x: s.minX, y: s.maxY - kr), controlPoint: CGPoint(x: s.minX, y: s.maxY))
        path.addLine(to: CGPoint(x: s.minX, y: s.minY + neck))
        path.addCurve(
            to: CGPoint(x: b.minX, y: b.maxY - r),
            controlPoint1: CGPoint(x: s.minX, y: b.maxY),
            controlPoint2: CGPoint(x: b.minX, y: b.maxY)
        )
        path.addLine(to: CGPoint(x: b.minX, y: b.minY + r))
        path.addQuadCurve(to: CGPoint(x: b.minX + r, y: b.minY), controlPoint: CGPoint(x: b.minX, y: b.minY))
        path.close()
        return path
    }
}

// MARK: - Accent (diacritics) callout

/// Horizontal pill of accented variants above the held key with live drag selection.
final class AccentCalloutView: UIView {
    private(set) var variants: [String] = []
    private(set) var selectedIndex = 0
    private var cellRects: [CGRect] = []
    private var palette: SussurroKeyboardPalette?
    private let font = UIFont.systemFont(ofSize: 24, weight: .regular)

    var selectedVariant: String? {
        variants.indices.contains(selectedIndex) ? variants[selectedIndex] : nil
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isHidden = true
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 1.5)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(variants: [String], keyFrame: CGRect, hostBounds: CGRect, palette: SussurroKeyboardPalette) {
        guard !variants.isEmpty else {
            hide()
            return
        }
        self.palette = palette

        let cellWidth = max(keyFrame.width, 30)
        let cellHeight = keyFrame.height
        let inset: CGFloat = 4
        let totalWidth = CGFloat(variants.count) * cellWidth + inset * 2
        var x = keyFrame.minX - inset
        let flipped = x + totalWidth > hostBounds.maxX - 2
        if flipped {
            x = keyFrame.maxX + inset - totalWidth
        }
        // `variants[0]` is the base letter: keep it in the cell over the key (left normally,
        // right when the pill grows leftward near the right edge) and preselect it.
        self.variants = flipped ? Array(variants.reversed()) : variants
        selectedIndex = flipped ? variants.count - 1 : 0
        x = max(hostBounds.minX + 2, min(x, hostBounds.maxX - 2 - totalWidth))
        let y = max(hostBounds.minY, keyFrame.minY - cellHeight - inset * 2 - 6)
        frame = CGRect(x: x, y: y, width: totalWidth, height: cellHeight + inset * 2)
        cellRects = variants.indices.map { i in
            CGRect(x: inset + CGFloat(i) * cellWidth, y: inset, width: cellWidth, height: cellHeight)
        }
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 10).cgPath
        isHidden = false
        setNeedsDisplay()
    }

    /// Updates the highlighted variant from a finger position in the superview's coordinate space.
    @discardableResult
    func updateSelection(forHostPoint point: CGPoint) -> Bool {
        guard !isHidden, !cellRects.isEmpty else { return false }
        let localX = point.x - frame.minX
        var index = cellRects.firstIndex(where: { localX >= $0.minX && localX < $0.maxX }) ?? selectedIndex
        if localX < cellRects[0].minX { index = 0 }
        if let last = cellRects.last, localX >= last.maxX { index = cellRects.count - 1 }
        guard index != selectedIndex else { return false }
        selectedIndex = index
        setNeedsDisplay()
        return true
    }

    func hide() {
        isHidden = true
        variants = []
        cellRects = []
    }

    override func draw(_ rect: CGRect) {
        guard let palette else { return }
        let body = UIBezierPath(roundedRect: bounds, cornerRadius: 10)
        palette.popupFill.setFill()
        body.fill()
        (palette.isDark ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0, alpha: 0.12)).setStroke()
        body.lineWidth = 0.5
        body.stroke()

        for (i, cell) in cellRects.enumerated() {
            let selected = i == selectedIndex
            if selected {
                palette.actionFill.setFill()
                UIBezierPath(roundedRect: cell.insetBy(dx: 1, dy: 1), cornerRadius: 7.9).fill()
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: selected ? palette.actionText : palette.keyText,
            ]
            let text = variants[i] as NSString
            let size = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: cell.midX - size.width / 2, y: cell.midY - size.height / 2), withAttributes: attrs)
        }
    }
}

// MARK: - Style menu (drag-up from the voice key)

/// Floating Liquid Glass capsule for quick `DictationStyle` switching (Polido / Casual / Notas / Literal).
final class SussurroStyleMenuOverlay: UIView {
    var onSelect: ((DictationStyle) -> Void)?
    var onOpenApp: (() -> Void)?
    var onAIPrompt: (() -> Void)?

    private let backgroundView: UIVisualEffectView
    private let solidBackground = UIView()
    private let stack = UIStackView()
    private var styleButtons: [(DictationStyle, UIButton)] = []
    private let openButton = UIButton(type: .system)
    private let aiButton = UIButton(type: .system)
    private var highlighted: DictationStyle?
    private var palette: SussurroKeyboardPalette?

    override init(frame: CGRect) {
        backgroundView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        super.init(frame: frame)
        isHidden = true
        backgroundColor = .clear

        solidBackground.translatesAutoresizingMaskIntoConstraints = false
        solidBackground.layer.cornerCurve = .continuous
        addSubview(solidBackground)

        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        backgroundView.layer.cornerCurve = .continuous
        backgroundView.clipsToBounds = true
        addSubview(backgroundView)

        stack.axis = .horizontal
        stack.spacing = 4
        stack.distribution = .fillProportionally
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        openButton.addAction(UIAction { [weak self] _ in self?.onOpenApp?() }, for: .touchUpInside)
        aiButton.addAction(UIAction { [weak self] _ in self?.onAIPrompt?() }, for: .touchUpInside)

        NSLayoutConstraint.activate([
            solidBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            solidBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            solidBackground.topAnchor.constraint(equalTo: topAnchor),
            solidBackground.bottomAnchor.constraint(equalTo: bottomAnchor),
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = bounds.height / 2
        backgroundView.layer.cornerRadius = radius
        solidBackground.layer.cornerRadius = radius
    }

    func configure(selected: DictationStyle, language: AppUILanguage, palette: SussurroKeyboardPalette) {
        self.palette = palette
        let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        backgroundView.isHidden = reduceTransparency
        solidBackground.isHidden = !reduceTransparency
        solidBackground.backgroundColor = palette.popupFill

        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        styleButtons.removeAll()
        highlighted = selected

        for style in DictationStyle.allCases {
            let button = UIButton(type: .system)
            var config = UIButton.Configuration.plain()
            config.title = L10n.styleName(style, language)
            config.cornerStyle = .large
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
                return out
            }
            button.configuration = config
            button.accessibilityLabel = L10n.styleName(style, language)
            button.addAction(UIAction { [weak self] _ in self?.onSelect?(style) }, for: .touchUpInside)
            stack.addArrangedSubview(button)
            styleButtons.append((style, button))
        }

        var aiConfig = UIButton.Configuration.plain()
        aiConfig.image = UIImage(systemName: "sparkles")
        aiConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
        aiButton.configuration = aiConfig
        aiButton.accessibilityLabel = KeyboardCopy.aiPromptButton(language)
        stack.addArrangedSubview(aiButton)

        var openConfig = UIButton.Configuration.plain()
        openConfig.image = UIImage(systemName: "arrow.up.forward.app")
        openConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
        openButton.configuration = openConfig
        openButton.accessibilityLabel = L10n.kbdOpenApp(language)
        stack.addArrangedSubview(openButton)
        applyHighlight()
    }

    /// Drag-select support while the finger is still down on the voice key.
    func style(atHostPoint point: CGPoint, in host: UIView) -> DictationStyle? {
        guard !isHidden else { return nil }
        let local = convert(point, from: host)
        guard bounds.insetBy(dx: -6, dy: -18).contains(local) else { return nil }
        for (style, button) in styleButtons where button.frame.insetBy(dx: -2, dy: -14).contains(convert(local, to: stack)) {
            return style
        }
        return nil
    }

    func highlight(_ style: DictationStyle?) {
        guard highlighted != style else { return }
        highlighted = style
        applyHighlight()
    }

    private func applyHighlight() {
        guard let palette else { return }
        for (style, button) in styleButtons {
            var config = button.configuration ?? .plain()
            let isOn = style == highlighted
            config.baseForegroundColor = isOn ? palette.actionText : palette.textBase
            config.background.backgroundColor = isOn ? palette.actionFill : .clear
            config.background.cornerRadius = 14
            button.configuration = config
        }
        var open = openButton.configuration ?? .plain()
        open.baseForegroundColor = palette.textMuted
        openButton.configuration = open
        var ai = aiButton.configuration ?? .plain()
        ai.baseForegroundColor = palette.textMuted
        aiButton.configuration = ai
    }
}

// MARK: - Recording panel

/// Recording drawer that replaces the key area while dictating (same total height: zero jump).
final class SussurroRecordingPanel: UIView {
    enum Phase: Equatable {
        case starting
        case recording
        case transcribing
    }

    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?

    private let statusLabel = UILabel()
    private let timerLabel = UILabel()
    private let previewLabel = UILabel()
    private let waveform = RecordingDotsView()
    private let cancelButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var startInstant: ContinuousClock.Instant?
    private var tickTask: Task<Void, Never>?
    private var palette: SussurroKeyboardPalette?
    private var phase: Phase = .starting

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isHidden = true

        statusLabel.font = UIFontMetrics(forTextStyle: .subheadline)
            .scaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 20)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.accessibilityTraits.insert(.header)
        statusLabel.textAlignment = .center
        statusLabel.adjustsFontSizeToFitWidth = true
        statusLabel.minimumScaleFactor = 0.8

        timerLabel.font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
        timerLabel.accessibilityTraits.insert(.updatesFrequently)
        timerLabel.textAlignment = .center
        timerLabel.text = "0:00"

        previewLabel.numberOfLines = 2
        previewLabel.textAlignment = .center
        previewLabel.lineBreakMode = .byTruncatingHead
        previewLabel.font = UIFontMetrics(forTextStyle: .body)
            .scaledFont(for: .systemFont(ofSize: 16), maximumPointSize: 20)
        previewLabel.adjustsFontForContentSizeCategory = true

        spinner.hidesWhenStopped = true

        configureAction(cancelButton, symbol: "xmark")
        configureAction(doneButton, symbol: "checkmark")
        cancelButton.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        doneButton.addAction(UIAction { [weak self] _ in self?.onDone?() }, for: .touchUpInside)

        let waveRow = UIStackView(arrangedSubviews: [spinner, waveform, timerLabel])
        waveRow.axis = .horizontal
        waveRow.alignment = .center
        waveRow.spacing = 12

        let buttons = UIStackView(arrangedSubviews: [cancelButton, doneButton])
        buttons.axis = .horizontal
        buttons.spacing = 12
        buttons.distribution = .fillEqually

        let column = UIStackView(arrangedSubviews: [statusLabel, waveRow, previewLabel, buttons])
        column.axis = .vertical
        column.alignment = .center
        column.spacing = 10
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        let buttonsWidth = buttons.widthAnchor.constraint(equalToConstant: 288)
        buttonsWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: centerXAnchor),
            column.centerYAnchor.constraint(equalTo: centerYAnchor),
            column.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            column.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            column.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 4),
            column.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -4),
            previewLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24),
            waveform.widthAnchor.constraint(equalToConstant: RecordingDotsView.preferredWidth),
            waveform.heightAnchor.constraint(equalToConstant: 30),
            buttonsWidth,
            buttons.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24),
            cancelButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            tickTask?.cancel()
            tickTask = nil
            spinner.stopAnimating()
        }
    }

    private func configureAction(_ button: UIButton, symbol: String) {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .large
        config.image = UIImage(systemName: symbol)
        config.imagePadding = 6
        config.titleLineBreakMode = .byClipping
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            return out
        }
        button.configuration = config
        button.titleLabel?.numberOfLines = 1
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.85
    }

    func apply(palette: SussurroKeyboardPalette, language: AppUILanguage) {
        self.palette = palette
        statusLabel.textColor = palette.textBase
        timerLabel.textColor = palette.textMuted
        waveform.dotColor = palette.recordingTint
        spinner.color = palette.textMuted

        var cancel = cancelButton.configuration ?? .filled()
        cancel.title = L10n.cancel(language)
        cancel.baseBackgroundColor = palette.functionFill
        cancel.baseForegroundColor = palette.keyText
        cancelButton.configuration = cancel

        var done = doneButton.configuration ?? .filled()
        done.title = L10n.done(language)
        done.baseBackgroundColor = palette.actionFill
        done.baseForegroundColor = palette.actionText
        doneButton.configuration = done
    }

    func begin(phase: Phase, status: String) {
        isHidden = false
        startInstant = ContinuousClock.now
        timerLabel.text = "0:00"
        waveform.reset()
        setPreview(confirmed: "", volatile: "")
        setPhase(phase, status: status)
        startTicking()
    }

    func setPhase(_ phase: Phase, status: String) {
        self.phase = phase
        statusLabel.text = status
        switch phase {
        case .starting:
            spinner.startAnimating()
            doneButton.isEnabled = true
            cancelButton.isEnabled = true
        case .recording:
            spinner.stopAnimating()
            doneButton.isEnabled = true
            cancelButton.isEnabled = true
        case .transcribing:
            // Text is persisted to history before insertion; nothing left to cancel.
            spinner.startAnimating()
            doneButton.isEnabled = false
            cancelButton.isEnabled = false
            tickTask?.cancel()
            tickTask = nil
        }
    }

    func end() {
        tickTask?.cancel()
        tickTask = nil
        startInstant = nil
        spinner.stopAnimating()
        isHidden = true
    }

    func setLevel(_ level: Float) {
        waveform.push(level: CGFloat(max(0, min(1, level))))
    }

    /// Two-tone live preview: confirmed text solid, volatile tail muted.
    func setPreview(confirmed: String, volatile: String) {
        guard let palette else { return }
        let text = NSMutableAttributedString(
            string: confirmed,
            attributes: [.foregroundColor: palette.textBase, .font: previewLabel.font as Any]
        )
        if !volatile.isEmpty {
            let separator = confirmed.isEmpty ? "" : " "
            text.append(NSAttributedString(
                string: separator + volatile,
                attributes: [.foregroundColor: palette.textMuted, .font: previewLabel.font as Any]
            ))
        }
        previewLabel.attributedText = text
        previewLabel.isHidden = text.length == 0
    }

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(66))
                guard let panel = self else { return }
                panel.tick()
            }
        }
    }

    private func tick() {
        guard let startInstant else { return }
        let elapsed = startInstant.duration(to: ContinuousClock.now)
        let seconds = Int(elapsed.components.seconds)
        let text = String(format: "%d:%02d", seconds / 60, seconds % 60)
        if timerLabel.text != text {
            timerLabel.text = text
            timerLabel.accessibilityLabel = text
        }
        waveform.decay()
    }
}

/// 12-dot live level meter (respects Reduce Motion by fading instead of scaling).
final class RecordingDotsView: UIView {
    static let dotCount = 12
    static let dotWidth: CGFloat = 5
    static let dotSpacing: CGFloat = 5
    static var preferredWidth: CGFloat {
        CGFloat(dotCount) * dotWidth + CGFloat(dotCount - 1) * dotSpacing
    }

    var dotColor: UIColor = .systemRed {
        didSet { setNeedsDisplay() }
    }

    private var levels = [CGFloat](repeating: 0, count: RecordingDotsView.dotCount)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reset() {
        levels = [CGFloat](repeating: 0, count: Self.dotCount)
        setNeedsDisplay()
    }

    func push(level: CGFloat) {
        levels.removeFirst()
        levels.append(level)
        setNeedsDisplay()
    }

    func decay() {
        guard levels.contains(where: { $0 > 0.01 }) else { return }
        levels = levels.map { $0 * 0.94 }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let totalWidth = Self.preferredWidth
        var x = (bounds.width - totalWidth) / 2
        for level in levels {
            let height = reduceMotion ? Self.dotWidth : Self.dotWidth + level * (bounds.height - Self.dotWidth)
            let alpha = reduceMotion ? 0.35 + level * 0.65 : 0.55 + level * 0.45
            let dot = CGRect(x: x, y: (bounds.height - height) / 2, width: Self.dotWidth, height: height)
            dotColor.withAlphaComponent(alpha).setFill()
            UIBezierPath(roundedRect: dot, cornerRadius: Self.dotWidth / 2).fill()
            x += Self.dotWidth + Self.dotSpacing
        }
    }
}

import SussurroCore
import UIKit

// MARK: - Keyboard-local bilingual copy (strings not present in the shared `L10n`)

enum KeyboardCopy {
    static func learned(_ word: String, _ l: AppUILanguage) -> String {
        l.resolvedIsPortuguese ? "Aprendida: \(word)" : "Learned: \(word)"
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
    private var cachedPath: UIBezierPath?
    private var fill: UIColor = .white
    private var textColor: UIColor = .black
    private var border: UIColor = .clear
    private var lastPalette: SussurroKeyboardPalette?
    private let font = UIFont.systemFont(ofSize: 34, weight: .light)
    private var textAttrs: [NSAttributedString.Key: Any] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isHidden = true
        textAttrs = [.font: font, .foregroundColor: textColor]
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 1.5)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(palette: SussurroKeyboardPalette) {
        guard lastPalette != palette else { return }
        lastPalette = palette
        fill = palette.popupFill
        textColor = palette.keyText
        textAttrs = [.font: font, .foregroundColor: textColor]
        border = palette.isDark ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0, alpha: 0.12)
        if !isHidden { setNeedsDisplay() }
    }

    /// `keyFrame` and `hostBounds` are expressed in the superview's coordinate space.
    func show(text: String, keyFrame: CGRect, hostBounds: CGRect, palette: SussurroKeyboardPalette) {
        self.text = text
        apply(palette: palette)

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
        let newBubble = bubble.offsetBy(dx: -union.minX, dy: -union.minY)
        let newStem = stem.offsetBy(dx: -union.minX, dy: -union.minY)
        frame = union
        if newBubble != bubbleRect || newStem != stemRect || cachedPath == nil {
            bubbleRect = newBubble
            stemRect = newStem
            let path = calloutPath()
            cachedPath = path
            layer.shadowPath = path.cgPath
        }
        isHidden = false
        setNeedsDisplay()
    }

    func hide() {
        isHidden = true
    }

    override func draw(_ rect: CGRect) {
        let path = cachedPath ?? calloutPath()
        fill.setFill()
        path.fill()
        border.setStroke()
        path.lineWidth = 0.5
        path.stroke()

        let nsText = text as NSString
        let size = nsText.size(withAttributes: textAttrs)
        let origin = CGPoint(x: bubbleRect.midX - size.width / 2, y: bubbleRect.midY - size.height / 2)
        nsText.draw(at: origin, withAttributes: textAttrs)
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

    func apply(palette: SussurroKeyboardPalette) {
        self.palette = palette
        setNeedsDisplay()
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
            let text = variants[i] as NSString
            var drawFont = font
            var size = text.size(withAttributes: [.font: drawFont])
            if size.width > cell.width - 4, size.width > 0 {
                drawFont = font.withSize(max(13, font.pointSize * (cell.width - 4) / size.width))
                size = text.size(withAttributes: [.font: drawFont])
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: drawFont,
                .foregroundColor: selected ? palette.actionText : palette.keyText,
            ]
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
        stack.spacing = 2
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
        solidBackground.backgroundColor = palette.menuFill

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
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 3, bottom: 4, trailing: 3)
            config.titleLineBreakMode = .byTruncatingTail
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
                return out
            }
            button.configuration = config
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.76
            button.accessibilityLabel = L10n.styleName(style, language)
            button.addAction(UIAction { [weak self] _ in self?.onSelect?(style) }, for: .touchUpInside)
            stack.addArrangedSubview(button)
            styleButtons.append((style, button))
        }

        var aiConfig = UIButton.Configuration.plain()
        aiConfig.image = UIImage(systemName: "sparkles")
        aiConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 5, bottom: 4, trailing: 5)
        aiConfig.preferredSymbolConfigurationForImage = .init(pointSize: 15, weight: .medium)
        aiButton.configuration = aiConfig
        aiButton.accessibilityLabel = KeyboardCopy.aiPromptButton(language)
        stack.addArrangedSubview(aiButton)

        var openConfig = UIButton.Configuration.plain()
        openConfig.image = UIImage(systemName: "arrow.up.forward.app")
        openConfig.contentInsets = aiConfig.contentInsets
        openConfig.preferredSymbolConfigurationForImage = aiConfig.preferredSymbolConfigurationForImage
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

// MARK: - Inline voice status

final class SussurroVoiceStatusView: UIView {
    var onCancel: (() -> Void)?
    private(set) var status: KeyboardVoiceStatus = .ready
    private let dot = UIView()
    private let title = UILabel()
    private let timer = UILabel()
    private let badge = UILabel()
    private let meter = RecordingMeterView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let cancel = UIButton(type: .system)
    private var startedAt: ContinuousClock.Instant?
    private var tickTask: Task<Void, Never>?

    var displayedTitle: String { title.text ?? "" }
    var titleWidth: CGFloat { ceil(title.intrinsicContentSize.width) + 1 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        for label in [title, timer, badge] {
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.72
            label.isAccessibilityElement = false
        }
        badge.textAlignment = .center
        timer.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        timer.accessibilityTraits = .updatesFrequently
        cancel.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 21, weight: .medium)), for: .normal)
        cancel.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        for subview in [cancel, dot, title, timer, meter, spinner, badge] {
            addSubview(subview)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func arrange(_ layout: KeyboardVoiceLayout) {
        cancel.frame = layout.cancel
        dot.frame = layout.dot
        dot.layer.cornerRadius = layout.dot.width / 2
        title.frame = layout.title
        if status == .recording {
            title.frame.size.height = 25
            timer.frame = CGRect(x: layout.title.minX, y: 23, width: layout.title.width, height: 16)
        }
        badge.frame = layout.language
        let width = min(144, layout.middle.width)
        meter.frame = CGRect(x: layout.middle.midX - width / 2, y: layout.middle.midY - 14, width: width, height: 28)
        spinner.center = CGPoint(x: layout.action.midX, y: bounds.midY)
    }

    func apply(palette: SussurroKeyboardPalette) {
        title.textColor = palette.textBase
        timer.textColor = palette.textMuted
        badge.textColor = palette.textMuted
        cancel.tintColor = palette.textMuted
        spinner.color = palette.textMuted
        meter.color = palette.recordingTint
        title.font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .systemFont(ofSize: 17, weight: .medium), maximumPointSize: 20, compatibleWith: traitCollection)
        badge.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14, weight: .semibold), maximumPointSize: 17, compatibleWith: traitCollection)
    }

    func configure(status: KeyboardVoiceStatus, language: AppUILanguage, badgeText: String) {
        if status != self.status, window != nil, status == .recording || status == .transcribing {
            UIAccessibility.post(notification: .announcement, argument: status.title(in: language))
        }
        self.status = status
        title.text = status == .starting
            ? (language.resolvedIsPortuguese ? "Preparando…" : "Preparing…")
            : status.title(in: language)
        title.isAccessibilityElement = status == .transcribing
        badge.text = badgeText
        cancel.accessibilityLabel = L10n.cancel(language)
        cancel.isHidden = !status.capturing
        dot.backgroundColor = switch status {
        case .ready, .warm: .systemGreen
        case .degraded, .needsAccess, .starting: .systemOrange
        case .recording: .systemRed
        case .transcribing: .systemBlue
        }
        if status == .transcribing {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        meter.isHidden = !status.capturing
        if status == .starting { meter.reset() }
        timer.isHidden = status != .recording
        timer.isAccessibilityElement = !timer.isHidden
        if status == .recording {
            if startedAt == nil {
                startedAt = .now
                timer.text = "0:00"
                meter.reset()
            }
            startTimerIfNeeded()
        } else {
            startedAt = nil
            stopTimer()
        }
    }

    func setLevel(_ level: Float) {
        guard level.isFinite, status == .recording else { return }
        meter.push(CGFloat(level))
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopTimer() } else { startTimerIfNeeded() }
    }

    func stopTimer() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func startTimerIfNeeded() {
        guard let startedAt, window != nil, tickTask == nil else { return }
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, self != nil {
                let seconds = Int(startedAt.duration(to: .now).components.seconds)
                self?.timer.text = String(format: "%d:%02d", seconds / 60, seconds % 60)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// The input already has logarithmic gain. Keep the peak between paints and
/// let it decay on subsequent buffers, without a display link or an idle timer.
final class RecordingMeterView: UIView {
    private(set) var levels = [CGFloat](repeating: 0, count: 36)
    private var pendingPeak: CGFloat = 0
    private var lastPaint: ContinuousClock.Instant?
    private var grid: (size: CGSize, path: CGPath)?
    var color: UIColor = .systemRed {
        didSet { setNeedsDisplay() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = false
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func reset() {
        levels = Array(repeating: 0, count: levels.count)
        pendingPeak = 0
        lastPaint = nil
        setNeedsDisplay()
    }

    func push(_ level: CGFloat, at now: ContinuousClock.Instant = .now) {
        guard level.isFinite else { return }
        pendingPeak = max(pendingPeak, min(1, level))
        if let lastPaint, lastPaint.duration(to: now) < .milliseconds(50) { return }
        lastPaint = now
        let previous = levels.last ?? 0
        let value = max(previous * 0.64, pendingPeak)
        pendingPeak = 0
        levels.removeFirst()
        levels.append(value < 0.012 ? 0 : value)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let count = min(levels.count, Int(bounds.width / 4))
        guard count > 0, let context = UIGraphicsGetCurrentContext() else { return }
        let step = bounds.width / CGFloat(count)
        if grid?.size != bounds.size {
            let path = CGMutablePath()
            for column in 0..<count {
                for row in -3...3 {
                    let center = CGPoint(x: (CGFloat(column) + 0.5) * step, y: bounds.midY + CGFloat(row * 4))
                    path.addEllipse(in: CGRect(x: center.x - 1.35, y: center.y - 1.35, width: 2.7, height: 2.7))
                }
            }
            grid = (bounds.size, path)
        }
        guard let grid else { return }
        context.addPath(grid.path)
        context.clip()
        color.setFill()
        let fixed = UIAccessibility.isReduceMotionEnabled
        for (column, level) in levels.suffix(count).enumerated() {
            let x = CGFloat(column) * step
            context.setAlpha(0.46 + level * 0.54)
            context.fill(CGRect(x: x, y: bounds.midY - 2, width: step, height: 4))
            for row in 1...3 {
                let strength = fixed ? level : min(1, max(0, level * 3.6 - CGFloat(row - 1)))
                guard strength > 0 else { continue }
                context.setAlpha(strength * (1 - CGFloat(row) * 0.14))
                let dy = CGFloat(row * 4)
                context.fill(CGRect(x: x, y: bounds.midY - dy - 2, width: step, height: 4))
                context.fill(CGRect(x: x, y: bounds.midY + dy - 2, width: step, height: 4))
            }
        }
    }
}

/// Sits above the disabled keys. Its size never depends on the hypothesis.
final class KeyboardPreviewView: UIView {
    private let viewport = UIView()
    private let label = UILabel()
    private let fade = CAGradientLayer()
    private var ink = UIColor.label
    private var transcript: LivePreviewTranscript?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        viewport.clipsToBounds = true
        viewport.isUserInteractionEnabled = false
        label.numberOfLines = 0
        label.isAccessibilityElement = false
        label.lineBreakMode = .byWordWrapping
        label.lineBreakStrategy = []
        fade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
        addSubview(viewport)
        viewport.addSubview(label)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitAccessibilityContrast.self]) {
            (view: KeyboardPreviewView, _: UITraitCollection) in view.render()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(palette: SussurroKeyboardPalette) {
        backgroundColor = palette.popupFill
        ink = palette.keyText
        render()
    }

    func display(_ transcript: LivePreviewTranscript?) {
        guard self.transcript != transcript else { return }
        self.transcript = transcript
        isHidden = transcript?.isEmpty != false
        accessibilityLabel = isHidden ? nil : transcript?.fullText
        render()
    }

    private func render() {
        guard let text = transcript?.windowed(maxCharacters: 768), !text.isEmpty else {
            label.attributedText = nil
            return
        }
        let font = UIFont.preferredFont(forTextStyle: .title3, compatibleWith: traitCollection)
        let line = NSMutableAttributedString(
            string: text.confirmed + text.separatorBetweenParts,
            attributes: [.font: font, .foregroundColor: ink]
        )
        let alpha: CGFloat = traitCollection.accessibilityContrast == .high ? 0.86 : 0.68
        line.append(NSAttributedString(string: text.volatile,
                                       attributes: [.font: font, .foregroundColor: ink.withAlphaComponent(alpha)]))
        label.attributedText = line
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 32, bounds.height > 20 else { viewport.frame = .zero; return }
        viewport.frame = bounds.insetBy(dx: 16, dy: 10)
        let area = viewport.bounds
        let height = ceil(label.sizeThatFits(CGSize(width: area.width, height: .greatestFiniteMagnitude)).height)
        let overflow = max(0, height - area.height)
        label.frame = CGRect(x: 0, y: -overflow, width: area.width, height: height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = area
        fade.locations = [0, NSNumber(value: Double(min(0.18, 14 / area.height))), 1]
        viewport.layer.mask = overflow > 0 && !UIAccessibility.isReduceTransparencyEnabled ? fade : nil
        CATransaction.commit()
    }
}

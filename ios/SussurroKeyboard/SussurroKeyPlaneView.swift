import SussurroCore
import UIKit

@MainActor
protocol SussurroKeyPlaneDelegate: AnyObject {
    var canUndoGlide: Bool { get }
    /// The field a swipe would write to, or nil while it takes only taps.
    var glideTarget: KeyboardDocumentSnapshot? { get }
    /// Whether the next letter starts a word.
    var startsWord: Bool { get }
    func finishGlide(_ path: [CGPoint], centers: [Character: CGPoint], target: KeyboardDocumentSnapshot)
    func keyPlane(_ plane: SussurroKeyPlaneView, didPerform action: SussurroKeyPlaneView.Action)
    /// Diagnostic builds only: why `glideTarget` is nil.
    var glideDiagnosticReason: String { get }
}

extension SussurroKeyPlaneDelegate {
    var glideDiagnosticReason: String { "unknown" }
}

/// Single CoreGraphics multi-touch key plane (architecture adapted from Hex FullKeyboard, MIT):
/// flat iOS 26/27 keycaps, rollover typing, callout magnifier, slide diacritics, spacebar trackpad,
/// backspace repeat + word swipe, 60 ms function-key linger, input clicks and rigid haptics.
final class SussurroKeyPlaneView: UIView {
    enum Action: Equatable {
        case character(String)
        case shift
        case shiftDown
        case shiftUp
        case layerSwitch(KeyboardLayer)
        case globe
        case emoji
        case space
        case returnKey
        case backspace(isRepeat: Bool)
        case deleteWord
        case moveCursor(Int)
        case trackpadBegan
        case trackpadEnded
    }

    enum ShiftState: Equatable {
        case lower
        case upper
        case capsLock
    }

    struct Feedback: Equatable {
        /// `UIDevice.current.playInputClick()` (system honors the user's Keyboard Clicks setting).
        var inputClicks = true
        /// Rigid impact intensity (0.5 / 0.8 / 1.0); `nil` disables haptics (off or no Full Access).
        var hapticIntensity: CGFloat?
        var keyPopups = true
    }

    private enum TouchMode: Equatable {
        case key
        case glide
        case accent
        case trackpad
        case backspaceRepeat
        case backspaceWordSwipe
    }

    private struct TrackedTouch {
        var keyID: Int
        var mode: TouchMode
        var startPoint: CGPoint
        var lastPoint: CGPoint
        var glideTarget: KeyboardDocumentSnapshot?
        /// The touch began right after another letter that was tapped.
        var isInsideWord = false
        var began: TimeInterval = 0
        /// When the finger left the first key.
        var left: TimeInterval?
        var path: [CGPoint] = []
        var travel: CGFloat = 0
        var undidGlide = false
        var committed = false
        var trackpadAccumulatedX: CGFloat = 0
        var wordSwipeAnchorX: CGFloat = 0
        var probe = KeyboardStrokeProbe()
    }

    let timings = KeyboardTimings()
    weak var delegate: SussurroKeyPlaneDelegate?
    /// Receives the raw touch events of the globe key; the controller hands them to `handleInputModeList(from:with:)`
    /// (tap advances to the next keyboard, hold or slide up lists the keyboards).
    var onInputModeListEvent: ((UIEvent) -> Void)?
    /// Overlay view (above strip + plane) that hosts the key and accent callouts.
    weak var calloutHost: UIView? {
        didSet {
            guard let calloutHost else { return }
            calloutHost.addSubview(keyCallout)
            calloutHost.addSubview(accentCallout)
        }
    }

    var feedback = Feedback()

    private(set) var keys: [KeyboardKeyModel] = []
    /// Precomputed normalized letter geometry for `keys`, refreshed only when key frames change.
    private(set) var cachedTouchGeometry: TouchGeometry?
    /// Non-nil only during synchronous delivery of a real finger's `.character` action, carrying the
    /// landing point in view coordinates. Never set for synthetic, slide-to-menu or accent commits.
    private(set) var currentLetterTouchPoint: CGPoint?
    private(set) var currentLetterIsShortTap = false
    private var metrics: KeyboardMetrics?
    private var shiftState: ShiftState = .lower
    private var spaceLabel = ""
    private var returnLabel = ""
    private var returnUsesAction = false
    private(set) var palette: SussurroKeyboardPalette?
    private var language: AppUILanguage = .system

    private struct TextMetricKey: Hashable {
        let text: String
        let fontSize: CGFloat
        let weightRaw: CGFloat
        let maxWidthBucket: Int
    }

    private var tracked: [ObjectIdentifier: TrackedTouch] = [:]
    private var touchTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var lingerTasks: [Int: Task<Void, Never>] = [:]
    private var lingeringKeyIDs: Set<Int> = []
    private var calloutOwner: ObjectIdentifier?
    private var calloutTask: Task<Void, Never>?
    private var accentOwner: ObjectIdentifier?
    private var symbolCache: [String: UIImage] = [:]
    private var textMetricCache: [TextMetricKey: (font: UIFont, size: CGSize)] = [:]
    private var cachedBoldText = UIAccessibility.isBoldTextEnabled
    private var lastRenderSignature: RenderSignature?
    private var lastAccessibilitySignature: AccessibilitySignature?

    private struct AccessibilitySignature: Equatable {
        let keys: [KeyboardKeyModel]
        let shiftState: ShiftState
        let spaceLabel: String
        let returnLabel: String
        let language: AppUILanguage
    }

    private struct RenderSignature: Equatable {
        let accessibility: AccessibilitySignature
        let metrics: KeyboardMetrics
        let returnUsesAction: Bool
        let languageMark: String?
        let showReturnSymbol: Bool
    }

    private let keyCallout = KeyCalloutView()
    private let accentCallout = AccentCalloutView()
    /// The line behind a swiping finger. It has its own layer, so a moving finger never redraws the keys.
    private let trail = CAShapeLayer()
    private lazy var impact = UIImpactFeedbackGenerator(style: .rigid)
    private lazy var selection = UISelectionFeedbackGenerator()

    private static let longPressAccentMS = 320
    private static let spaceTrackpadMS = 450
    private static let backspaceInitialDelayMS = 420
    private static let lingerMS = 60
    private static let calloutLingerMS = 45
    // Measured on recorded swipes, in keys and seconds. “De” and “as” are only one key long.
    private static let swipeDistance: CGFloat = 0.85
    private static let doubtfulSwipeDistance: CGFloat = 1.65
    private static let longestRestBeforeSwipe: TimeInterval = 0.25
    private static let trackpadStep: CGFloat = 9
    private static let wordSwipeStep: CGFloat = 28

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = false
        trail.fillColor = nil
        trail.lineWidth = 5
        trail.lineCap = .round
        trail.lineJoin = .round
        layer.addSublayer(trail)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            resetTouches(reason: "windowRemoved")
        }
    }

    var isTrackpadActive: Bool {
        tracked.values.contains { $0.mode == .trackpad }
    }

    // MARK: Configuration

    func apply(palette: SussurroKeyboardPalette) {
        if self.palette != palette {
            self.palette = palette
            symbolCache.removeAll(keepingCapacity: true)
            if !keyCallout.isHidden { keyCallout.apply(palette: palette) }
            if !accentCallout.isHidden { accentCallout.apply(palette: palette) }
        }
        // Bold Text can change independently of the colors.
        setNeedsDisplay()
    }

    func configure(
        keys: [KeyboardKeyModel],
        metrics: KeyboardMetrics,
        shiftState: ShiftState,
        spaceLabel: String,
        returnLabel: String,
        returnUsesAction: Bool,
        language: AppUILanguage,
        languageMark: String? = nil,
        showReturnSymbol: Bool = false
    ) {
        let a11ySig = AccessibilitySignature(
            keys: keys,
            shiftState: shiftState,
            spaceLabel: spaceLabel,
            returnLabel: returnLabel,
            language: language
        )
        let renderSig = RenderSignature(
            accessibility: a11ySig,
            metrics: metrics,
            returnUsesAction: returnUsesAction,
            languageMark: languageMark,
            showReturnSymbol: showReturnSymbol
        )
        guard renderSig != lastRenderSignature else { return }
        // A late capital only changes labels. The letters stay under the finger.
        let framesChanged = self.keys.map(\.frame) != keys.map(\.frame)
        if framesChanged, tracked.values.contains(where: { $0.mode == .glide }) {
            resetTouches(reason: "keysRebuilt")
        }
        if self.metrics?.isPhoneLandscape != metrics.isPhoneLandscape {
            symbolCache.removeAll(keepingCapacity: true)
            textMetricCache.removeAll(keepingCapacity: true)
        }
        self.keys = keys
        if framesChanged || cachedTouchGeometry == nil {
            cachedTouchGeometry = Self.computeTouchGeometry(for: keys)
        }
        self.metrics = metrics
        self.shiftState = shiftState
        self.spaceLabel = spaceLabel
        self.returnLabel = returnLabel
        self.returnUsesAction = returnUsesAction
        self.language = language
        lastRenderSignature = renderSig
        if a11ySig != lastAccessibilitySignature {
            lastAccessibilitySignature = a11ySig
            keyElements = nil
        }
        setNeedsDisplay()
    }

    func handleMemoryWarning() {
        symbolCache.removeAll()
        textMetricCache.removeAll()
        for task in lingerTasks.values { task.cancel() }
        lingerTasks.removeAll()
        lingeringKeyIDs.removeAll()
    }

    private static func computeTouchGeometry(for keys: [KeyboardKeyModel]) -> TouchGeometry? {
        var viewCenters: [Character: CGPoint] = [:]
        viewCenters.reserveCapacity(26)
        for key in keys {
            guard let label = key.character, label.count == 1,
                  let ch = label.lowercased().first, ch >= "a", ch <= "z" else { continue }
            viewCenters[ch] = CGPoint(x: key.frame.midX, y: key.frame.midY)
        }
        guard viewCenters.count == 26, let q = viewCenters["q"] else { return nil }
        let topRow = viewCenters.values.filter { abs($0.y - q.y) < 1 }.sorted { $0.x < $1.x }
        var gaps: [CGFloat] = []
        gaps.reserveCapacity(topRow.count)
        for pair in zip(topRow, topRow.dropFirst()) {
            let d = pair.1.x - pair.0.x
            if d > 1 { gaps.append(d) }
        }
        gaps.sort()
        guard !gaps.isEmpty else { return nil }
        let pitchW = gaps[gaps.count / 2]
        let pitchH = viewCenters["a"].map { abs($0.y - q.y) > 1 ? abs($0.y - q.y) : pitchW } ?? pitchW
        var pitchCenters: [Character: CGPoint] = [:]
        pitchCenters.reserveCapacity(26)
        for (ch, point) in viewCenters {
            pitchCenters[ch] = CGPoint(x: (point.x - q.x) / pitchW, y: (point.y - q.y) / pitchH)
        }
        return TouchGeometry(centers: pitchCenters, origin: q, pitch: CGSize(width: pitchW, height: pitchH))
    }

    /// Cancels every in-flight touch (e.g. when the recording panel replaces the keys).
    func resetTouches(reason: String) {
        let hadHeldShift = tracked.values.contains { keyModel(withID: $0.keyID)?.kind == .shift }
        if KeyboardDiagnostics.enabled, let glide = tracked.values.first(where: { $0.mode == .glide }) {
            KeyboardDiagnostics.event("glide.drop", "reason=\(reason) id=\(glide.probe.id)")
        }
        for task in touchTasks.values { task.cancel() }
        touchTasks.removeAll()
        for task in lingerTasks.values { task.cancel() }
        lingerTasks.removeAll()
        lingeringKeyIDs.removeAll()
        tracked.removeAll()
        trail.path = nil
        hideKeyCallout()
        hideAccentCallout()
        if hadHeldShift { emit(.shiftUp) }
        setNeedsDisplay()
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard let palette, let metrics, let ctx = UIGraphicsGetCurrentContext() else { return }
        let boldNow = UIAccessibility.isBoldTextEnabled
        if boldNow != cachedBoldText {
            cachedBoldText = boldNow
            textMetricCache.removeAll(keepingCapacity: true)
        }
        let pressed = pressedKeyIDs().union(lingeringKeyIDs)
        defer {
            timings.mark(.frame, since: .launch)
            if !pressed.isEmpty { timings.mark(.feedback, since: .touch) }
        }
        let radius = metrics.keyCornerRadius
        let scale = max(1, contentScaleFactor)
        let trackpadActive = isTrackpadActive
        if trackpadActive { ctx.setAlpha(0.6) }
        for key in keys where key.frame.intersects(rect) {
            let isPressed = pressed.contains(key.id)
            let frame = key.frame
            let x = (frame.minX * scale).rounded()
            let y = (frame.minY * scale).rounded()
            let aligned = CGRect(x: x / scale, y: y / scale,
                                 width: ((frame.maxX * scale).rounded() - x) / scale,
                                 height: ((frame.maxY * scale).rounded() - y) / scale)
            let fill = trackpadActive ? palette.keyFill : fillColor(for: key, pressed: isPressed, palette: palette)
            ctx.setFillColor(fill.cgColor)
            let clampedR = min(radius, min(aligned.width, aligned.height) / 2)
            ctx.addPath(CGPath(roundedRect: aligned, cornerWidth: clampedR, cornerHeight: clampedR, transform: nil))
            ctx.fillPath()
            if !trackpadActive {
                drawLabel(for: key, pressed: isPressed, palette: palette)
            }
        }
    }

    private func drawTrail(_ path: [CGPoint]) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let line = CGMutablePath()
        line.addLines(between: path.suffix(48))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trail.contentsScale = max(1, contentScaleFactor)
        trail.strokeColor = UIColor.systemBlue.withAlphaComponent(UIAccessibility.isReduceTransparencyEnabled ? 1 : 0.62)
            .resolvedColor(with: traitCollection).cgColor
        trail.path = line
        trail.opacity = 1
        CATransaction.commit()
    }

    private func fillColor(for key: KeyboardKeyModel, pressed: Bool, palette: SussurroKeyboardPalette) -> UIColor {
        switch key.kind {
        case .character:
            return pressed ? palette.keyHeldFill : palette.keyFill
        case .space:
            return pressed ? palette.spaceHeldFill : palette.keyFill
        case .returnKey where returnUsesAction:
            return pressed ? palette.actionPressedFill : palette.actionFill
        case .shift where shiftState != .lower:
            return pressed ? palette.functionHeldFill : palette.keyFill
        default:
            return pressed ? palette.functionHeldFill : palette.functionFill
        }
    }

    static func characterFont(_ value: String, landscape: Bool = false) -> UIFont {
        let letter = value.first?.isLetter == true
        return .systemFont(ofSize: landscape ? 19 : (letter ? 23 : 21.5),
                           weight: UIAccessibility.isBoldTextEnabled ? .semibold : .regular)
    }

    private func drawLabel(for key: KeyboardKeyModel, pressed: Bool, palette: SussurroKeyboardPalette) {
        let color = key.kind == .returnKey && returnUsesAction ? palette.actionText : palette.keyText
        switch key.kind {
        case let .character(value):
            let isLetter = value.first?.isLetter ?? false
            drawText(value, in: key.frame, font: Self.characterFont(value, landscape: metrics?.isPhoneLandscape == true),
                     color: color, nudgeUp: isLetter && value.first?.isLowercase == true ? 2 : 1)
        case .shift:
            let name = switch shiftState {
            case .lower: "shift"
            case .upper: "shift.fill"
            case .capsLock: "capslock.fill"
            }
            drawSymbol(name, in: key.frame, color: color)
        case .backspace:
            drawSymbol(pressed ? "delete.left.fill" : "delete.left", in: key.frame, color: color)
        case .globe:
            drawSymbol("globe", in: key.frame, color: color)
        case .emoji:
            drawSymbol("face.smiling", in: key.frame, color: color)
        case let .layerSwitch(layer):
            let label = switch layer {
            case .letters: "ABC"
            case .numbers: "123"
            case .symbols: "#+="
            }
            drawText(label, in: key.frame, font: .systemFont(ofSize: 16, weight: .regular), color: color)
        case .space:
            if let mark = lastRenderSignature?.languageMark {
                let corner = CGRect(x: key.frame.maxX - 47, y: key.frame.maxY - 21, width: 44, height: 18)
                drawText(mark, in: corner, font: .systemFont(ofSize: 11, weight: .medium), color: palette.keyTextMuted)
            } else {
                drawText(spaceLabel, in: key.frame, font: .systemFont(ofSize: 14.5), color: palette.keyTextMuted)
            }
        case .returnKey:
            if lastRenderSignature?.showReturnSymbol == true {
                drawSymbol("return", in: key.frame, color: color)
            } else {
                drawText(returnLabel, in: key.frame, font: .systemFont(ofSize: 16, weight: returnUsesAction ? .semibold : .regular), color: color)
            }
        }
    }

    private func drawText(_ text: String, in frame: CGRect, font: UIFont, color: UIColor, nudgeUp: CGFloat = 0) {
        let maxW = max(1, frame.width - 6)
        let weightRaw: CGFloat = cachedBoldText ? 1 : 0
        let metricKey = TextMetricKey(text: text, fontSize: font.pointSize, weightRaw: weightRaw, maxWidthBucket: Int(maxW.rounded()))
        let drawFont: UIFont
        let size: CGSize
        if let cached = textMetricCache[metricKey] {
            drawFont = cached.font
            size = cached.size
        } else {
            let nsText = text as NSString
            var measured = nsText.size(withAttributes: [.font: font])
            var chosenFont = font
            if measured.width > maxW, measured.width > 0 {
                chosenFont = font.withSize(max(10, font.pointSize * maxW / measured.width))
                measured = nsText.size(withAttributes: [.font: chosenFont])
            }
            if textMetricCache.count > 256 { textMetricCache.removeAll(keepingCapacity: true) }
            textMetricCache[metricKey] = (chosenFont, measured)
            drawFont = chosenFont
            size = measured
        }
        let origin = CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2 - nudgeUp)
        (text as NSString).draw(at: origin, withAttributes: [.font: drawFont, .foregroundColor: color])
    }

    private func drawSymbol(_ name: String, in frame: CGRect, color: UIColor) {
        let image: UIImage?
        if let cached = symbolCache[name] {
            image = cached
        } else {
            let config = UIImage.SymbolConfiguration(pointSize: metrics?.isPhoneLandscape == true ? 18 : 19, weight: .regular)
            let made = UIImage(systemName: name, withConfiguration: config)?
                .withTintColor(color, renderingMode: .alwaysOriginal)
            if let made { symbolCache[name] = made }
            image = made
        }
        guard let image else { return }
        let size = image.size
        image.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height))
    }

    private func pressedKeyIDs() -> Set<Int> {
        var ids: Set<Int> = []
        for touch in tracked.values {
            switch touch.mode {
            case .key, .backspaceRepeat, .backspaceWordSwipe:
                if !touch.committed || isFunctionKey(touch.keyID) {
                    ids.insert(touch.keyID)
                }
            case .accent:
                ids.insert(touch.keyID)
            case .trackpad, .glide:
                break
            }
        }
        return ids
    }

    private func keyModel(withID id: Int) -> KeyboardKeyModel? {
        if keys.indices.contains(id), keys[id].id == id {
            return keys[id]
        }
        return keys.first(where: { $0.id == id })
    }

    private func isFunctionKey(_ id: Int) -> Bool {
        keyModel(withID: id)?.isFunction ?? false
    }

    // MARK: Touches

    private func invalidateKey(_ key: KeyboardKeyModel) {
        setNeedsDisplay(key.frame.insetBy(dx: -1, dy: -2))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !isTrackpadActive else { return }
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            let point = touch.location(in: self)
            let id = ObjectIdentifier(touch)
            // Writing the previous letter can take longer than a frame. The finger must not wait for that.
            if SussurroKeyboardLayout.key(at: point, in: keys) != nil { playKeyFeedback() }
            finishTouches(before: touch)
            timings.begin(.touch)
            // Space and layer switches can synchronously replace the entire key map.
            guard let key = SussurroKeyboardLayout.key(at: point, in: keys) else { continue }

            var record = TrackedTouch(keyID: key.id, mode: .key, startPoint: point, lastPoint: point)
            switch key.kind {
            case .shift:
                record.committed = true
                emit(.shiftDown)
            case .backspace:
                record.mode = .backspaceRepeat
                record.committed = true
                record.undidGlide = delegate?.canUndoGlide == true
                emit(.backspace(isRepeat: false))
                scheduleBackspaceRepeat(for: id)
            case .space:
                scheduleTrackpad(for: id)
            case let .character(value):
                // The thumb may still be on Space or hold Shift.
                record.began = touch.timestamp
                let isAlone = touches.count == 1 && tracked.values.allSatisfy { keyModel(withID: $0.keyID)?.kind == .shift }
                if isAlone, value.first?.isLetter == true, let target = delegate?.glideTarget {
                    record.glideTarget = target
                    record.isInsideWord = delegate?.startsWord == false
                    record.path = [point]
                }
                if KeyboardDiagnostics.enabled, value.first?.isLetter == true {
                    record.probe.id = KeyboardDiagnostics.beginStroke()
                    record.probe.began = touch.timestamp
                    if record.glideTarget == nil {
                        record.probe.unarmed = isAlone ? delegate?.glideDiagnosticReason ?? "noDelegate" : "multiTouch"
                    } else if KeyboardDiagnostics.practiceActive {
                        record.probe.capture = true
                        record.probe.raw = [point]
                    }
                }
                showKeyCallout(for: key, owner: id)
                if accentVariants(for: value) != nil {
                    scheduleAccent(for: id)
                }
            case .layerSwitch, .globe, .emoji, .returnKey:
                break
            }
            tracked[id] = record
            invalidateKey(key)
            if key.kind == .globe, let event { onInputModeListEvent?(event) }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard var record = tracked[id] else { continue }
            if let event, keyModel(withID: record.keyID)?.kind == .globe { onInputModeListEvent?(event) }
            let point = touch.location(in: self)
            if KeyboardDiagnostics.enabled, record.probe.id != 0 {
                record.probe.moves += 1
                let samples = event?.coalescedTouches(for: touch) ?? []
                record.probe.coalesced += samples.count
                record.probe.maxDistance = max(record.probe.maxDistance,
                                               hypot(point.x - record.startPoint.x, point.y - record.startPoint.y))
                if record.probe.capture, record.probe.raw.count < 2048 {
                    record.probe.raw += samples.map { $0.location(in: self) }
                }
            }
            switch record.mode {
            case .key, .glide:
                // A fast finger turns between two frames. The screen reports those points too.
                if !trackGlide(&record, id: id, samples: (event?.coalescedTouches(for: touch) ?? []) + [touch]) {
                    handleKeyDrag(&record, id: id, point: point)
                }
            case .accent:
                if let host = calloutHost, accentCallout.updateSelection(forHostPoint: convert(point, to: host)) {
                    selectionTick()
                }
            case .trackpad:
                record.trackpadAccumulatedX += point.x - record.lastPoint.x
                while record.trackpadAccumulatedX >= Self.trackpadStep {
                    record.trackpadAccumulatedX -= Self.trackpadStep
                    emit(.moveCursor(1))
                    selectionTick()
                }
                while record.trackpadAccumulatedX <= -Self.trackpadStep {
                    record.trackpadAccumulatedX += Self.trackpadStep
                    emit(.moveCursor(-1))
                    selectionTick()
                }
            case .backspaceRepeat:
                if record.startPoint.x - point.x > 24 {
                    touchTasks[id]?.cancel()
                    touchTasks[id] = nil
                    record.mode = .backspaceWordSwipe
                    record.wordSwipeAnchorX = point.x
                    if !record.undidGlide {
                        emit(.deleteWord)
                        playKeyFeedback()
                    }
                }
            case .backspaceWordSwipe:
                while record.wordSwipeAnchorX - point.x >= Self.wordSwipeStep {
                    record.wordSwipeAnchorX -= Self.wordSwipeStep
                    emit(.deleteWord)
                    playKeyFeedback()
                }
            }
            record.lastPoint = point
            tracked[id] = record
        }
    }

    /// Turns a tap into a swipe once the finger is far enough from its start. After that only one word can come of it.
    private func trackGlide(_ record: inout TrackedTouch, id: ObjectIdentifier, samples: [UITouch]) -> Bool {
        guard !record.committed, record.glideTarget != nil, var previous = record.path.last,
              let width = keys.first?.frame.width, let metrics else { return false }
        // In landscape and on an iPad the next row is closer than the next key in the same row, so each direction has its own scale.
        let toNextKey = width + metrics.gap, toNextRow = min(toNextKey, metrics.keyHeight + metrics.rowGap)
        // After a slow frame the finger can be back at its first key, as in “obrigado”.
        var reach: CGFloat = 0
        for sample in samples {
            let point = sample.location(in: self)
            let fromStart = hypot((point.x - record.startPoint.x) / toNextKey, (point.y - record.startPoint.y) / toNextRow)
            reach = max(reach, fromStart)
            if fromStart > 0.4, record.left == nil { record.left = sample.timestamp }
            let distance = hypot(point.x - previous.x, point.y - previous.y)
            guard distance >= 3, record.path.count < 2048 else { continue }
            record.path.append(point)
            record.travel += distance
            previous = point
        }
        if record.mode != .glide {
            guard let left = record.left else { return false }
            // Inside a word a short slide is a sloppy tap. After a wait for the popup it corrects one.
            let isDoubtful = record.isInsideWord || left - record.began > Self.longestRestBeforeSwipe
            guard reach > (isDoubtful ? Self.doubtfulSwipeDistance : Self.swipeDistance) else { return false }
            record.mode = .glide
            timings.begin(.movement)
            touchTasks.removeValue(forKey: id)?.cancel()
            if calloutOwner == id { hideKeyCallout() }
            if let key = keyModel(withID: record.keyID) { invalidateKey(key) }
            KeyboardDiagnostics.event("glide.promoted", "id=\(record.probe.id) samples=\(record.path.count)"
                + " travelKeys=\(KeyboardDiagnostics.number(record.travel / width))")
        }
        drawTrail(record.path)
        return true
    }

    private func finishGlide(_ record: TrackedTouch, at point: CGPoint, time: TimeInterval) {
        trail.opacity = 0
        guard let target = record.glideTarget else { return }
        // A quick finger flies a little past the top row. Farther off the keys it cancels the swipe, like a tap.
        let margin = max(20, (metrics?.keyHeight ?? 0) / 2)
        guard bounds.insetBy(dx: -margin, dy: -margin).contains(point) else {
            return KeyboardDiagnostics.event("glide.drop", "reason=liftOutside id=\(record.probe.id)")
        }
        var centers: [Character: CGPoint] = [:]
        for key in keys {
            guard let letter = key.character?.lowercased().first, letter.isLetter else { continue }
            centers[letter] = CGPoint(x: key.frame.midX, y: key.frame.midY)
        }
        if KeyboardDiagnostics.enabled {
            logLift(record, at: point, time: time, centers: centers)
        }
        delegate?.finishGlide(record.path + [point], centers: centers, target: target)
    }

    /// Stroke statistics in every field; coordinates only from the practice field.
    private func logLift(_ record: TrackedTouch, at point: CGPoint, time: TimeInterval, centers: [Character: CGPoint]) {
        let width = keys.first?.frame.width ?? 1
        let ms = Int(((time - record.probe.began) * 1000).rounded())
        KeyboardDiagnostics.event("glide.lift", "id=\(record.probe.id) ms=\(ms) moves=\(record.probe.moves)"
            + " coalesced=\(record.probe.coalesced) samples=\(record.path.count + 1)"
            + " travelKeys=\(KeyboardDiagnostics.number(record.travel / width)) capture=\(record.probe.capture)")
        guard record.probe.capture, KeyboardDiagnostics.practiceActive else { return }
        KeyboardDiagnostics.chunked("trace.path", "id=\(record.probe.id) \(KeyboardDiagnostics.points(record.path + [point]))")
        KeyboardDiagnostics.chunked("trace.raw", "id=\(record.probe.id) \(KeyboardDiagnostics.points(record.probe.raw + [point]))")
        let keyHeight = keys.first?.frame.height ?? 0
        let layout = centers.sorted { $0.key < $1.key }
            .map { "\($0.key)=" + String(format: "%.1f,%.1f", $0.value.x, $0.value.y) }.joined(separator: " ")
        KeyboardDiagnostics.chunked("trace.keys", "id=\(record.probe.id) w=\(KeyboardDiagnostics.number(width))"
            + " h=\(KeyboardDiagnostics.number(keyHeight)) bounds=\(KeyboardDiagnostics.number(bounds.width))x"
            + "\(KeyboardDiagnostics.number(bounds.height)) \(layout)")
    }

    /// A letter touch that travelled more than one key but committed at most one letter.
    private func logUnpromoted(_ record: TrackedTouch, outcome: String) {
        guard KeyboardDiagnostics.enabled, record.probe.id != 0,
              let width = keys.first?.frame.width, record.probe.maxDistance > width else { return }
        let reason = record.probe.unarmed.map { "notArmed why=\($0)" } ?? "notPromoted"
        KeyboardDiagnostics.event("stroke.notGlide", "id=\(record.probe.id) reason=\(reason) outcome=\(outcome)"
            + " maxKeys=\(KeyboardDiagnostics.number(record.probe.maxDistance / width))"
            + " travelKeys=\(KeyboardDiagnostics.number(record.travel / width)) offPlane=\(record.committed)")
    }

    /// Follows a finger that slides off its key: to another letter, into the cursor trackpad or away from the keys.
    private func handleKeyDrag(_ record: inout TrackedTouch, id: ObjectIdentifier, point: CGPoint) {
        guard !record.committed, let current = keyModel(withID: record.keyID) else { return }
        switch current.kind {
        case .space:
            guard abs(point.x - record.startPoint.x) > 12 else { return }
            touchTasks.removeValue(forKey: id)?.cancel()
            record.mode = .trackpad
            record.trackpadAccumulatedX = 0
            enterTrackpad()
        case .character:
            guard bounds.insetBy(dx: -20, dy: -20).contains(point) else {
                record.committed = true
                touchTasks.removeValue(forKey: id)?.cancel()
                if calloutOwner == id { hideKeyCallout() }
                return invalidateKey(current)
            }
            guard let target = SussurroKeyboardLayout.key(at: point, in: keys),
                  target.id != current.id, case let .character(value) = target.kind else { return }
            record.keyID = target.id
            touchTasks.removeValue(forKey: id)?.cancel()
            showKeyCallout(for: target, owner: id)
            if accentVariants(for: value) != nil { scheduleAccent(for: id) }
            invalidateKey(current)
            invalidateKey(target)
        case .layerSwitch, .globe, .emoji, .returnKey:
            // Sliding well off a function key cancels it (Apple behavior).
            guard !current.hitFrame.insetBy(dx: -20, dy: -20).contains(point) else { return }
            record.committed = true
            invalidateKey(current)
        case .shift, .backspace:
            return
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            touchTasks[id]?.cancel()
            touchTasks[id] = nil
            guard var record = tracked.removeValue(forKey: id) else { continue }
            timings.begin(.lift)
            if record.mode == .glide { timings.mark(.lifted, since: .movement) }
            // A delayed turn can bring the entire stroke with the lift.
            if record.mode == .key || record.mode == .glide,
               record.glideTarget != nil, let samples = event?.coalescedTouches(for: touch), !samples.isEmpty {
                _ = trackGlide(&record, id: id, samples: samples)
            }
            let key = keyModel(withID: record.keyID)
            if record.mode != .glide, let key { invalidateKey(key) }
            let isGlobe = key?.kind == .globe && onInputModeListEvent != nil
            if isGlobe, let event { onInputModeListEvent?(event) }

            switch record.mode {
            case .glide:
                finishGlide(record, at: touch.location(in: self), time: touch.timestamp)
            case .key:
                logUnpromoted(record, outcome: record.committed ? "none" : "tap")
                if key?.kind == .shift {
                    emit(.shiftUp)
                } else if !record.committed, let key, !isGlobe,
                   bounds.insetBy(dx: -20, dy: -20).contains(touch.location(in: self)) {
                    commit(key, point: touch.location(in: self), duration: touch.timestamp - record.began)
                }
                if calloutOwner == id { hideKeyCallout(lingers: true) }
                if let key, key.isFunction || key.kind == .space, keyModel(withID: key.id)?.kind == key.kind {
                    linger(key.id)
                }
            case .accent:
                logUnpromoted(record, outcome: accentCallout.selectedVariant == nil ? "accentNone" : "accent")
                if let variant = accentCallout.selectedVariant {
                    emit(.character(variant))
                }
                hideAccentCallout()
            case .trackpad:
                if !isTrackpadActive {
                    setNeedsDisplay()
                    emit(.trackpadEnded)
                }
            case .backspaceRepeat, .backspaceWordSwipe:
                if let key { linger(key.id) }
            }
        }
        // Each impact lets the Taptic Engine rest. Wake it for the next key.
        if allowsHaptics() { impact.prepare() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        let hadTrackpad = isTrackpadActive
        for touch in touches {
            let id = ObjectIdentifier(touch)
            touchTasks[id]?.cancel()
            touchTasks[id] = nil
            if let event, let record = tracked[id], keyModel(withID: record.keyID)?.kind == .globe {
                onInputModeListEvent?(event)
            }
            if KeyboardDiagnostics.enabled, let record = tracked[id], record.probe.id != 0 {
                if record.mode == .glide {
                    KeyboardDiagnostics.event("glide.drop", "reason=touchCancelled id=\(record.probe.id)")
                } else {
                    logUnpromoted(record, outcome: "cancelled")
                }
            }
            if let removed = tracked.removeValue(forKey: id) {
                if removed.mode == .glide { trail.opacity = 0 }
                if keyModel(withID: removed.keyID)?.kind == .shift { emit(.shiftUp) }
            }
            if calloutOwner == id { hideKeyCallout() }
            if accentOwner == id { hideAccentCallout() }
        }
        if hadTrackpad, !isTrackpadActive {
            emit(.trackpadEnded)
        }
        setNeedsDisplay()
    }

    /// A new finger completes the previous tap or swipe before choosing its own key.
    private func finishTouches(before new: UITouch) {
        for (id, record) in tracked where record.mode == .glide {
            tracked.removeValue(forKey: id)
            finishGlide(record, at: record.lastPoint, time: new.timestamp)
        }
        for (id, record) in tracked where id != ObjectIdentifier(new) && record.mode == .key && !record.committed {
            guard let key = keyModel(withID: record.keyID) else { continue }
            switch key.kind {
            case .character, .space, .layerSwitch:
                touchTasks.removeValue(forKey: id)?.cancel()
                tracked.removeValue(forKey: id)
                invalidateKey(key)
                if calloutOwner == id { hideKeyCallout() }
                commit(key, point: record.lastPoint)
            default:
                continue
            }
        }
    }

    private func commit(_ key: KeyboardKeyModel, point: CGPoint? = nil, duration: TimeInterval? = nil) {
        switch key.kind {
        case let .character(value):
            if let point, value.count == 1, let lower = value.lowercased().first, lower >= "a", lower <= "z" {
                currentLetterTouchPoint = point
                currentLetterIsShortTap = duration.map { $0 > 0 && $0 <= Self.longestRestBeforeSwipe } ?? false
            } else {
                currentLetterTouchPoint = nil
            }
            defer {
                currentLetterTouchPoint = nil
                currentLetterIsShortTap = false
            }
            emit(.character(value))
        case .space: emit(.space)
        case .returnKey: emit(.returnKey)
        case let .layerSwitch(layer): emit(.layerSwitch(layer))
        case .globe: emit(.globe)
        case .emoji: emit(.emoji)
        case .shift: emit(.shift)
        case .backspace: emit(.backspace(isRepeat: false))
        }
    }

    private func emit(_ action: Action) {
        delegate?.keyPlane(self, didPerform: action)
    }

    // MARK: Long-press behaviors

    private func accentVariants(for value: String) -> [String]? {
        KeyboardLayoutEngine.accentVariants[value]
    }

    private func scheduleAccent(for id: ObjectIdentifier) {
        touchTasks[id]?.cancel()
        touchTasks[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.longPressAccentMS))
            guard !Task.isCancelled, let plane = self else { return }
            plane.enterAccentMode(for: id)
        }
    }

    private func enterAccentMode(for id: ObjectIdentifier) {
        guard var record = tracked[id], record.mode == .key, !record.committed,
              let key = keyModel(withID: record.keyID),
              case let .character(value) = key.kind,
              let variants = accentVariants(for: value),
              let host = calloutHost,
              let palette else {
            return
        }
        hideKeyCallout()
        record.mode = .accent
        tracked[id] = record
        accentOwner = id
        accentCallout.show(
            variants: [value] + variants,
            keyFrame: convert(key.frame, to: host),
            hostBounds: host.bounds,
            palette: palette
        )
        selectionTick()
        setNeedsDisplay()
    }

    private func scheduleTrackpad(for id: ObjectIdentifier) {
        touchTasks[id]?.cancel()
        touchTasks[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.spaceTrackpadMS))
            guard !Task.isCancelled, let plane = self,
                  var record = plane.tracked[id], record.mode == .key, !record.committed else { return }
            record.mode = .trackpad
            record.trackpadAccumulatedX = 0
            plane.tracked[id] = record
            plane.enterTrackpad()
        }
    }

    private func enterTrackpad() {
        hideKeyCallout()
        setNeedsDisplay()
        if let intensity = feedback.hapticIntensity {
            impact.impactOccurred(intensity: intensity)
        }
        emit(.trackpadBegan)
    }

    private func scheduleBackspaceRepeat(for id: ObjectIdentifier) {
        touchTasks[id]?.cancel()
        touchTasks[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.backspaceInitialDelayMS))
            var repeats = 0
            while !Task.isCancelled {
                guard let plane = self, plane.tracked[id]?.mode == .backspaceRepeat else { return }
                plane.emit(.backspace(isRepeat: true))
                plane.playKeyFeedback()
                repeats += 1
                try? await Task.sleep(for: .milliseconds(repeats > 18 ? 50 : 85))
            }
        }
    }

    private func linger(_ keyID: Int) {
        lingerTasks[keyID]?.cancel()
        lingeringKeyIDs.insert(keyID)
        lingerTasks[keyID] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.lingerMS))
            guard !Task.isCancelled, let plane = self else { return }
            plane.lingerTasks.removeValue(forKey: keyID)
            plane.lingeringKeyIDs.remove(keyID)
            if let key = plane.keyModel(withID: keyID) { plane.invalidateKey(key) }
        }
    }

    // MARK: Callouts

    private func showKeyCallout(for key: KeyboardKeyModel, owner: ObjectIdentifier) {
        guard feedback.keyPopups,
              let metrics, !metrics.isPad,
              let host = calloutHost,
              let palette,
              let value = key.character else {
            return
        }
        calloutOwner = owner
        calloutTask?.cancel()
        keyCallout.show(text: value, keyFrame: convert(key.frame, to: host), hostBounds: host.bounds, palette: palette)
        host.bringSubviewToFront(keyCallout)
    }

    /// A quick tap is over before the eye sees which key it hit, so its popup stays a few frames longer.
    private func hideKeyCallout(lingers: Bool = false) {
        calloutOwner = nil
        calloutTask?.cancel()
        guard lingers else { return keyCallout.hide() }
        calloutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.calloutLingerMS))
            if !Task.isCancelled { self?.keyCallout.hide() }
        }
    }

    private func hideAccentCallout() {
        accentOwner = nil
        accentCallout.hide()
    }

    // MARK: Feedback

    func allowsHaptics() -> Bool {
        feedback.hapticIntensity != nil
    }

    private func playKeyFeedback() {
        if feedback.inputClicks {
            UIDevice.current.playInputClick()
        }
        if let intensity = feedback.hapticIntensity {
            impact.impactOccurred(intensity: intensity)
        }
    }

    private func selectionTick() {
        guard allowsHaptics() else { return }
        selection.selectionChanged()
    }

    // MARK: Accessibility

    private var keyElements: [KeyAccessibilityElement]?

    /// Made on demand: a new capital changes every label, but few people have an assistive app that reads them.
    override var accessibilityElements: [Any]? {
        get {
            if keyElements == nil { keyElements = makeKeyElements() }
            return keyElements
        }
        set {}
    }

    private func makeKeyElements() -> [KeyAccessibilityElement] {
        keys.map { key in
            let element = KeyAccessibilityElement(accessibilityContainer: self)
            element.accessibilityFrameInContainerSpace = key.frame
            element.accessibilityLabel = accessibilityLabel(for: key)
            element.accessibilityTraits = .keyboardKey
            element.onActivate = { [weak self] in
                guard let self else { return }
                self.playKeyFeedback()
                self.commit(key)
            }
            return element
        }
    }

    private func accessibilityLabel(for key: KeyboardKeyModel) -> String {
        let pt = language.resolvedIsPortuguese
        switch key.kind {
        case let .character(value): return value
        case .shift:
            if shiftState == .capsLock { return pt ? "Maiúsculas fixas" : "Caps Lock" }
            return pt ? "Maiúsculas" : "Shift"
        case .backspace: return pt ? "Apagar" : "Delete"
        case .globe: return pt ? "Próximo teclado" : "Next keyboard"
        case .emoji: return "Emoji"
        case .layerSwitch(.letters): return pt ? "Letras" : "Letters"
        case .layerSwitch(.numbers): return pt ? "Números" : "Numbers"
        case .layerSwitch(.symbols): return pt ? "Símbolos" : "Symbols"
        case .space: return spaceLabel
        case .returnKey: return returnLabel
        }
    }
}

private final class KeyAccessibilityElement: UIAccessibilityElement {
    var onActivate: (() -> Void)?

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }
}

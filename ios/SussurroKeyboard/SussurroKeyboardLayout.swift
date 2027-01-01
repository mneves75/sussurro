import CoreGraphics
import Foundation

/// Apple-calibrated iOS 26/27 keyboard measurements (adapted from Hex `KeyboardMetrics`, MIT).
struct KeyboardMetrics: Equatable, Sendable {
    static let padClearance: CGFloat = 44.0

    let keyCornerRadius: CGFloat = 8.5
    var side: CGFloat
    var gap: CGFloat
    var rowGap: CGFloat
    var keyHeight: CGFloat
    var stripHeight: CGFloat
    var stripTop: CGFloat
    var stripBottom: CGFloat
    var keysBottom: CGFloat
    var topClearance: CGFloat
    var isPhoneLandscape: Bool
    var isPad: Bool

    struct Environment: Equatable, Sendable {
        var isPad: Bool
        var isFloating: Bool
        var isLandscape: Bool
        var containerWidth: CGFloat
        var screenMaxDimension: CGFloat
        var systemMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        var systemMinorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.minorVersion
    }

    static func resolve(_ env: Environment) -> KeyboardMetrics {
        if env.isPad {
            if env.isFloating {
                return KeyboardMetrics(
                    side: 4, gap: 6, rowGap: 16, keyHeight: 38.25,
                    stripHeight: 44, stripTop: 0, stripBottom: 0, keysBottom: 6,
                    topClearance: 0, isPhoneLandscape: false, isPad: true
                )
            }
            let keyHeight: CGFloat
            let gap: CGFloat
            let rowGap: CGFloat
            if env.isLandscape {
                keyHeight = env.containerWidth >= 1300 ? 79 : 74
                gap = 13
                rowGap = 11
            } else {
                keyHeight = env.containerWidth >= 900 ? 61.17 : 55.5
                gap = 11
                rowGap = 9
            }
            return KeyboardMetrics(
                side: 6, gap: gap, rowGap: rowGap, keyHeight: keyHeight,
                stripHeight: 44, stripTop: 0, stripBottom: 8, keysBottom: 8,
                topClearance: padClearance, isPhoneLandscape: false, isPad: true
            )
        }
        if env.isLandscape {
            return KeyboardMetrics(
                side: 56, gap: 6, rowGap: 8, keyHeight: 32,
                stripHeight: 44, stripTop: 0, stripBottom: 4, keysBottom: 3,
                topClearance: 0, isPhoneLandscape: true, isPad: false
            )
        }
        let isHomeButtonPhone = env.screenMaxDimension > 0 && env.screenMaxDimension < 700
        let isLarge = env.screenMaxDimension >= 900
        // Folded iPhone Duo cover screen (466 pt): iOS 27.3+ narrows outer keys to 18.5 pt inset (Hex #4871).
        let isDuoCover = env.containerWidth >= 450 && env.containerWidth <= 475
        let usesNarrowDuoInset = isDuoCover && (env.systemMajorVersion > 27 || (env.systemMajorVersion == 27 && env.systemMinorVersion >= 3))
        let side: CGFloat = usesNarrowDuoInset ? 18.5 : 6.5
        let keyHeight: CGFloat = isHomeButtonPhone ? 42 : (isLarge ? 45 : 43)
        let rowGap: CGFloat = isHomeButtonPhone ? 10 : 11
        return KeyboardMetrics(
            side: side, gap: 6, rowGap: rowGap, keyHeight: keyHeight,
            stripHeight: 44, stripTop: 0, stripBottom: 8, keysBottom: isLarge ? 2 : 0,
            topClearance: 0, isPhoneLandscape: false, isPad: false
        )
    }

    /// Height of the key plane (includes `stripBottom` as its top inset so the gap under the strip still hits row 1).
    func keyPlaneHeight(rowCount: Int) -> CGFloat {
        guard rowCount > 0 else { return stripBottom + keysBottom }
        return stripBottom
            + CGFloat(rowCount) * keyHeight
            + CGFloat(rowCount - 1) * rowGap
            + keysBottom
    }

    func totalHeight(rowCount: Int) -> CGFloat {
        topClearance + stripTop + stripHeight + keyPlaneHeight(rowCount: rowCount)
    }
}

enum KeyboardLayer: Equatable, Sendable {
    case letters
    case numbers
    case symbols
}

struct KeyboardKeyModel: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case character(String)
        case shift
        case backspace
        case layerSwitch(KeyboardLayer)
        case globe
        case emoji
        case space
        case returnKey
    }

    let id: Int
    let kind: Kind
    /// Raw label from `KeyboardLayoutEngine.rowsForCurrentPlane` (e.g. "q", "⇧", "123", "space").
    let rawLabel: String
    let row: Int
    var frame: CGRect
    var hitFrame: CGRect

    var isFunction: Bool {
        switch kind {
        case .character, .space: false
        case .shift, .backspace, .layerSwitch, .globe, .emoji, .returnKey: true
        }
    }

    var character: String? {
        if case let .character(value) = kind { return value }
        return nil
    }

    static func kind(forRawLabel raw: String) -> Kind {
        switch raw {
        case "⇧", "⇪": .shift
        case "⌫": .backspace
        case "123": .layerSwitch(.numbers)
        case "#+=": .layerSwitch(.symbols)
        case "ABC": .layerSwitch(.letters)
        case "🌐": .globe
        case "😀": .emoji
        case "space": .space
        case "return": .returnKey
        default: .character(raw)
        }
    }
}

/// Pure geometry: turns label rows into key frames + edge-expanded hit frames (no UIKit, no isolation).
enum SussurroKeyboardLayout {
    static func layoutKeys(
        rows: [[String]],
        width: CGFloat,
        metrics m: KeyboardMetrics,
        showGlobe: Bool
    ) -> [KeyboardKeyModel] {
        let filteredRows = rows.map { row in showGlobe ? row : row.filter { $0 != "🌐" } }
        guard width > 0, !filteredRows.isEmpty else { return [] }

        let unit = max(1, (width - 2 * m.side - 9 * m.gap) / 10)
        let column = unit + m.gap
        let planeHeight = m.keyPlaneHeight(rowCount: filteredRows.count)
        var keys: [KeyboardKeyModel] = []
        var nextID = 0

        for (rowIndex, row) in filteredRows.enumerated() {
            let y = m.stripBottom + CGFloat(rowIndex) * (m.keyHeight + m.rowGap)
            let kinds = row.map { KeyboardKeyModel.kind(forRawLabel: $0) }
            let frames: [CGRect]

            if kinds.contains(.space) {
                frames = bottomRowFrames(kinds: kinds, y: y, column: column, metrics: m)
            } else if kinds.count >= 3, isEdgeFunction(kinds.first), kinds.last == .backspace {
                frames = flankedRowFrames(count: kinds.count, y: y, unit: unit, width: width, metrics: m)
            } else {
                let count = CGFloat(kinds.count)
                let span = count * unit + max(0, count - 1) * m.gap
                var x = (width - span) / 2
                frames = kinds.map { _ in
                    defer { x += unit + m.gap }
                    return CGRect(x: x, y: y, width: unit, height: m.keyHeight)
                }
            }

            let isFirstRow = rowIndex == 0
            let isLastRow = rowIndex == filteredRows.count - 1
            for (i, frame) in frames.enumerated() {
                let minX = i == 0 ? 0 : (frames[i - 1].maxX + frame.minX) / 2
                let maxX = i == frames.count - 1 ? width : (frame.maxX + frames[i + 1].minX) / 2
                let minY = isFirstRow ? 0 : frame.minY - m.rowGap / 2
                let maxY = isLastRow ? planeHeight : frame.maxY + m.rowGap / 2
                keys.append(KeyboardKeyModel(
                    id: nextID,
                    kind: kinds[i],
                    rawLabel: row[i],
                    row: rowIndex,
                    frame: frame,
                    hitFrame: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                ))
                nextID += 1
            }
        }
        return keys
    }

    /// Nearest-key fallback so a touch landing in any residual gap never misses.
    static func key(at point: CGPoint, in keys: [KeyboardKeyModel]) -> KeyboardKeyModel? {
        if let hit = keys.first(where: { $0.hitFrame.contains(point) }) {
            return hit
        }
        return keys.min { a, b in
            distanceSquared(point, a.frame) < distanceSquared(point, b.frame)
        }
    }

    private static func distanceSquared(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return dx * dx + dy * dy
    }

    private static func isEdgeFunction(_ kind: KeyboardKeyModel.Kind?) -> Bool {
        switch kind {
        case .shift, .layerSwitch: true
        default: false
        }
    }

    /// Shift/⌫ (or #+=/123 and ⌫) flanking a centered middle span equal to 7 letter keys.
    private static func flankedRowFrames(
        count: Int,
        y: CGFloat,
        unit: CGFloat,
        width: CGFloat,
        metrics m: KeyboardMetrics
    ) -> [CGRect] {
        let middleCount = CGFloat(count - 2)
        let middleSpan = 7 * unit + 6 * m.gap
        let middleKeyWidth = (middleSpan - (middleCount - 1) * m.gap) / middleCount
        let sideArea = (width - 2 * m.side - middleSpan) / 2
        let functionWidth = max(unit, min(unit * 1.4, sideArea - m.gap))
        var frames: [CGRect] = [CGRect(x: m.side, y: y, width: functionWidth, height: m.keyHeight)]
        var x = (width - middleSpan) / 2
        for _ in 0..<(count - 2) {
            frames.append(CGRect(x: x, y: y, width: middleKeyWidth, height: m.keyHeight))
            x += middleKeyWidth + m.gap
        }
        frames.append(CGRect(x: width - m.side - functionWidth, y: y, width: functionWidth, height: m.keyHeight))
        return frames
    }

    /// 10-column bottom row: 123/ABC, globe, optional emoji, wide space, return (or the compact
    /// Dictation Bar utility row: globe, space, ⌫, return).
    private static func bottomRowFrames(
        kinds: [KeyboardKeyModel.Kind],
        y: CGFloat,
        column: CGFloat,
        metrics m: KeyboardMetrics
    ) -> [CGRect] {
        let hasCompanionKeys = kinds.contains(.globe) || kinds.contains(.emoji)
        var weights: [CGFloat] = kinds.map { kind in
            switch kind {
            case .layerSwitch: hasCompanionKeys ? 1.25 : 2.5
            case .globe, .emoji: 1.25
            case .backspace: 1.5
            case .returnKey: 2.5
            case .space: 0
            default: 1.0
            }
        }
        let fixed = weights.reduce(0, +)
        let spaceCount = CGFloat(kinds.filter { $0 == .space }.count)
        let spaceWeight = spaceCount > 0 ? max(2, (10 - fixed) / spaceCount) : 0
        weights = zip(kinds, weights).map { $0 == .space ? spaceWeight : $1 }

        var x = m.side
        return weights.map { weight in
            let w = weight * column - m.gap
            defer { x += w + m.gap }
            return CGRect(x: x, y: y, width: w, height: m.keyHeight)
        }
    }
}

import Foundation
import SussurroCore
import UIKit

/// Presentation only. Capture and handoff remain owned by the keyboard controller.
enum KeyboardVoiceStatus: Equatable {
    case ready, warm, needsAccess, degraded, starting, recording, transcribing

    static func badge(for language: SupportedLanguage) -> String {
        language == .pt ? "PT-BR" : language.shortBadge
    }

    var capturing: Bool { self == .starting || self == .recording }
    var occupiesStrip: Bool { capturing || self == .transcribing }

    func title(in language: AppUILanguage) -> String {
        switch self {
        case .ready, .warm: L10n.readyPill(language)
        case .needsAccess: language.resolvedIsPortuguese ? "Ativar voz" : "Enable voice"
        case .degraded: language.resolvedIsPortuguese ? "Modo limitado" : "Limited mode"
        case .starting: L10n.startingStatus(language)
        case .recording: L10n.recordingPill(language)
        case .transcribing: L10n.transcribingPill(language)
        }
    }

    func action(in language: AppUILanguage) -> String? {
        guard self != .transcribing else { return nil }
        return capturing ? L10n.stopCTA(language) : L10n.dictateCTA(language)
    }
}

/// Keep the voice target stationary through a tap or a push-to-talk gesture.
struct KeyboardVoiceLayout {
    let action, cancel, dot, title, middle, language: CGRect

    init(size: CGSize, capturing: Bool, titleWidth: CGFloat, showsHistory: Bool = false) {
        let width = size.width
        let height = size.height
        let actionWidth = min(width, min(108, max(76, (width * 0.25).rounded())))
        action = CGRect(x: width - actionWidth, y: 0, width: actionWidth, height: height)
        let badgeWidth = min(action.minX, min(72, max(48, (width * 0.16).rounded())))
        language = CGRect(x: action.minX - badgeWidth, y: 0, width: badgeWidth, height: height)
        cancel = CGRect(x: 0, y: 0, width: capturing ? 44 : 0, height: height)
        let diameter: CGFloat = width < 350 ? 8 : 10
        let leading: CGFloat = capturing ? cancel.maxX + 2 : (width < 350 ? 12 : 16)
        dot = CGRect(x: leading, y: (height - diameter) / 2, width: diameter, height: diameter)
        let titleX = dot.maxX + 6
        let gap: CGFloat = width < 310 ? 2 : 6
        let available = language.minX - titleX - gap * 2
        let reserved: CGFloat = capturing ? 28 : (showsHistory ? 44 : 0)
        let labelWidth = min(titleWidth, max(0, available - reserved))
        title = CGRect(x: titleX, y: 0, width: labelWidth, height: height)
        middle = CGRect(x: title.maxX + gap, y: 0, width: max(0, available - labelWidth), height: height)
    }
}

/// Keycap theme palette for `KeyboardColorTheme`, leaving background system glass untouched.
public struct KeyboardThemePalette {
    public let keyBackground: UIColor
    public let specialKeyBackground: UIColor
    public let keyText: UIColor
    public let accentBackground: UIColor

    public static func palette(
        for theme: KeyboardColorTheme,
        traitCollection: UITraitCollection
    ) -> KeyboardThemePalette {
        let isDark = traitCollection.userInterfaceStyle == .dark
        switch theme {
        case .automatic:
            return KeyboardThemePalette(
                keyBackground: isDark ? UIColor(white: 1.0, alpha: 0.22) : .systemBackground,
                specialKeyBackground: isDark ? UIColor(white: 1.0, alpha: 0.12) : .secondarySystemFill,
                keyText: .label,
                accentBackground: .systemBlue
            )
        case .black:
            return KeyboardThemePalette(
                keyBackground: UIColor(white: 0.14, alpha: 0.96),
                specialKeyBackground: UIColor(white: 0.08, alpha: 0.96),
                keyText: .white,
                accentBackground: .systemIndigo
            )
        case .white:
            return KeyboardThemePalette(
                keyBackground: UIColor(white: 0.98, alpha: 0.98),
                specialKeyBackground: UIColor(white: 0.88, alpha: 0.96),
                keyText: .black,
                accentBackground: .systemBlue
            )
        case .navy:
            return KeyboardThemePalette(
                keyBackground: UIColor(red: 0.12, green: 0.19, blue: 0.34, alpha: 0.96),
                specialKeyBackground: UIColor(red: 0.08, green: 0.13, blue: 0.24, alpha: 0.96),
                keyText: .white,
                accentBackground: UIColor(red: 0.24, green: 0.52, blue: 0.96, alpha: 1.0)
            )
        case .forest:
            return KeyboardThemePalette(
                keyBackground: UIColor(red: 0.12, green: 0.27, blue: 0.20, alpha: 0.96),
                specialKeyBackground: UIColor(red: 0.08, green: 0.18, blue: 0.13, alpha: 0.96),
                keyText: .white,
                accentBackground: UIColor(red: 0.22, green: 0.68, blue: 0.45, alpha: 1.0)
            )
        case .ember:
            return KeyboardThemePalette(
                keyBackground: UIColor(red: 0.31, green: 0.18, blue: 0.11, alpha: 0.96),
                specialKeyBackground: UIColor(red: 0.21, green: 0.12, blue: 0.07, alpha: 0.96),
                keyText: .white,
                accentBackground: UIColor(red: 0.94, green: 0.50, blue: 0.20, alpha: 1.0)
            )
        case .burgundy:
            return KeyboardThemePalette(
                keyBackground: UIColor(red: 0.33, green: 0.12, blue: 0.18, alpha: 0.96),
                specialKeyBackground: UIColor(red: 0.22, green: 0.08, blue: 0.12, alpha: 0.96),
                keyText: .white,
                accentBackground: UIColor(red: 0.85, green: 0.32, blue: 0.45, alpha: 1.0)
            )
        }
    }
}

/// Pure-Swift keyboard layout, diacritics, auto-capitalization, double-space period,
/// iPadOS docked clearance, emoji catalog, and offline `UITextChecker` + `UILexicon` suggestion engine.
/// Works 100% offline without Full Access (App Review Guideline 4.4.1).
@MainActor
public struct KeyboardLayoutEngine {
    public typealias Plane = KeyboardPlaneMachine.Plane
    private var machine = KeyboardPlaneMachine()
    public var plane: Plane {
        get { machine.plane }
        set {
            machine = KeyboardPlaneMachine(newValue)
            resetTapSequence()
        }
    }
    private var lastShiftTapAt: TimeInterval?
    private var lastSpaceTapAt: TimeInterval?

    mutating func resetTapSequence() {
        lastShiftTapAt = nil
        lastSpaceTapAt = nil
    }

    enum EmojiGroup: CaseIterable {
        case all, faces, gestures, symbols

        var items: [String] {
            switch self {
            case .all: return Self.faces.items + Self.gestures.items + Self.symbols.items
            case .faces: return "😀😂🥹😊😉😍🤔😎🥳😭😅🤯😃😄😁🤣🙂🙃🥰😘😋😜🤗🤭🫠😌🤩🤨😐🙄😏😔😴😷🤒😬😮😢😡🥺😱😳🤓🥲🫡🤫😇🤪".map(String.init)
            case .gestures: return "👍👎👏🙌🙏🤝✌️👌🫶💪👀👋🤞🤟🤘🤙👈👉👆👇☝️✋🖐️🤚✊👊🤛🤜👐🤲🫰🤌🤏✍️🤳🫂".map(String.init)
            case .symbols: return "❤️🔥✨🎉✅❌⚡️💡📌🎙️🎧💻📱🇧🇷🇺🇸☕️🚀🧡💛💚💙💜🖤🤍🩷💔💕💯⭐️🌟🎂🎁🎈⚽️🏆📷📚📝🎵🔔🌈☀️🌙🌻🌹🐶🐱🍀🍕🍻🥂🍫✈️🚗🏠🌎".map(String.init)
            }
        }

        func orderedItems(recents: [String]) -> [String] {
            guard self == .all else { return items }
            let catalog = items
            var seen = Set<String>()
            let recent = recents.prefix(12).filter { catalog.contains($0) && seen.insert($0).inserted }
            return recent + catalog.filter { !seen.contains($0) }
        }
    }

    public static let emojiItems = EmojiGroup.all.items

    static func emojiGrid(width: CGFloat, height: CGFloat, isPad: Bool) -> (cell: CGSize, height: CGFloat) {
        let minimum: CGFloat = isPad ? 52 : 44
        let columns = max(1, floor(width / minimum))
        let rows = max(1, floor(height / minimum))
        let cell = CGSize(width: max(1, floor(width / columns)), height: max(1, floor(height / rows)))
        return (cell, min(height, rows * cell.height))
    }

    public static let accentVariants: [String: [String]] = {
        // Put common Brazilian accents closest to the held key in both Shift states.
        let letters = ["a": "áãàâªäåæ", "e": "éêèęėēë", "i": "íîìïįī", "o": "óõôòºöœøō",
                       "u": "úüùûū", "c": "ç", "n": "ñ"]
        var variants: [String: [String]] = [:]
        for (letter, accents) in letters {
            variants[letter] = accents.map(String.init)
            variants[letter.uppercased()] = accents.uppercased().map(String.init)
        }
        for digit in 1...9 {
            variants[String(digit)] = ["\(digit)º", "\(digit)ª"]
        }
        // Quick punctuation & currency variants on hold (Hex period/punctuation ergonomics).
        variants["."] = ["!", "?", ",", "…", ":", ";"]
        variants["-"] = ["—", "–", "•"]
        variants["?"] = ["¿"]
        variants["!"] = ["¡"]
        variants["$"] = ["R$", "€", "£", "¥"]
        variants["\""] = ["“", "”", "«", "»"]
        variants["'"] = ["’", "‘"]
        return variants
    }()

    public init(plane: Plane = .lettersLower) {
        self.plane = plane
    }

    public static func topClearancePoints(isPad: Bool, isFloating: Bool) -> CGFloat {
        (isPad && !isFloating) ? 44.0 : 0.0
    }

    public func rowsForCurrentPlane() -> [[String]] {
        rowsForCurrentPlane(includeNumberRow: false, includeEmojiKey: false)
    }

    public func rowsForCurrentPlane(includeNumberRow: Bool, includeEmojiKey: Bool) -> [[String]] {
        let letters = plane != .numbers && plane != .symbols
        var bottom = [letters ? "123" : "ABC", "🌐"]
        if includeEmojiKey { bottom.append("😀") }
        bottom += ["space", "return"]

        let digits = "1234567890".map(String.init)
        var rows = includeNumberRow ? [digits] : []
        switch plane {
        case .lettersLower, .lettersUpper, .capsLock:
            func row(_ text: String) -> [String] {
                (plane == .lettersLower ? text : text.uppercased()).map(String.init)
            }
            rows += [row("qwertyuiop"), row("asdfghjkl"),
                     [plane == .capsLock ? "⇪" : "⇧"] + row("zxcvbnm") + ["⌫"]]
        case .numbers, .symbols:
            if plane == .numbers {
                rows += [includeNumberRow ? "[]{}#%^*+=".map(String.init) : digits,
                         "-/:;()$&@\"".map(String.init)]
            } else {
                rows += ["[]{}#%^*+=".map(String.init), "_\\|~<>€£¥•".map(String.init)]
            }
            rows.append([plane == .numbers ? "#+=" : "123", ".", ",", "?", "!", "'", "⌫"])
        }
        rows.append(bottom)
        return rows
    }

    public mutating func toggleShift(held: Bool = false, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lastSpaceTapAt = nil
        let doubleTap = lastShiftTapAt.map { (0...0.35).contains(now - $0) } ?? false
        let unlocking = plane == .capsLock
        machine.shift(doubleTap: doubleTap, held: held)
        lastShiftTapAt = unlocking || plane == .capsLock ? nil : now
    }

    public mutating func releaseShift() {
        if machine.chorded { lastShiftTapAt = nil }
        machine.releaseShift()
    }

    public mutating func applyAutoCapitalization(
        contextBefore: String?,
        hasText: Bool = false,
        mode: UITextAutocapitalizationType = .sentences
    ) {
        let upper: Bool = switch mode {
        case .none: false
        case .allCharacters: true
        case .words: contextBefore.map { $0.last?.isWhitespace ?? true } ?? !hasText
        default: Self.shouldAutoCapitalize(contextBefore: contextBefore, hasText: hasText)
        }
        machine.applyContext(uppercase: upper)
    }

    public static func shouldAutoCapitalize(contextBefore: String?, hasText: Bool = false) -> Bool {
        guard let before = contextBefore else { return !hasText }
        let trimmedRight = before.reversed().drop(while: { $0 == " " || $0 == "\u{00A0}" })
        guard let last = trimmedRight.first else { return true }
        if last == "\n" { return true }
        let hadSpace = trimmedRight.count < before.count
        let closers: Set<Character> = ["\"", "'", ")", "]", "\u{201D}", "\u{2019}"]
        let sentenceEnd = hadSpace ? trimmedRight.drop(while: { closers.contains($0) }).first : last
        guard let end = sentenceEnd else { return false }
        return end == "." || end == "?" || end == "!" || end == "…" || end == "\n"
    }

    public mutating func handleSpaceTap(
        contextBefore: String?,
        returnToLetters: Bool = true,
        allowPeriod: Bool = true,
        at now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        lastShiftTapAt = nil
        if returnToLetters, plane == .numbers || plane == .symbols {
            plane = .lettersLower
        }
        let shouldConvertToPeriod: Bool
        if allowPeriod, let lastSpaceTapAt, (0...0.35).contains(now - lastSpaceTapAt),
           let before = contextBefore,
           before.hasSuffix(" "),
           let prevChar = before.dropLast().last,
           prevChar.isLetter || prevChar.isNumber {
            shouldConvertToPeriod = true
        } else {
            shouldConvertToPeriod = false
        }
        lastSpaceTapAt = now
        return shouldConvertToPeriod
    }

    public mutating func didTypeCharacter() {
        resetTapSequence()
        machine.didTypeCharacter()
    }
}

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
    public enum Plane: Equatable, Sendable {
        case lettersLower
        case lettersUpper
        case capsLock
        case numbers
        case symbols
    }

    public var plane: Plane = .lettersLower
    private var lastShiftTapAt: TimeInterval = 0
    private var lastSpaceTapAt: TimeInterval = 0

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

    static func emojiCellSize(availableWidth: CGFloat, isPad: Bool) -> CGSize {
        let width = max(1, availableWidth)
        let minimum: CGFloat = isPad ? 52 : 44
        let columns = max(1, floor(width / minimum))
        return CGSize(width: floor(width / columns), height: minimum)
    }

    public static let accentVariants: [String: [String]] = [
        "a": ["á", "à", "â", "ã", "ä", "å"],
        "e": ["é", "è", "ê", "ë"],
        "i": ["í", "ì", "î", "ï"],
        "o": ["ó", "ò", "ô", "õ", "ö"],
        "u": ["ú", "ù", "û", "ü"],
        "c": ["ç"],
        "n": ["ñ"],
        "A": ["Á", "À", "Â", "Ã", "Ä", "Å"],
        "E": ["É", "È", "Ê", "Ë"],
        "I": ["Í", "Ì", "Î", "Ï"],
        "O": ["Ó", "Ò", "Ô", "Õ", "Ö"],
        "U": ["Ú", "Ù", "Û", "Ü"],
        "C": ["Ç"],
        "N": ["Ñ"],
    ]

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
        var bottomRow = ["123", "🌐"]
        if includeEmojiKey {
            bottomRow.append("😀")
        }
        bottomRow.append(contentsOf: ["space", "return"])

        var abcBottomRow = ["ABC", "🌐"]
        if includeEmojiKey {
            abcBottomRow.append("😀")
        }
        abcBottomRow.append(contentsOf: ["space", "return"])

        switch plane {
        case .lettersLower:
            var rows: [[String]] = []
            if includeNumberRow {
                rows.append(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])
            }
            rows.append(contentsOf: [
                ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
                ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
                ["⇧", "z", "x", "c", "v", "b", "n", "m", "⌫"],
                bottomRow,
            ])
            return rows
        case .lettersUpper, .capsLock:
            var rows: [[String]] = []
            if includeNumberRow {
                rows.append(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])
            }
            rows.append(contentsOf: [
                ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
                ["A", "S", "D", "F", "G", "H", "J", "K", "L"],
                [plane == .capsLock ? "⇪" : "⇧", "Z", "X", "C", "V", "B", "N", "M", "⌫"],
                bottomRow,
            ])
            return rows
        case .numbers:
            return [
                ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
                ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""],
                ["#+=", ".", ",", "?", "!", "'", "⌫"],
                abcBottomRow,
            ]
        case .symbols:
            return [
                ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
                ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"],
                ["123", ".", ",", "?", "!", "'", "⌫"],
                abcBottomRow,
            ]
        }
    }

    public mutating func toggleShift(at now: TimeInterval = Date().timeIntervalSince1970) {
        switch plane {
        case .lettersLower:
            plane = .lettersUpper
            lastShiftTapAt = now
        case .lettersUpper:
            if (now - lastShiftTapAt) <= 0.35 {
                plane = .capsLock
            } else {
                plane = .lettersLower
            }
            lastShiftTapAt = now
        case .capsLock:
            plane = .lettersLower
            lastShiftTapAt = 0
        case .numbers, .symbols:
            plane = .lettersUpper
            lastShiftTapAt = now
        }
    }

    public mutating func applyAutoCapitalization(contextBefore: String?) {
        guard plane == .lettersLower || plane == .lettersUpper else { return }
        if Self.shouldAutoCapitalize(contextBefore: contextBefore) {
            plane = .lettersUpper
        }
    }

    public static func shouldAutoCapitalize(contextBefore: String?) -> Bool {
        guard let before = contextBefore else { return true }
        let trimmedRight = before.reversed().drop(while: { $0 == " " })
        guard let last = trimmedRight.first else { return true }
        return last == "." || last == "?" || last == "!" || last == "\n"
    }

    public mutating func handleSpaceTap(
        contextBefore: String?,
        returnToLetters: Bool = true,
        at now: TimeInterval = Date().timeIntervalSince1970
    ) -> Bool {
        if returnToLetters, plane == .numbers || plane == .symbols {
            plane = .lettersLower
        }
        let shouldConvertToPeriod: Bool
        if (now - lastSpaceTapAt) <= 0.35,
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
        if plane == .lettersUpper {
            plane = .lettersLower
        }
    }

    public static func currentWordPrefix(in contextBefore: String?) -> String {
        guard let contextBefore, !contextBefore.isEmpty else { return "" }
        let suffix = contextBefore.reversed().prefix(while: { $0.isLetter || $0 == "'" || $0 == "-" })
        return String(suffix.reversed())
    }

    public static func offlineSuggestions(
        prefix: String,
        checker: UITextChecker,
        lexiconEntries: [String],
        language: String = "pt_BR",
        limit: Int = 3
    ) -> [String] {
        guard !prefix.isEmpty else { return [] }
        var results: [String] = []
        let lowered = prefix.lowercased()

        for entry in lexiconEntries where entry.lowercased().hasPrefix(lowered) && entry != prefix {
            if !results.contains(entry) {
                results.append(entry)
                if results.count >= limit { return results }
            }
        }

        let range = NSRange(location: 0, length: (prefix as NSString).length)
        if let completions = checker.completions(forPartialWordRange: range, in: prefix, language: language) {
            for item in completions where !results.contains(item) {
                results.append(item)
                if results.count >= limit { return results }
            }
        }
        if let guesses = checker.guesses(forWordRange: range, in: prefix, language: language) {
            for item in guesses where !results.contains(item) {
                results.append(item)
                if results.count >= limit { return results }
            }
        }
        return Array(results.prefix(limit))
    }
}

import Foundation
import UIKit

/// Pure-Swift keyboard layout, diacritics, auto-capitalization, double-space period,
/// iPadOS docked clearance, and offline `UITextChecker` + `UILexicon` suggestion engine.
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
        switch plane {
        case .lettersLower:
            [
                ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
                ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
                ["⇧", "z", "x", "c", "v", "b", "n", "m", "⌫"],
                ["123", "🌐", "space", "return"],
            ]
        case .lettersUpper, .capsLock:
            [
                ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
                ["A", "S", "D", "F", "G", "H", "J", "K", "L"],
                [plane == .capsLock ? "⇪" : "⇧", "Z", "X", "C", "V", "B", "N", "M", "⌫"],
                ["123", "🌐", "space", "return"],
            ]
        case .numbers:
            [
                ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
                ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""],
                ["#+=", ".", ",", "?", "!", "'", "⌫"],
                ["ABC", "🌐", "space", "return"],
            ]
        case .symbols:
            [
                ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
                ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"],
                ["123", ".", ",", "?", "!", "'", "⌫"],
                ["ABC", "🌐", "space", "return"],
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
        at now: TimeInterval = Date().timeIntervalSince1970
    ) -> Bool {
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

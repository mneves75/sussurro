import SussurroCore
import UIKit

/// Pixel-calibrated iOS 26/27 Liquid Glass keycap palette (calibration adapted from Hex, MIT).
/// The glass platter itself is drawn by the system behind `KeyboardInputView`; this palette only
/// tints keycaps, pressed states, callouts and the action (Return) key.
struct SussurroKeyboardPalette {
    let isDark: Bool
    let keyFill: UIColor
    let functionFill: UIColor
    let keyPressedFill: UIColor
    let keyHeldFill: UIColor
    let functionHeldFill: UIColor
    let spaceHeldFill: UIColor
    let popupFill: UIColor
    let keyText: UIColor
    let textBase: UIColor
    let textMuted: UIColor
    let actionFill: UIColor
    let actionPressedFill: UIColor
    let actionText: UIColor
    let keyShadow: UIColor
    let hairline: UIColor
    let warmCore: UIColor
    let recordingTint: UIColor

    /// `hostWantsDark`: the focused field asked for `keyboardAppearance == .dark`, which must win even in light mode.
    static func make(
        theme: KeyboardColorTheme,
        traitCollection: UITraitCollection,
        hostWantsDark: Bool = false
    ) -> SussurroKeyboardPalette {
        let isDark = hostWantsDark || traitCollection.userInterfaceStyle == .dark
        switch theme {
        case .automatic:
            return isDark ? darkAutomatic : lightAutomatic
        case .black, .white, .navy, .forest, .ember, .burgundy:
            return themed(theme, traitCollection: traitCollection, isDark: isDark)
        }
    }

    // Computed (not stored) statics: no shared global state, no Sendable requirement on UIColor.
    private static var lightAutomatic: SussurroKeyboardPalette { SussurroKeyboardPalette(
        isDark: false,
        keyFill: .white,
        functionFill: .white,
        keyPressedFill: UIColor(sussurroHex: 0xD8DCE4),
        keyHeldFill: UIColor(sussurroHex: 0xDEDEDE),
        functionHeldFill: UIColor(sussurroHex: 0xC5C5C9),
        spaceHeldFill: UIColor(sussurroHex: 0xF2F2F7),
        popupFill: .white,
        keyText: .black,
        textBase: .black,
        textMuted: UIColor(sussurroHex: 0x525763),
        actionFill: UIColor(sussurroHex: 0x007AFF),
        actionPressedFill: UIColor(sussurroHex: 0x0062CC),
        actionText: .white,
        keyShadow: .clear,
        hairline: UIColor(white: 0, alpha: 0.16),
        warmCore: .systemGreen,
        recordingTint: .systemRed
    ) }

    private static var darkAutomatic: SussurroKeyboardPalette { SussurroKeyboardPalette(
        isDark: true,
        keyFill: UIColor(white: 1, alpha: 0.16),
        functionFill: UIColor(white: 1, alpha: 0.16),
        keyPressedFill: UIColor(white: 1, alpha: 0.28),
        keyHeldFill: UIColor(white: 1, alpha: 0.32),
        functionHeldFill: UIColor(white: 1, alpha: 0.44),
        spaceHeldFill: UIColor(white: 1, alpha: 0.10),
        popupFill: UIColor(sussurroHex: 0x4E5056),
        keyText: .white,
        textBase: .white,
        textMuted: UIColor(white: 1, alpha: 0.56),
        actionFill: UIColor(sussurroHex: 0x007AFF),
        actionPressedFill: UIColor(sussurroHex: 0x0062CC),
        actionText: .white,
        keyShadow: .clear,
        hairline: UIColor(white: 1, alpha: 0.20),
        warmCore: .systemGreen,
        recordingTint: .systemRed
    ) }

    /// Themed variants tint only the keycaps (from the shared `KeyboardThemePalette`), keeping the
    /// glass chrome (strip, platter, callout borders) clean and system-adaptive.
    private static func themed(
        _ theme: KeyboardColorTheme,
        traitCollection: UITraitCollection,
        isDark: Bool
    ) -> SussurroKeyboardPalette {
        let legacy = KeyboardThemePalette.palette(for: theme, traitCollection: traitCollection)
        let lightCaps = theme == .white
        let pressedOverlay: UIColor = lightCaps ? UIColor(white: 0, alpha: 0.12) : UIColor(white: 1, alpha: 0.18)
        let chromeBase = isDark ? UIColor.white : UIColor.black
        return SussurroKeyboardPalette(
            isDark: isDark,
            keyFill: legacy.keyBackground,
            functionFill: legacy.specialKeyBackground,
            keyPressedFill: legacy.keyBackground.sussurroBlended(with: pressedOverlay),
            keyHeldFill: legacy.keyBackground.sussurroBlended(with: pressedOverlay),
            functionHeldFill: legacy.specialKeyBackground.sussurroBlended(with: pressedOverlay),
            spaceHeldFill: legacy.keyBackground.sussurroBlended(with: pressedOverlay.withAlphaComponent(0.08)),
            popupFill: legacy.keyBackground.withAlphaComponent(1.0),
            keyText: legacy.keyText,
            textBase: chromeBase,
            textMuted: chromeBase.withAlphaComponent(0.56),
            actionFill: legacy.accentBackground,
            actionPressedFill: legacy.accentBackground.sussurroBlended(with: UIColor(white: 0, alpha: 0.18)),
            actionText: .white,
            keyShadow: UIColor(white: 0, alpha: isDark ? 0.0 : 0.18),
            hairline: chromeBase.withAlphaComponent(isDark ? 0.20 : 0.16),
            warmCore: .systemGreen,
            recordingTint: .systemRed
        )
    }
}

extension UIColor {
    convenience init(sussurroHex hex: UInt32, alpha: CGFloat = 1.0) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    /// Source-over composite of `overlay` on top of `self` (opaque-ish result for pressed states).
    func sussurroBlended(with overlay: UIColor) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
              overlay.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else {
            return self
        }
        let outA = a2 + a1 * (1 - a2)
        guard outA > 0 else { return .clear }
        func mix(_ c1: CGFloat, _ c2: CGFloat) -> CGFloat {
            (c2 * a2 + c1 * a1 * (1 - a2)) / outA
        }
        return UIColor(red: mix(r1, r2), green: mix(g1, g2), blue: mix(b1, b2), alpha: outA)
    }
}

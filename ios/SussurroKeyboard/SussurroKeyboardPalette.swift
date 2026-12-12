import SussurroCore
import UIKit

/// Automatic key colors follow the system keyboard platter (Hex, MIT).
struct SussurroKeyboardPalette: Equatable {
    let isDark: Bool
    let keyFill: UIColor
    let functionFill: UIColor
    let keyHeldFill: UIColor
    let functionHeldFill: UIColor
    let spaceHeldFill: UIColor
    let popupFill: UIColor
    let keyText: UIColor
    let keyTextMuted: UIColor
    let textBase: UIColor
    let textMuted: UIColor
    let actionFill: UIColor
    let actionPressedFill: UIColor
    let actionText: UIColor
    let hairline: UIColor
    let recordingTint: UIColor

    // Controls on the glass follow the host even when the user picked a fixed key color.
    var menuFill: UIColor { isDark ? UIColor(sussurroHex: 0x4E5056) : .white }
    var selectionFill: UIColor { textBase.withAlphaComponent(isDark ? 0.18 : 0.075) }
    var suggestionFill: UIColor { UIColor(white: 1, alpha: isDark ? 0.37 : 0.33) }
    var suggestionText: UIColor { textBase.withAlphaComponent(isDark ? 0.58 : 0.67) }

    @MainActor static func make(
        theme: KeyboardColorTheme,
        traitCollection: UITraitCollection
    ) -> SussurroKeyboardPalette {
        // UIKit resolves the field's appearance into the input view's traits. The document
        // proxy can retain the previous style while the same field stays focused.
        let isDark = traitCollection.userInterfaceStyle == .dark
        let solid = UIAccessibility.isReduceTransparencyEnabled || traitCollection.accessibilityContrast == .high
        switch theme {
        case .automatic:
            return automatic(isDark: isDark, solid: solid)
        case .black, .white, .navy, .forest, .ember, .burgundy:
            return themed(theme, traitCollection: traitCollection, isDark: isDark)
        }
    }

    private static func automatic(isDark: Bool, solid: Bool) -> SussurroKeyboardPalette {
        let darkKey = solid ? UIColor(sussurroHex: 0x45464B) : UIColor(white: 1, alpha: 0.16)
        let key: UIColor = isDark ? darkKey : .white
        let ink: UIColor = isDark ? .white : .black
        let muted = isDark ? UIColor(white: 1, alpha: 0.74) : UIColor(sussurroHex: 0x525763)
        return SussurroKeyboardPalette(
            isDark: isDark,
            keyFill: key,
            functionFill: key,
            keyHeldFill: isDark ? UIColor(white: 1, alpha: 0.32) : UIColor(sussurroHex: 0xDEDEDE),
            functionHeldFill: isDark ? UIColor(white: 1, alpha: 0.44) : UIColor(sussurroHex: 0xC5C5C9),
            spaceHeldFill: isDark ? UIColor(white: 1, alpha: 0.10) : UIColor(sussurroHex: 0xF2F2F7),
            popupFill: isDark ? UIColor(sussurroHex: 0x3F3F41) : .white,
            keyText: ink,
            keyTextMuted: solid ? ink : muted,
            textBase: ink,
            textMuted: solid ? ink : muted,
            actionFill: UIColor(sussurroHex: solid ? 0x0067D6 : 0x007AFF),
            actionPressedFill: UIColor(sussurroHex: solid ? 0x0053AD : 0x0062CC),
            actionText: .white,
            hairline: ink.withAlphaComponent(isDark ? 0.075 : 0.066),
            recordingTint: isDark ? .systemRed : UIColor(sussurroHex: 0xCE2E3A)
        )
    }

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
            keyHeldFill: legacy.keyBackground.sussurroBlended(with: pressedOverlay),
            functionHeldFill: legacy.specialKeyBackground.sussurroBlended(with: pressedOverlay),
            spaceHeldFill: legacy.keyBackground.sussurroBlended(with: pressedOverlay.withAlphaComponent(0.08)),
            popupFill: legacy.keyBackground.withAlphaComponent(1.0),
            keyText: legacy.keyText,
            keyTextMuted: legacy.keyText.withAlphaComponent(0.8),
            textBase: chromeBase,
            textMuted: chromeBase.withAlphaComponent(0.56),
            actionFill: legacy.accentBackground,
            actionPressedFill: legacy.accentBackground.sussurroBlended(with: UIColor(white: 0, alpha: 0.18)),
            actionText: .white,
            hairline: chromeBase.withAlphaComponent(isDark ? 0.20 : 0.16),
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

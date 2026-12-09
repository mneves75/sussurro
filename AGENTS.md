# Sussurro — Agent Guidelines

## Architecture & Boundaries
- **Package layout:** Swift 6.4 / SwiftPM (`swift-tools-version: 6.2`, `macOS("26.0")` minimum) linking local `../cohere-metal` (`CohereMetal`).
- **`SussurroCore`:** Pure headless Swift library (`Models`, `Engine`, `Audio`, `Pipeline`, `Injection`, `Storage`, `Hotkeys`). Keep UI imports (`SwiftUI`) out of `SussurroCore`.
- **`SussurroApp`:** Thin macOS 26/27 Liquid Glass UI (`MenuBarExtra`, non-activating `NSPanel` HUD, History window with word-synced playback, Settings, `AppIntents`).

## Hard Invariants
1. **Strict Concurrency:** Never add `@unchecked Sendable` to silence compiler errors on non-thread-safe state; isolate `CohereMetal.Engine` exclusively inside `actor CohereMetalActor`. Offload file decode/encode and disk I/O with `@concurrent`.
2. **Liquid Glass HIG (macOS 26/27):**
   - Apply `.glassEffect()` / `GlassEffectContainer` ONLY to floating HUD capsules and control/toolbar chrome — never on `ScrollView` content or `List` rows, and never nest `.buttonStyle(.glass)` inside `.glassEffect()`.
   - Never wrap SwiftUI `.glassEffect()` inside AppKit `NSGlassEffectView`.
   - Always honor `accessibilityReduceTransparency` and `accessibilityReduceMotion`.
3. **SwiftUI 27 `@State` macro:** Never provide an inline initial value on `@State` and reassign it inside `init()`.
4. **Audio / AirPods safety:** Open `AVAudioEngine` strictly on demand during active recording/mic test; never leave an input session open while idle.
5. **Zero-Vanishing-Text:** Persist `HistoryEntry` to `HistoryStore` before calling `TextInjector.inject(...)`.
6. **Signing & Bundling:** Always build/install via `./Scripts/package_app.sh release` so `cohere-metal_CohereMetal.bundle` is copied to `Contents/Resources/` and signed with Developer ID + Hardened Runtime (`com.apple.security.device.audio-input`).

## Verification Gates
- Run `swift test` after code changes (`Tests/SussurroCoreTests/` covers complexity > 5, regexes, and real `pt-BR` `CohereMetal` inference).
- Verify packaged app signature: `codesign --verify --deep --strict --verbose=2 /Applications/Sussurro.app`.

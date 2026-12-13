# Sussurro — Agent Guidelines

## Architecture & Boundaries
- **Package layout:** Swift 6.4 / SwiftPM (`swift-tools-version: 6.2`, `macOS("26.0")` + `iOS("26.0")` minimum) depending via SwiftPM on `BradleyFarquharson/cohere-metal` (`CohereMetal`, pinned at revision `e7611bee7006809b59dbf3233b163e1f16e95718`).
- **`SussurroCore`:** Pure headless Swift library (`Models`, `Engine` incl. `AudioChunker`, `CohereCoreML*`, `AppleSpeechActor`, `Audio` incl. `AudioEngineRetirementDrain`, `Pipeline` incl. `ProtectedSpanScanner`, `DictationContextSnapshot`, `DictionaryCorrectionDetector`, `Injection` incl. `AccessibilityTimeoutGuard`, `PasteKeyCodeResolver`, `DeliveryTargetAssessment`, `PasteVerifier`, `Companion` incl. `LocalAPIRequestGuard`, `IOS`, `Sync`, `Storage` incl. `words/` sidecars, `Hotkeys`). Keep UI imports (`SwiftUI`) out of `SussurroCore`.
- **`SussurroApp`:** Thin macOS 26/27 Liquid Glass UI (`MenuBarExtra`, non-activating `NSPanel` HUD, **Live Studio**, History window with virtualized segment/word playback, sidebar Settings, About, `AppIntents`).
- **`ios/`:** Cross-platform iOS/iPadOS 26 host app, `SussurroKeyboard`, `SussurroWidgets`, and `SussurroShare` targets sharing `SussurroCore`.

## Interface and release checks

- Use Xcode 27 and Swift 6.4 to build for system version 26 or later. CI runs on `xcode-27`.
- Keep About version and build derived from the host bundle. Check Mac Settings → Sobre o Sussurro and the iOS Home info button. Verify pt-BR and en-US labels, large text, reduced motion and reduced transparency. Follow [Apple’s Liquid Glass guidance](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass).
- With Automatic selected, switch light → dark → light in the same field. Inspect the three `same-input` attachments. Resolve colors from the input view’s traits because the proxy can retain an earlier appearance. Test a fixed key theme separately.
- Check keyboard weight across Shift changes, height across ABC/123/#+= and persisted key sounds independently of haptic strength. Inspect the key-plane PNG attachments in the iOS test result. Run `swift test --filter keyboardVocabularyReplay` with synthetic terms for dictionary changes.
- Check swipe typing with both keyboard priorities and real key frames. Paths drawn through key centres are not acceptance evidence. Builds 16 and 17 passed them and failed on the phone. Once the plan 004 Phase 1 harness is committed, replay its real-gesture fixture and report the empty, top-1 and top-3 rates. Until then, follow [plan 004](plans/004-keyboard-decoding-v2.md) and the device counters. A finger path owns one commit. Cancel on field changes and never publish paths or field text. Regenerate the two independent CC BY-SA indexes with `python3 Scripts/generate_glide_words.py` only for vocabulary updates. Keep the attribution in About and THIRD_PARTY_NOTICES.md.
- Check contextual corrections in both language priorities. Verify “Agora faca” and “uma faca”, disabled correction, mid-word edits and one-Backspace undo using the UIKit test and an ordinary field on device.
- Keyboard prediction must remain opt-in and tap-only. Keep the field eligibility, memory and document checks before and after inference. Use synthetic text for tests.
- Check the inline keyboard bar in portrait, landscape and floating iPad layouts. Verify that Dictate and Stop share the same target, Cancel stays separate, and starting capture leaves the key rows in place. Check the meter with quiet speech in both local and warm-host modes. Reduce Motion should vary opacity while keeping bar heights fixed.

## Hard Invariants
1. **Strict Concurrency:** Never add `@unchecked Sendable` anywhere in `Sources/` or `ios/` (use `Synchronization.Mutex`, Swift 6.4 `isolated deinit`, `sending`, or actors); isolate `CohereMetal.Engine` exclusively inside `actor CohereMetalActor` and serialize local history I/O inside `actor HistoryStore`. Offload file decode/encode with `@concurrent` and engine teardown via `AudioEngineRetirementDrain`.
2. **Formal Lifecycle State Machines:** Keep `Specs/DictationLifecycle.tla`, `Specs/PTTStateMachine.tla`, `Specs/IOSCaptureHandoff.tla`, `Specs/KeyboardInteraction.tla`, `Specs/KeyboardPlane.tla`, `Specs/KeyboardAudioStream.tla`, and `Specs/WarmSession.tla` aligned with `DictationLifecycleMachine`, `PTTStateMachine`, `IOSCaptureHandoffMachine`, `KeyboardInteractionMachine`, `KeyboardPlaneMachine`, `KeyboardAudioStream`, and `WarmSessionMachine`; verify with `everystate` and `everystate conform` on any lifecycle change.
3. **Liquid Glass HIG (macOS 26/27):**
   - Apply `.glassEffect()` / `GlassEffectContainer` ONLY to floating HUD capsules and control/toolbar chrome — never on `ScrollView` content or `List` rows, and never nest `.buttonStyle(.glass)` inside `.glassEffect()`.
   - Never wrap SwiftUI `.glassEffect()` inside AppKit `NSGlassEffectView`.
   - Always honor `accessibilityReduceTransparency` and `accessibilityReduceMotion`.
4. **SwiftUI 27 `@State` macro:** Never provide an inline initial value on `@State` and reassign it inside `init()`.
5. **Audio / AirPods safety:** Open `AVAudioEngine` strictly on demand during active recording/mic test; never leave an input session open while idle. On iOS the retirement drain deactivates the shared `AVAudioSession` off-main, so every capture start must `await captureEngine.prepareForNextCapture()` first or the next dictation records silence. The only exception to "closed while idle" is the opt-in iOS warm session: while idle it retains at most a 500 ms pre-roll (`setIdleRetentionLimit`) and must `discardBufferedSamples()` when a dictation starts or is cancelled.
6. **Zero-Vanishing-Text:** Commit history with `try await historyStore.prepend(...)` or `saveEntries(...)` BEFORE calling `TextInjector.inject(...)`; audio clips write asynchronously as `.m4a` (32 kbps AAC) off the paste critical path. Pending restore/submit work in `TextInjector` is keyed per `NSPasteboard.name`; never reintroduce process-global pending task state.
7. **Signing & Bundling:** Always build/install via `./Scripts/package_app.sh release` so `cohere-metal_CohereMetal.bundle` is copied to `Contents/Resources/` and signed with Developer ID + Hardened Runtime (`com.apple.security.device.audio-input`).

## Keyboard audio

Only valid PCM from the current recording may advance the local keyboard to listening. Run the synthetic WebKit test in the iOS scheme. It covers the page, Swift handler, 48 kHz conversion and meter. A physical keyboard run is still required to confirm real microphone routing and memory pressure.

## Verification Gates
- Run `swift test` after code changes (`Tests/SussurroCoreTests/` covers all-format audio conversion, layout-aware paste injection, dictionary protection & auto-learning, Companion & loopback OpenAI API security, complexity > 5, TLA+ trace conformance, randomized state-machine properties, and real `pt-BR` / `zh` / `ja` `CohereMetal` inference).
- Put Everystate on `PATH` (CI uses 0.4.10). Run `for s in Specs/*.tla; do everystate -workers auto "$s" || exit 1; done` to check all seven models. The shared trace runner in `PropertyTestSupport.swift` also requires `everystate conform` to accept each machine's Swift trace.
- Confirm zero `@unchecked Sendable` (not even in comments; CI greps both trees): `rg -n '@unchecked Sendable' Sources/ ios/`.
- iOS: `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` in `ios/project.yml` must equal `version.env` (bump both; a test enforces it). Stage the cached model with `./Scripts/stage_ios_bundled_model.sh` before `xcodegen generate --spec ios/project.yml` (no `project.pbxproj` drift), then `xcodebuild test -project ios/SussurroIOS.xcodeproj -scheme SussurroIOS -destination 'platform=iOS Simulator,name=iPhone 18 Pro'`.
- Verify packaged app signature: `codesign --verify --deep --strict --verbose=2 /Applications/Sussurro.app`.

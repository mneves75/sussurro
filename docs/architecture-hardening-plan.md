# Sussurro Systems Hardening & Clean-Room Architecture ADR

**Date:** 2026-12-10  
**Target:** Sussurro (`v0.2.0` — macOS 26/27 Tahoe, Swift 6.4, Apple Silicon)  
**Reference Audited:** `altic-dev/FluidVoice` (`main` @ `c5470d0`, GPL-3.0, 13.5k★)  
**License Posture:** Strict clean-room MIT implementation. Zero GPL-3.0 source or external GPL dependencies.

---

## 1. Executive Thesis & 5-Year Architectural Lens

Most macOS dictation applications fail **not in speech recognition accuracy**, but in the **final 200 milliseconds between hotkey release, CoreAudio buffer drain, Accessibility IPC, and clipboard/paste handoff**.

Looking 5 years ahead, commodity cloud wrappers and sprawling 486-file monoliths will be obsolete as OS-level Speech + local Foundation Models become ubiquitous. What endures is a **formally verified, zero-telemetry, sub-30 ms systems core (`SussurroCore`)** that:
1. Never stalls `@MainActor` or `CGEventTap` on a hung target app or `AVAudioEngine` deallocation.
2. Never drops hardware integer PCM microphones (`Int16`/`Int32`) or clips trailing PTT syllables.
3. Never corrupts URLs, email addresses, or inline/fenced code spans in replacement dictionaries.
4. Never fires `⌘V` on a non-QWERTY layout at the wrong physical keycode, never wipes user clipboards via blind sleep timers, and never leaks secrets from `AXSecureTextField`.
5. Remains small, composable, strictly concurrent (`NonisolatedNonsendingByDefault`, **zero `@unchecked Sendable`**), and formally verified with TLA+ (`everystate`).

---

## 2. Clean-Room Audit: FluidVoice (`c5470d0`) vs. Sussurro

### A. Proven Gaps Fixed in Sussurro (High-Leverage Systems Lessons)

| Subsystem | Sussurro Pre-Hardening Gap | FluidVoice Scar / Issue | Clean-Room Sussurro Fix |
| --- | --- | --- | --- |
| **Keyboard Layout Paste** | `TextInjector` hardcoded `kVK_ANSI_V` (`9`), breaking Dvorak / non-QWERTY `⌘V`. | `PasteKeyCodeResolver` | `PasteKeyCodeResolver` using `TISCopyCurrentKeyboardLayoutInputSource` + `UCKeyTranslate(..., cmdKey >> 8)` + input-source change cache invalidation. |
| **AX Timeout Guard** | Default ~6s macOS AX IPC timeout could stall `@MainActor` and `CGEventTap`. | `AccessibilityMessagingTimeout` | `AccessibilityTimeoutGuard.configureSystemWideTimeout(2.0)` at bootstrap + `0.05s` per-element timeouts on read-back/assessment. |
| **Blind Clipboard Restore** | Fixed `restoreDelayMs` sleep risked restoring before slow Electron/terminal apps read pasteboard. | `TemporaryPasteboardTextProvider` + `PasteVerifier` | `Mutex`-backed `PasteboardReadReceipt` + lazy `NSPasteboardItemDataProvider` (zero `@unchecked Sendable`), `DeliveryTargetAssessment`, and non-blocking `PasteVerifier`. |
| **Integer Hardware PCM** | `AudioCaptureEngine` dropped taps when `src.floatChannelData == nil`. | Issue `#1152` | Format-agnostic PCM normalization (`Float32`, `Float64`, `Int16`, `Int32` planar & interleaved) + testable `convertBufferTo16kMono`. |
| **Off-Main Audio Teardown & Tail Drain** | `AVAudioEngine` stopped/released synchronously on caller thread; immediate cut clipped trailing words. | `AudioEngineRetirementDrain`, Issue `#1316` | `AudioEngineRetirer` actor offloads `removeTap`/`stop`/`reset`/dealloc off `@MainActor` with async barrier + cancellable `stopWithTailDrain(maxDrainMs:)`. |
| **Device Liveness** | `AudioDeviceManager` didn't check `kAudioDevicePropertyDeviceIsAlive`. | `DirectCoreAudioInput` liveness checks | `AudioDeviceManager.isDeviceAlive(deviceID:)` filters dead ghost devices and validates pinned mic liveness. |
| **Code/URL Dictionary Safety** | `ReplacementDictionary` mutated URLs, emails, and `` `code` `` spans. | `TextNormalizationProtection` | Single-pass `O(N)` `ProtectedSpanScanner` skips replacement inside URLs, emails, and matched backtick spans. |
| **Per-App Context & Auto-Learning** | Single global `PolishMode`, no `textBeforeCursor`, manual dictionary entry only. | `DictationStopSnapshot`, `AutomaticDictionaryCorrectionDetector` | Immutable `DictationContextSnapshot` (per-app `PolishMode` + bounded non-secure `textBeforeCursor`) & 15s bounded `PostPasteCorrectionMonitor` (0% idle CPU). |
| **Local OpenAI API** | `CompanionServer` only served paired iOS `/transcribe`. | `LocalAPIRouter` (`/v1/audio/transcriptions`) | Unified `CompanionServer` with `LocalAPIRequestGuard` (loopback `Host`/`Origin` anti-CSRF/anti-DNS-rebinding, strict `Content-Length` `413`, multipart `/v1/audio/transcriptions`). |

### B. What Sussurro Deliberately Rejects from FluidVoice
1. **Default-on analytics / PostHog telemetry (`AnalyticsService`):** Sussurro maintains zero telemetry and zero tracking.
2. **Long-form Cohere truncation (`#736`):** Sussurro's silence-aware `AudioChunker` + `transcribeStreaming` already solves chunked Cohere inference with 10 ms global word timestamps.
3. **Idle CPU drift (`#948`) & 5+ s local LLM lag (`#925`):** Sussurro keeps `AVAudioEngine` closed when idle, bounds post-paste correction checks to <= 15s (max 3 reads), and uses opt-in Apple `FoundationModels` / sub-30 ms `CohereMetal` rather than bundling a 3.5 GB external cleanup LLM.
4. **`@unchecked Sendable` proliferation:** Sussurro enforces 0 occurrences in `Sources/` via Swift 6.4 `Synchronization.Mutex`, actors, and `sending` transfers.

---

## 3. First-Principles Falsification Matrix

| Claim | Verification Proof | Falsifier (What Would Disprove It) | Residual Limitation |
| --- | --- | --- | --- |
| Non-QWERTY `⌘V` works across layouts | Binary `UCKeyboardLayout` tests (US QWERTY, Dvorak) | Keycode resolves to `9` on Dvorak where `'v'` is elsewhere | Hardware-remapped keys below HID driver (Karabiner) override layout tables. |
| Integer mics never drop audio | Synthetic `Int16`/`Int32` planar & interleaved sine-wave tests (`SNR > 60 dB`) | Output empty, NaN, or clipped/distorted | Hardware driver returning `0 Hz` / `0 ch` format still throws `.invalidInputFormat`. |
| Paste restores safely without losing user copies | `NSPasteboard(name:)` receipt timing + `changeCount` race tests | Restoring overwrites newer copy or returns before read | Custom GPU/sandboxed apps (`cmux`/VMs/RDP) cannot expose AX buffer to `PasteVerifier`, yielding `.unknown`. |
| Dictionary never corrupts code/URLs | `ProtectedSpanScanner` unit tests on URLs, emails, inline & fenced code | Any character inside backticks or URLs altered | Unclosed stray backtick protects remainder of message by design (safe fail-closed). |
| Loopback OpenAI API resists CSRF / DNS rebinding | `CompanionAndSyncTests` (`Origin` -> `403`, bad `Host` -> `403`, oversized `Content-Length` -> `413`, LAN `/v1` rejected) | Unauthenticated cross-origin browser fetch succeeds | Local processes running as the same macOS UID can intentionally call loopback `127.0.0.1` when enabled. |
| Formal lifecycle invariants hold | `everystate` on `Specs/*.tla` + `everystate conform` + 0 `@unchecked Sendable` | Any TLA+ counterexample or Swift compiler isolation warning | Live UI/AppKit panel transitions outside `DictationLifecycleMachine` require manual smoke checks. |

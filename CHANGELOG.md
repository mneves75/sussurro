# Changelog

All notable changes to **Sussurro** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.3.0] - 2026-12-11

### Added
- **`SRB1` Binary Companion Protocol (−88.45% wire bytes):** `CompanionProtocol.CompanionBinaryCodec` converts Float32 PCM to Int16 little-endian, compresses with LZFSE only when it shrinks the payload, and frames it as `magic + JSON header + payload`; `CompanionClient` prefers `POST /transcribe-bin` and falls back to the JSON `/transcribe` route. Measured on the same 7 s segment: **856,851 → 98,965 bytes**.
- **`SussurroKeyboard` FullKeyboard architecture (clean-room from Hex):** single CoreGraphics multi-touch `SussurroKeyPlaneView` with rollover typing, key-callout magnifier, slide diacritics, spacebar trackpad, `KeyboardAutocorrectEngine` 3-slot predictive strip with long-press learning, `LearnedWordsStore`, `SussurroKeyboardLayout`/`SussurroKeyboardPalette` Apple-calibrated metrics, and a Liquid Glass recording drawer.
- **iOS capture stability machines:** `WarmSessionMachine` + `Specs/WarmSession.tla`, `KeyboardInteractionMachine` + `Specs/KeyboardInteraction.tla`, `KeyboardStabilityGuard` (`LoadGuard` headroom + Jetsam memory-warning accounting), `StreamingPCM16Resampler`, and `WebKitKeyboardCapture` pooled `getUserMedia` transport with per-capture acquire/end.
- **`KeyboardDocumentSnapshot` late-insert protection (design reference: Keyboard-Live):** prevents a late transcript from landing in a different field or after the caret moved; the transcript is still saved to history.

### Fixed
- **iOS dictation silently recorded nothing after the first capture.** `AudioEngineRetirementDrain.retire` deactivates the shared `AVAudioSession` off-main; the next `AudioCaptureEngine.start` re-activated it concurrently and the input node stayed silent. Both iOS start paths (warm session and dictation) plus the macOS coordinator now `await captureEngine.prepareForNextCapture()` before starting.
- **Auto-submit and clipboard restore could be silently dropped.** `TextInjector` kept pending restore/verify tasks in process-global statics, so any overlapping injection into a *different* pasteboard cancelled the in-flight delivery (`shift-return` never fired). Pending state is now keyed by `NSPasteboard.name` and released when idle.
- **Flaky `textInjectorAutoSubmitIsGatedOnConfirmedDeliveryOrReadReceipt`:** the assertion used a fixed 250 ms sleep; it now polls a bounded 3 s deadline, so the test fails only on a real regression (8/8 green isolated, 5/5 green in the full parallel suite).

### Changed
- **Website payload −56.4% (257 → 112 KiB), CLS `0`:** the 158 KB `icon.png` (512 px, rendered at 112 px) is replaced by a 256 px WebP (`4.3 KB`) with a 44 KB PNG fallback via `<picture>`, a dedicated 64 px favicon/nav icon, and a 180 px touch icon; Lighthouse mobile (simulated slow 4G, cold cache) and desktop both report CLS `0.000` and performance `1.0`.
- **Test suite:** 118 tests in 24 suites complete in ~4 s (`swift test`), with all five TLA+ specs model-checked by `everystate`.

## [0.2.0] - 2026-12-10

### Added
- **Layout-Aware & Verified Text Injection (`PasteKeyCodeResolver`, `DeliveryTargetAssessment`, `PasteVerifier`):**
  - Resolves physical paste virtual keycodes dynamically via `TISCopyCurrentKeyboardLayoutInputSource` + `UCKeyTranslate(..., cmdKey >> 8)` (supporting Dvorak, Dvorak-QWERTY ⌘, ABNT2, and non-Latin layouts) with automatic input-source change cache invalidation.
  - Guards system-wide and per-element Accessibility queries with `AccessibilityTimeoutGuard` (`2.0 s` system / `0.05 s` probe timeout) so hung apps never stall `@MainActor` or `CGEventTap`.
  - Pre-checks focused controls via `DeliveryTargetAssessment` (blocking guaranteed non-editable controls like `AXButton` while keeping custom Electron/web/GPU-terminal surfaces working), writes lazy `NSPasteboardItemDataProvider` text with `Mutex`-backed `PasteboardReadReceipt` + `org.nspasteboard.source` metadata, and verifies paste delivery read-back cleanly without touching `AXSecureTextField`.
  - Added opt-in per-app and global `Terminal Single-Line Paste` normalization for TUI/terminal workflows.
- **All-Format Hardware Audio Capture & Off-Main Engine Retirement (`AudioCaptureEngine`, `AudioEngineRetirementDrain`, `AudioDeviceManager`):**
  - Supports `Float32`, `Float64`, `Int16`, and `Int32` planar & interleaved hardware PCM tap buffers (eliminating silent audio drops on integer USB/external audio interfaces).
  - Moves `AVAudioEngine` teardown (`removeTap`, `stop`, `reset`, and deallocation) onto a dedicated `AudioEngineRetirementDrain` actor executor off `@MainActor` with async start barriers, adds cancellable PTT release tail-drain (`pttTailDrainMs`, default `120 ms`) to prevent trailing-syllable truncation, and filters dead CoreAudio ghost devices via `kAudioDevicePropertyDeviceIsAlive`.
- **Code/URL-Protected Replacement Dictionary, Per-App Context & Auto-Learning (`ProtectedSpanScanner`, `DictationContextSnapshot`, `DictionaryCorrectionDetector`):**
  - Single-pass `O(N)` `ProtectedSpanScanner` skips replacement matches inside URLs, emails, and inline/fenced backtick code spans.
  - Captures immutable `DictationContextSnapshot` (per-app `PolishMode` overrides + bounded non-secure `textBeforeCursor` for opt-in Apple Intelligence continuity) and runs a bounded 15s `PostPasteCorrectionMonitor` (max 3 AX checks, `0%` idle CPU) with a 1-click Liquid Glass HUD `"Aprender ... → ...?"` suggestion pill.
- **Unified Loopback OpenAI-Compatible Local API (`CompanionServer` + `LocalAPIRequestGuard`):**
  - Added opt-in `GET /v1/health` and `POST /v1/audio/transcriptions` (`json`, `verbose_json`, `text`, `srt`, `vtt`) hardened against browser CSRF (`Origin` rejection) and DNS rebinding (strict `127.0.0.1` / `localhost` / `[::1]` `Host` validation + loopback enforcement + strict `64 KB` header / `413` `Content-Length` + `15 s` read timeout enforcement).
- **Cross-Platform iOS 26 Foundation (`SussurroCore` + `ios/` + `Specs/IOSCaptureHandoff.tla`):**
  - Added `CohereCoreML*` (ANE model store, atomic installer, frontend) and `AppleSpeechActor` alongside `CohereMetalActor` (`Nano FP16`, `Nano Q8/Q4`, `Compact 3-bit`, `2.15B Full`).
  - Added `IOSCaptureHandoffMachine` (`Specs/IOSCaptureHandoff.tla`), `KeyboardBridge`, `DictationStyleFormatter`, `CompanionClient`, `CloudKitSyncEngine`, `Scripts/export_cohere_coreml.py`, and `ios/` (`SussurroIOS`, `SussurroKeyboard`, `SussurroWidgets`, `SussurroShare`) architecture & benchmark docs.

## [0.1.0] - 2026-12-10

Initial public release of **Sussurro** — native macOS 26/27 Liquid Glass offline dictation and audio/video transcription powered in-process by [Cohere Transcribe 2.0 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) via [`BradleyFarquharson/cohere-metal`](https://github.com/BradleyFarquharson/cohere-metal) (by Bradley Farquharson).

### Added
- **In-Process Apple Silicon ASR Engine (`CohereMetalActor` + `AudioChunker`):**
  - Links `CohereMetal` directly in-process with `871 MB` memory-mapped weights (`~23.47 ms` median end-to-end latency / `218.8× RT` on `pt-BR`), defaulting to `pt`, Clean mode, and fast `INT4` decoding with 1-click switching to `INT8` or Neural Engine (`ANE`), plus zero-idle GPU `keepWarm()` active strictly during recording.
  - Added silence-aware `AudioChunker` (`Accelerate` `vDSP_svesq` / `vDSP_maxmgv`) and `transcribeStreaming(...)` for recordings over 30s, skipping silent pauses, accumulating global 10 ms word timestamps, and streaming partial transcript chunks with cooperative `Task.checkCancellation()`.
  - Safely handles `zh`/`ja` without crashing when word timestamps are enabled, and preserves word timestamps on GPU fallback when `encoder.mlmodelc` is absent.
- **macOS 26/27 Liquid Glass Live Studio, Floating HUD & Menu Bar:**
  - **Sussurro Studio (`LiveStudioView` + `HistoryWindowView`):** Automatically opens on launch, Dock/Finder reopen (`applicationShouldHandleReopen`), and media file drops; streams live progress (`%`, processed duration, `× RT` speed, ETA, cancel, and live partial text) with native Settings (`gearshape`) and About (`info.circle`) toolbar/popover buttons.
  - **Dynamic Native Menu Bar (`AppDelegate` + `SussurroApp` + `AboutView`):** Dynamically promotes activation policy to `.regular` while any titled app window (`Sussurro`, `Sobre o Sussurro`, `Ajustes`) is focused so macOS displays the full application menu bar (`⌘O`, `⌘1`, `⌘,`), returning to `.accessory` once all windows close without stealing focus on global Push-to-Talk.
  - **Virtualized Transcript Reader (`TranscriptDetailView`):** Renders 12,000+ timed words smoothly in `Segmentos` (`LazyVStack` timestamped cues with inline search), `Texto`, and lazy chunked `Palavras`, anchored by a `.safeAreaBar(edge: .bottom)` Liquid Glass playback bar (`GlassEffectContainer` + `.glassProminent` / `.glassEffect`, honoring `accessibilityReduceTransparency`) and `.txt` / `.srt` / `.vtt` / `.json` export.
  - **Floating `NSPanel` HUD (`DictationHUDView` + `HUDPanelController`):** Non-activating Liquid Glass morphing capsule (`GlassEffectContainer` + `glassEffectID`) showing live `Canvas` waveform, optional ~0.6s rolling preview, live file transcription progress + ETA, and sibling interactive cancel/Studio controls.
- **On-Demand Audio, Global Triggers & Zero-Vanishing-Text Injection:**
  - Opens `AVAudioEngine` strictly on demand with O(1) CoreAudio UID mic pinning (protecting AirPods A2DP stereo quality).
  - Global modifier Push-to-Talk + double-tap hands-free (`Right ⌥`, `Fn/Globe`, `Right ⌘`, `Right ⌃` via `CGEventTap`), zero-permission Carbon hotkey (`⌥Space`), hardened `sussurro://` URL IPC (opt-in automation by default), and Shortcuts `AppIntents` (`ToggleDictationIntent`, `PasteLastTranscriptIntent`, `TranscribeAudioFileIntent` with `.requiresLocalDeviceAuthentication`).
  - `Mutex`-cached Unicode word-boundary `ReplacementDictionary` (`22.78×` faster) and opt-in on-device Apple `FoundationModels` post-processing wrapped in `<transcript>` isolation tags.
  - Atomically persists `HistoryEntry` and `words/<entryID>.json` sidecars (`actor HistoryStore`, `0o700` dirs / `0o600` files, symlink-escape rejection, automatic legacy inline-words migration, 32 kbps `.m4a` clips `-90.3%` smaller than WAV, and fast copy for compatible local audio <= 64 MB) *before* `IsSecureEventInputEnabled()` + PID-guarded clipboard injection (`25 MB` budget).
- **Formal Verification & Public Landing Page (`Specs/` + `docs/`):**
  - Formally modeled and verified `Specs/DictationLifecycle.tla` (`1,029` states) and `Specs/PTTStateMachine.tla` (`4,718` states) with `everystate` (`everystate conform` + randomized property tests in `swift test`), eliminating all `@unchecked Sendable` conformances in `Sources/` via `Synchronization.Mutex` and Swift 6.4 `isolated deinit`.
  - Added zero-dependency bilingual (`pt-BR` / `en-US`) light/dark product website under `docs/` (including `docs/assets/og-card.png` social preview card for X & WhatsApp) with explicit [`BradleyFarquharson/cohere-metal`](https://github.com/BradleyFarquharson/cohere-metal) and [`Cohere Transcribe 2.0 Nano`](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) attribution across the website, docs, and `AboutView`.

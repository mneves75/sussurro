# Changelog

All notable changes to **Sussurro** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.2.0] - 2026-12-10

### Added
- **Live Streaming Transcription & Studio Monitor (`LiveStudioView`):**
  - Automatically opens and focuses the redesigned **Sussurro Studio** window (`1060×680`, pt-BR) on app launch, Dock/Finder reopen (`applicationShouldHandleReopen`), and immediately when dropping or selecting audio/video files.
  - Added `AudioChunker` (`Accelerate` `vDSP_svesq` / `vDSP_maxmgv`) and `CohereMetalActor.transcribeStreaming(...)` to split >30s recordings on low-energy pauses, skip silent windows, accumulate global word timestamps, and stream partial transcript text chunk-by-chunk with live `%`, processed audio duration, `× RT` speed, ETA, and an interactive **Cancelar** button (`CancelTranscription` in `DictationLifecycle.tla` / `DictationLifecycleMachine`).
  - Upgraded `AudioFileDecoder` with throttled decode progress reporting and cooperative `Task.checkCancellation()`.
- **Virtualized 12,000+ Word Reader (`TranscriptDetailView`) & Sidecar Storage (`HistoryStore`):**
  - Replaced the eager multi-thousand-button `FlowWrapLayout` on long transcripts with three fast modes defaulting to **`Segmentos`** (virtualized `LazyVStack` timestamped cue cards with inline search and active-segment tracking), **`Texto`**, and chunked lazy **`Palavras`**.
  - Moved per-entry `words` arrays out of `history.json` into symlink-safe `words/<entryID>.json` sidecar files (`0o600`), automatically migrating legacy inline arrays on load.
  - Added `HistoryStore.importExistingAudioClip(...)` to fast-copy compatible local audio files (`.m4a`, `.mp3`, `.wav`, `.aiff`, `.aac`, `.flac`, `.caf` <= 64 MB) instead of re-encoding 95-minute PCM buffers.
- **Interactive HUD & Menu Bar Progress (`DictationHUDView`, `MenuBarPopoverView`):**
  - Floating HUD shows linear transcription progress, `%`, speed (`× RT`), ETA, and a sibling interactive capsule with **Abrir Estúdio** and **Cancelar**.

### Changed & Fixed
- **Fixed `.ma` Clip Extension Bug:** Preserved alphanumeric digits in `HistoryStore.newClipDestination` so `.m4a` clips are saved cleanly as `.m4a`.
- **Faster Defaults:** Updated default `AppSettings.quantization` to `.int4` for significantly faster long-file decoding with 1-click toggle back to `.int8` in Studio, MenuBar, and Settings, plus a new `wordTimestampsEnabled` toggle.

## [1.1.0] - 2026-12-10

### Added
- **Formal TLA+ State Machines & Runtime Trace Conformance (`Specs/` + `everystate`):**
  - Modeled and verified `Specs/DictationLifecycle.tla` (989 states, 190 distinct) and `Specs/PTTStateMachine.tla` (4,718 states, 1,007 distinct) with `everystate`, uncovering and fixing a `RequestEngineReload -> StartRecording` lifecycle race.
  - Added pure `DictationLifecycleMachine` driving synchronous `DictationCoordinator` transitions plus randomized property tests (`40` seeds × `250` steps) and `everystate conform` trace verification inside `swift test`.
- **Hardened Security & Concurrency Controls:**
  - Eliminated all `@unchecked Sendable` conformances across `Sources/` via `Synchronization.Mutex` (`AudioCaptureEngine`, `ReplacementDictionary`) and Swift 6.4 `isolated deinit` (`CarbonHotKeyManager`, `ModifierPTTMonitor`, `AudioPlaybackModel`).
  - Converted `HistoryStore` to an `actor` with `0o700` directories, `0o600` files, symlink-escape rejection, and guaranteed atomic `history.json` persistence before `TextInjector.inject(...)`.
  - Added strict `URLComponents` IPC parsing (`SussurroURLParser`) + 150 ms burst cooldown, `AudioFileDecoder` SSRF defense (`isFileURL`, regular-file/size cap, `AVAssetReferenceRestrictions.forbidAll`, `maxDecodedSamples`), 512 MB AppIntents cap, and `<transcript>` prompt-injection boundary escaping in `FoundationModelsPolisher`.
  - Fixed 100% `zh`/`ja` crash when `timestamps` are requested by gracefully falling back to `timestamps: false`.
- **Empirical Hillclimb Performance & Disk Footprint:**
  - `ReplacementDictionary`: `Mutex`-cached compiled `NSRegularExpression` (**22.78x** faster on 25 rules × 500-word `pt-BR` text).
  - `SubtitleFormatter` + `AudioPlaybackModel`: O(log N) binary search `activeWordIndex` (**4,412x** faster lookup, eliminating 33 Hz word-grid re-layout).
  - `AudioCaptureEngine`: `Accelerate` (`vDSP_maxmgv` / `vDSP_rmsqv`) waveform & peak math (**2.16x** faster) + reusable conversion buffers + 32 kbps `.m4a` compressed clips (**90.3% smaller** on disk than 16-bit WAV, written off the paste critical path).
  - `HistoryStore`: compact JSON (**36.1% smaller**), POSIX `chmod`, and `AudioDeviceManager` O(1) `kAudioHardwarePropertyTranslateUIDToDevice` lookup.
- **macOS 26/27 Liquid Glass UI & Zero-Layout-Shift Polish:**
  - Floating HUD separates interactive hands-free actions into a sibling `GlassEffectContainer` capsule (zero nested glass buttons), stabilizes dimensions with tabular digits and 1 pt frame-delta filtering, and renders waveforms via `Canvas` (`WaveformCanvasView`).
  - `MenuBarPopoverView`, `HistoryWindowView` (`.confirmationDialog` on Clear All, validated media drag-and-drop), `TranscriptDetailView` (`Space` play/pause, pipeline breakdown, surfaced export errors), and `SettingsView` (resizable layout, disk footprint readout, isolated meter strip).
- **CI Optimization:** Updated `.github/workflows/ci.yml` with `concurrency` cancellation, pinned `cohere-metal` sibling checkout (`ead347d`), `.build` caching, and `swift test --skip CohereMetalIntegrationTests`.

## [1.0.0] - 2026-12-09

### Added
- **In-process `CohereMetal` ASR engine (`CohereMetalActor`)** running Cohere Transcribe 2.0 Nano natively on Apple Silicon Metal GPUs (and optional Neural Engine encoder), defaulting to `pt` (`pt-BR`), Clean mode, and 8-bit decoder precision (`~30–40 ms` latency on M5 Pro).
- **Zero-idle GPU `keepWarm()` loop** active strictly during speech capture so release-to-text latency stays minimal without idle battery drain.
- **macOS 26/27 Liquid Glass Menu Bar & Floating HUD:**
  - `LSUIElement` `MenuBarExtra` popover with instant Record/Stop, `PT`/`EN`/`Auto` & custom language support, `Clean`/`Verbatim`, `INT8`/`INT4` toggle, Apple Intelligence polish selector, and recent transcripts.
  - Non-activating `NSPanel` (`HUDPanelController`) hosting a SwiftUI `GlassEffectContainer` morphing capsule with 12-band live waveform, timer, hands-free controls, optional ~0.6s rolling live preview, and Reduce Motion / Reduce Transparency accessibility support.
- **On-Demand Audio Capture (`AudioCaptureEngine` + `AudioDeviceManager`):** CoreAudio input device enumeration & mic pinning (keeps AirPods in high-quality A2DP stereo), 16 kHz mono Float32 `AVAudioConverter`, and `AVAudioEngineConfigurationChange` tap recovery.
- **Global Triggers & URL IPC:**
  - Modifier Push-to-Talk + double-tap hands-free toggle via `CGEventTap` (Right Option, Fn/Globe, Right Command, Right Control) using device-dependent `IOLLEvent.h` modifier bitmasks, chord cancellation, and timeout recovery.
  - Carbon `RegisterEventHotKey` (`⌥Space`, zero Accessibility required).
  - Hardened `sussurro://` URL scheme (`toggle`, `start`, `stop`, `cancel`, `history`, `settings`, plus opt-in `paste-last`).
- **Zero-Vanishing-Text Pipeline (`TextInjector` + `ClipboardManager`):** Persist-before-paste, `IsSecureEventInputEnabled()` detection, multi-type `NSPasteboard` snapshot/restore guarded by `changeCount`, transient pasteboard UTIs (`org.nspasteboard.TransientType`), and `.privateState` synthetic `⌘V` immune to modifier bleed.
- **Replacement Dictionary & On-Device Apple `FoundationModels` Polish:** Unicode word-boundary regex replacement rules + opt-in local Apple Intelligence post-processing.
- **History & Word-Synced Karaoke Player:** Searchable `NavigationSplitView` history, drag-and-drop audio/video transcription (`AVAudioFile` + `AVAssetReader`), clickable 10 ms word-timestamp playback scrub, and `.txt` / `.srt` / `.vtt` / `.json` export.
- **Shortcuts & Packaging:** `AppIntents` (`ToggleDictationIntent`, `PasteLastTranscriptIntent`, `TranscribeAudioFileIntent`), `SMAppService` Launch at Login, custom Liquid Glass app icon (`Icon.icns`), hardened runtime entitlements, and Developer ID signing scripts.

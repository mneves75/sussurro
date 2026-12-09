# Changelog

All notable changes to **Sussurro** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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

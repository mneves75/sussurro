# Sussurro iOS Phase 0 Hardware Benchmarks & Falsification Log

**Status:** **Verified on physical `iMarcus` (`iPhone 18 Pro Max`, UDID `00008160-000E0C1234400036`, `Apple A20 Pro GPU`, iOS 27.3 Build 24C65, 11.32 GB RAM)** with bundled **Cohere Transcribe 2.0 Nano (Q8/Q4, 463 MB)**. Pending on-device install for `iPadProMN` (`iPad Pro 11" M1`, UDID `00008103-001E64121AEA001E`).

## Verified Build, Parity & Hardware Gates (2026-12-10)
- **Bundled Model Footprint (`SussurroIOS.app`):** `489 MB` total app bundle (`BundledModel/`: `463 MB` — `weights.bin` 462M, `alignment.json` 585K, `vocab.json` 167K, `index.json` 91K); embedded extensions remain thin (`SussurroKeyboard.appex` `5.8 MB`, `SussurroShare.appex` `5.4 MB`, `SussurroWidgets.appex` `5.5 MB`).
- **Physical `iMarcus` (`00008160-000E0C1234400036`) On-Device Suite (`xcodebuild test`):** **5/5 tests in 1 suite passed** in `10.091s` (`appGroupHandoffAndWALRoundTrip`, `machMemorySampleReturnsValidFootprint`, `keyboardLayoutEngineSupportsOfflineTypingAccentsAndIPadClearance`, `localizationAndThemesCoverPtBRAndEnUS`, `phase0DeviceTelemetryAndBenchmarks`).
- **`iPhone 18 Pro` Simulator (`45E686C2-B01C-4022-8B55-DE344866A9EF`):** **5/5 tests in 1 suite passed** in `0.957s` (confirms `SussurroIOS.app/BundledModel` Q8/Q4 ready; `#if !targetEnvironment(simulator)` skips Metal 4 JIT because Simulator GPU lacks `MetalPerformancePrimitives.h`).
- **`iPad Pro 13-inch (M5)` Simulator (`E7B55F16-D6D2-4569-B063-65D6411E973D`):** `xcodebuild build` -> **Build succeeded** (exit 0).
- **macOS `SussurroCore` + TLA+ Verification (`swift test`, `everystate`):** **69/69 tests in 17 suites passed** in `4.410s`; `DictationLifecycle.tla` (`1029` states), `PTTStateMachine.tla` (`4718` states), and `IOSCaptureHandoff.tla` (`272` states) passed with **0 errors**.
- **PyTorch Reference Parity (`Scripts/export_cohere_coreml.py --verify-pytorch`):**
  - `en_us_sample.wav` (`en`, `clean`): **PASS — token-for-token parity** with `../cohere-metal/tools/reference.py` (`29 tokens`).
  - `pt_br_sample.wav` (`pt`, `clean`): **PASS — token-for-token parity** with `../cohere-metal/tools/reference.py` (`32 tokens`).

## Measured Hardware Telemetry on `iMarcus` (`Apple A20 Pro GPU`, iOS 27.3)
| Metric | `CohereMetal` (Bundled Q8/Q4, App Foreground) | `AppleSpeechActor` (`SpeechAnalyzer`) | `CohereCoreML` (ANE `int8`) |
| --- | --- | --- | --- |
| Baseline `phys_footprint` (MB) | `47.3 MB` (`59.1 MB` cold loaded) | `47.3 MB` | _pending Core ML export install_ |
| Peak `phys_footprint` (MB) | `238.2 MB` (`EstLimit: 6144.0 MB`, `3.9%` of budget) | — | _pending_ |
| `os_proc_available_memory()` (MB) | `6096.7 MB` baseline | — | — |
| Cold Load Latency (ms) | `2628.6 ms` | — | _pending_ |
| `pt_br_sample` (4.70s, cold 1st call) | `399.5 ms` (`11.8x` RTF, `13` timed words) | `333.2 ms` | _pending_ |
| `en_us_sample` (5.19s, warm) | **`31.5 ms` (`164.9x` RTF, `11` timed words)** | `779.8 ms` | _pending_ |
| `code_switch_sample` (6.82s, warm) | **`35.3 ms` (`193.0x` RTF, `16` timed words)** | `111.2 ms` | _pending_ |
| AirPods Pro HFP First-PCM (ms) | _pending manual voice test_ | _pending_ | _pending_ |

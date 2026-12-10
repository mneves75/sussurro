# Sussurro iOS Phase 0 Hardware Benchmarks & Falsification Log

**Status:** Pending device provisioning for `iMarcus` (`iPhone 18 Pro Max`, UDID `00008160-000E0C1234400036`) and `iPadProMN` (`iPad Pro 11" M1`, UDID `00008103-001E64121AEA001E`).

## Verified Build, Parity & Simulator Gates (2026-12-10)
- **PyTorch Reference Parity (`Scripts/export_cohere_coreml.py --verify-pytorch`):**
  - `en_us_sample.wav` (`en`, `clean`): **PASS — token-for-token parity** with `../cohere-metal/tools/reference.py` (`29 tokens`).
  - `pt_br_sample.wav` (`pt`, `clean`): **PASS — token-for-token parity** with `../cohere-metal/tools/reference.py` (`32 tokens`).
- **`iPhoneOS27.3.sdk` Metal 4 Shader Syntax Check:** `xcrun -sdk iphoneos metal -std=metal4.0 -fsyntax-only` on `../cohere-metal/Sources/CohereMetal/Kernels.metal` and `Alignment.metal` -> **0 errors**.
- **`CohereMetal` `generic/platform=iOS` Compile:** `xcodebuild build -scheme CohereMetal -destination 'generic/platform=iOS'` -> **0 errors**.
- **`SussurroIOS` `generic/platform=iOS` Compile (`CODE_SIGNING_ALLOWED=NO`):** All 4 targets (`SussurroIOS`, `SussurroKeyboard`, `SussurroWidgets`, `SussurroShare`) -> **Build succeeded** (exit 0).
- **`iPhone 18 Pro` Simulator (`45E686C2-B01C-4022-8B55-DE344866A9EF`):** `xcodebuild test` / `test-without-building` -> **4/4 tests in 1 suite passed** (`SussurroIOSTests`: `appGroupHandoffAndWALRoundTrip`, `machMemorySampleReturnsValidFootprint`, `keyboardLayoutEngineSupportsOfflineTypingAccentsAndIPadClearance`, `phase0DeviceTelemetryAndBenchmarks`). Note: weight-dependent `CohereMetal`/`CohereCoreML` and `#if !targetEnvironment(simulator)` `SpeechAnalyzer` telemetry branches remain skipped in Simulator and pending on physical hardware.
- **`iPad Pro 13-inch (M5)` Simulator (`E7B55F16-D6D2-4569-B063-65D6411E973D`):** `xcodebuild build` -> **Build succeeded** (exit 0).
- **macOS `SussurroCore` + TLA+ Verification (`swift test`, `everystate`):** **47/47 tests in 13 suites passed** (including `MultilingualParityTests`, `CompanionAndSyncTests`, `IOSCaptureHandoffTests`, `StateMachinePropertyTests`, and `Trace conforms` on `DictationLifecycle.tla`, `PTTStateMachine.tla`, `IOSCaptureHandoff.tla`).

## Physical Device Provisioning Status
- `ios/project.yml` sets `DEVELOPMENT_TEAM: Q96FUTC5G8` (`iOS Development` signing certificate verified locally; `SM92FHMYS3` had no iOS Development certificate).
- `xcodebuild build-for-testing -destination "id=00008160-000E0C1234400036" -allowProvisioningUpdates` stopped solely on `No Accounts: Add a new account in Accounts settings` in Xcode (`Xcode -> Settings -> Accounts`) to register App IDs `dev.mneves.Sussurro.ios*` and App Group `group.dev.mneves.sussurro` on the Apple Developer Portal.
- Once Marcus signs into `Q96FUTC5G8` in `Xcode -> Settings -> Accounts`, install & run `SussurroIOS` on `iMarcus` (`xcodebuild test -project ios/SussurroIOS.xcodeproj -scheme SussurroIOS -destination "id=00008160-000E0C1234400036" -allowProvisioningUpdates`) and record observed telemetry from `Phase0DiagnosticsView` & `SussurroKeyboard` below:

## Telemetry Table (To Be Populated on `iMarcus`)
| Metric | `CohereMetal` (Metal 4, App Foreground) | `CohereCoreML` (ANE `int8`, App) | `CohereCoreML` (ANE `int8`, Keyboard) | `AppleSpeechActor` (`SpeechAnalyzer`) |
| --- | --- | --- | --- | --- |
| Baseline `phys_footprint` (MB) | _pending_ | _pending_ | _pending_ | _pending_ |
| Peak `phys_footprint` (MB) | _pending_ | _pending_ | _pending_ | _pending_ |
| `os_proc_available_memory()` (MB) | _pending_ | _pending_ | _pending_ | _pending_ |
| `MLComputePlan` ANE Ratio | N/A | _pending_ | _pending_ | N/A |
| Cold Load Latency (ms) | _pending_ | _pending_ | _pending_ | _pending_ |
| 2s Inference Latency (ms) | _pending_ | _pending_ | _pending_ | _pending_ |
| `FoundationModels` Co-Residency | _pending_ | _pending_ | N/A | _pending_ |
| AirPods Pro HFP First-PCM (ms) | _pending_ | _pending_ | _pending_ | _pending_ |

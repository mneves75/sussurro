# Hex keyboard audit, capture hardening, and mobile/web polish

**Baseline:** Sussurro `b465626` (0.15.1, build 41) compared against [`anomalyco/hex`](https://github.com/anomalyco/hex) at `dc0f6c0` (4,063 tracked files, including all commits since Sussurro’s prior snapshot `584c4c7`).

## High-leverage findings applied in 0.16.0 (build 42)

| # | Finding | Source | Files | Status |
| --- | --- | --- | --- | --- |
| 1 | Tapping a suggestion followed by `, . ! ? ; :` left a stray space before punctuation, and mid-sentence Space/suggestion doubled an existing following space. | Hex `SmartPunctuation.swift`, `FullKeyboardEngine+SmartSpace.swift` | `Sources/SussurroCore/IOS/KeyboardSmartPunctuation.swift`, `ios/SussurroKeyboard/KeyboardViewController.swift` | Implemented |
| 2 | Prose fields emitted straight quotes and `--` instead of smart quotes (`“ ” ‘ ’`) and em dash (`—`), and dictation delivery lacked leading-space / trailing-separator awareness. | Hex `SmartPunctuation.swift`, `#4933` | `Sources/SussurroCore/IOS/KeyboardSmartPunctuation.swift`, `ios/SussurroKeyboard/KeyboardViewController.swift` | Implemented |
| 3 | Holding Shift while typing multiple letters (chorded Shift) dropped to lowercase after the first letter; auto-capitalization missed closing quotes/ellipsis and `contextBefore == nil` with `hasText == true`; `. - ? ! $ " '` lacked hold punctuation variants. | Hex `ShiftStateMachine.swift`, `#4996`, `AccentPicker.swift` | `Sources/SussurroCore/IOS/KeyboardPlaneMachine.swift`, `Specs/KeyboardPlane.tla`, `ios/SussurroKeyboard/SussurroKeyPlaneView.swift`, `ios/SussurroKeyboard/KeyboardLayoutEngine.swift` | Implemented |
| 4 | Folded iPhone Duo cover screen (`466 pt`) and iPhone SE (`<700 pt`) layout metrics needed OS-gated inset (`18.5 pt` on iOS 27.3+, `6.5 pt` before) and `42 pt` key height. | Hex `#4871` (`51fd13a`), `KeyboardLayout.swift` | `ios/SussurroKeyboard/SussurroKeyboardLayout.swift` | Implemented |
| 5 | Stopping dictation under `0.30 s` showed an error toast; Lockdown Mode silently hopped to the host app; WebKit capture hardcoded Portuguese errors and timed out during transient iOS audio interruptions. | Hex `EmptyCapture.swift`, `KeyboardCaptureAvailability.swift`, `KeyboardCaptureWatch.swift` | `Sources/SussurroCore/IOS/KeyboardAudioStream.swift`, `ios/SussurroKeyboard/WebKitKeyboardCapture.swift`, `ios/SussurroKeyboard/SussurroStripView.swift`, `ios/SussurroKeyboard/KeyboardViewController.swift` | Implemented |
| 6 | `DictationCoordinator.bootstrap()` history load task did not check `Task.isCancelled` after awaiting disk I/O. | `improve` audit | `Sources/SussurroCore/Pipeline/DictationCoordinator.swift` | Implemented |
| 7 | Five-pass UI polish (`/break-ui`, `/fix-layout-shift`, `/mobile-native`, `/improve-animations review`, `/emil-design-eng`) across iOS views and `docs/`. | Five-pass polish | `ios/SussurroIOS/{SetupSheetIOSView,DictationSettingsIOSView,HexHomeIOSView,LearningIOSView,ModelManagerIOSView,CompanionSettingsIOSView,TranscriptDetailIOSView}.swift`, `docs/{index.html,styles.css}` | Implemented |

## Considered and rejected (not worth doing / out of scope)

- **Whisper Android em-dash suppression (`c4eba13`)**: Specific to Whisper’s English decoder on Android; Sussurro uses Cohere Transcribe 2.0 Nano and Kirinki-110M.
- **Linux VA-API / Windows capture / meeting diarization / screenshot editor commits in Hex**: Desktop platform features unrelated to Sussurro’s macOS/iOS dictation and keyboard scope.
- **Eager clipboard content extraction (`CopiedParts.kt`)**: On iOS 16+, reading `UIPasteboard.general.string` before an explicit tap triggers the system Paste permission banner; Sussurro intentionally checks only `hasStrings` until tapped.
- **Whisper / `"like"` cleanup guard (`a0e668f`)**: Verified `DictationStyleFormatter.hesitationFillerRegex` already excludes `"like"`.

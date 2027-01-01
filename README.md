# Sussurro

Native **macOS 26/27 (Tahoe) Liquid Glass** menu bar dictation and local transcription app powered in-process by [Cohere Transcribe 2.0 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) on Apple Silicon Metal GPUs via [`BradleyFarquharson/cohere-metal`](https://github.com/BradleyFarquharson/cohere-metal) (by Bradley Farquharson).

**Zero Python at runtime. 100% offline speech recognition. Built for `pt-BR` and 13 other languages.**

**[Website (pt-BR / en-US)](https://mneves75.github.io/sussurro/)** · **[Security & Privacy](SECURITY.md)** · **[Changelog](CHANGELOG.md)**

> **Sussurro v0.17.1** runs on Apple silicon Macs, iPhones and iPads with system version 26 or later (source build 44). [Watch both demos in Brazilian Portuguese or US English](https://mneves75.github.io/sussurro/) or [read the changes](CHANGELOG.md#0171---2027-01-01).

## iPhone and iPad

Source **0.17.1 (44)** targets the Mac and iOS. The App Store archive targets **1.0 (44)**. Public availability depends on Apple approval.

The keyboard uses the letters you typed, the positions of your taps and the words around them. It works offline with Portuguese and English in the same sentence. Type `transcri` and tap **transcrição**. Press Space after `mensage` for **mensagem**, or after `meu pais` for **meu país**. The same keyboard keeps **meus pais**. Backspace undoes the last correction. Repeated rejections teach the keyboard to avoid that change. Open **Keyboard → Learning** or **Dictation → Learning** to see what the keyboard remembers. You can turn learning off, forget a word, restore an individual suggestion or clear everything learned. Personal vocabulary and explicit replacements stay available.

## What changed in 0.17.1

The keyboard now has 216,668 offline dictionary entries. It reuses the dictionary index and postpones slower spelling checks while you type. With Portuguese first, try `famila` and press Space for **família**. With English first, **as series** stays in English.

## What changed in 0.17.0

Choose English or Brazilian Portuguese for the interface independently of what you dictate. In the iOS dictionary, swipe to remove a word or rule and tap **Undo** to restore it. A newer rule for the same text takes priority. Try typing `meu avo` and `minha avo` with Portuguese first. Space selects **avô** or **avó** from context.

## What changed in 0.16.0

Applies learnings from auditing `anomalyco/hex` (`dc0f6c0`) plus a five-pass mobile and web UI polish: suggestion punctuation joiners, mid-sentence held space, smart quotes and em dashes (`--` → `—`), chorded Shift, quick punctuation/currency hold variants, smart dictation boundary spacing, quiet `<0.30 s` short-tap stop, inline Lockdown Mode hint, WebKit audio interruption resilience with localized errors, Duo/SE keyboard metrics, and Dynamic Type / AX5 + mobile-native web polish. See [the changes](CHANGELOG.md#0160---2026-12-31).

## What changed in 0.15.1

Combines the `0.14.1` keyboard/vocabulary fixes (#33), the twelve `0.15.0` performance wins (#45), and stronger `pt-BR` keyboard accent restoration, slip ranking and lexicon curation (#46). See [the changes](CHANGELOG.md#0151---2026-12-31).

## What changed in 0.15.0

Less waiting and less memory. When the paired Mac refuses the connection, the iPhone tries its Tailscale address, if there is one, without the 12-second wait. If neither address connects, Automatic routing uses the iPhone's own engine. An interrupted model download can continue where it stopped. Large replacement dictionaries, long English recordings and imported files need less processor time or memory. The gains were measured on a Mac. See [the numbers](CHANGELOG.md#0150---2026-12-30).

## What changed in 0.14.1

Each keyboard prompt belongs to the field where you started it. Switching fields or closing the keyboard clears the draft. If the app reports a field change late, the keyboard discards the key that detected the change to keep private text out of the new field. Resume typing once the prompt closes. Editing a request cancels the pending answer.

In **Dictation**, entering a word you already saved shows its spelling and keeps your input. Manual entry allows distinct accented spellings. Import flags accent differences for review. When reviewing a transcription, you can reuse an exact saved spelling for a new replacement. Turn on **Always replace** to create the rule.

To remove a phrase, leave **Replace with** completely empty. A space counts as replacement text. The rule preserves the spaces on either side of the phrase, so removing a word in mid-sentence can leave two spaces.


## Dictation and learning

Dictate, then switch conversations. The recording is saved before insertion. Check the new field and tap **Insert here** once, or recover the transcript from History. You can also compare a new transcription with the original before replacing it. On Mac, Sussurro rechecks the active field before paste and automatic Return.

In **Keyboard → Learning**, try a practice dictation or turn on optional touch calibration for practice. Ordinary typing does not use that calibration. The dotted meter is available during recording. The live text experiment is restricted to development builds. See [the measurements and remaining checks](plans/011-implementation.md).

## Find your way around

- **Mac.** Open the menu bar waveform for recording, Studio, History and Settings. The Settings sidebar groups preferences by task. Choose **Sobre o Sussurro** for the installed build, active engine, model and project links.
- **iPhone and iPad.** The dictation button stays within reach when you scroll. Tap the information button on Home for **About Sussurro**. In History, open a recording to play it, compare original and formatted text, or export it.
- **Dictating from the keyboard.** Allow Full Access and microphone access for dictation. Tap the blue **Dictate** button to start and the red **Stop** button to transcribe. Tap **×** to discard the recording. You can also hold to talk and release to transcribe, or slide up before the hold starts to choose a style. If the destination changes, the dictation stays in History. Tap **Insert here** to use the new field. You can type without Full Access.
- **Keyboard appearance.** Choose **Automatic** under **Key Color Theme** to follow the active field in light and dark mode. The other six choices keep the key colors fixed. Suggestions and menus still follow the host.
- **Key feedback.** In Keyboard settings, turn **Key sounds** on or off independently from **Haptic feedback**. The system controls audible clicks. The extension requires Full Access for haptics. The optional number row stays visible on all typing layers. See the [keyboard measurements](docs/ios-benchmarks.md) and [website checks](docs/web-benchmarks.md).
- **Bilingual typing.** In **Keyboard → Typing and suggestions**, **Both** suggests Brazilian Portuguese and US English words by default. The last two words decide which language goes first, then your dictation language. Choosing one language gives it priority while protecting words from the other. Space completes a word only when a single last letter is missing and one word clearly fits. Tap a suggested contraction if you meant “I’ll” instead of “ill”.
- **Swipe to type.** In a normal text field, slide through the letters of a word and lift. Try “hello” and “coração”. The keyboard adds a space between words. Tap an alternative on the strip or press Backspace immediately to remove the last swipe. To cancel a swipe, take your finger well off the keys before you lift it. A slide shorter than a key still corrects a tap. Tap names and words that the [word lists](THIRD_PARTY_NOTICES.md#keyboard-word-lists) lack. You can turn swiping off separately from autocorrect. The emoji panel keeps recent choices stable while you type. Tap **ABC** to return to letters.
- **Optional next word.** Enable autocorrect and **Suggest with Apple Intelligence** on a supported device. After two or more words and a space, pause briefly. Tap the suggestion to insert it. Standard dictionary suggestions remain available when the model is unavailable.
- **History and vocabulary.** Open a recording to compare a new transcription before replacing the saved version, or review a spelling before adding it to your vocabulary. In Dictation settings you can preview a list of terms, one per line. Conflicts and duplicates are shown before you save.

See [keyboard changes and measurement instructions](plans/011-implementation.md) for practice, local preview and the bilingual replay experiments.

## What changed in 0.12.2

Fast typing on slow web pages keeps its order when the keyboard corrects a word. Before, the next letter could land inside the word. A correction now changes only the letters that differ. See [the measurement](docs/ios-benchmarks.md#corrections-in-web-pages-build-33) and [the release notes](CHANGELOG.md#0122---2026-12-26).

## What changed in 0.12.1

You can cancel a swipe: move your finger up over the suggestions, or off the side of the keyboard, and lift it there. Version 0.12.0 still wrote a word. See [the release notes](CHANGELOG.md#0121---2026-12-25).

## What changed in 0.12.0

Swipe typing on iPhone and iPad now finds “Flamengo”, “você” and most other words. On swipes recorded from other people, 0.11.0 inserted nothing for 13% to 23% of them, and now nearly every swipe inserts a word. The Portuguese list grew from 30,644 to 112,425 words, and swipes, suggestions and corrections share it. A key responds before anything else happens, and a letter no longer waits for the iOS spelling dictionary.

Space turns “concerteza” into **com certeza** and leaves “levinho” and “Casio” alone. These results come from recorded swipes and the iPhone simulator. See [the measurements and limits](docs/ios-benchmarks.md#swipes-and-typing-in-build-31) and [the release notes](CHANGELOG.md#0120---2026-12-24). The Mac app has no user-visible changes in this version.

## What changed in 0.11.0

The iOS keyboard has a new Portuguese and English dictionary. TestFlight 1.0 (29) had two short lists, but they only filled slots that iOS left empty, so they rarely appeared. It could also change words you typed correctly, such as “friday” to “Frida” or “joão” to “jogo”. Two lists of about 30,000 words each now supply the suggestions in order of use, and a word on either list never becomes another word.

In English text, Space fixes “im”, “thats” and “whats”. In Portuguese “whats” stays, because it means WhatsApp. Handles, paths and links stay as typed, and the keyboard never suggests vulgar words. These results come from the iPhone simulator. See [the measurements and limits](docs/ios-benchmarks.md#0110-build-30-keyboard-dictionary) and [the release notes](CHANGELOG.md#0110---2026-12-23). The Mac app has no user-visible changes in this version.

## What changed in 0.10.0

Update both devices before pairing. Copy a fresh code from the Mac and check the address in **Privacy & Sync** on iPhone or iPad. Companion checks the Mac’s certificate and uses TLS 1.3. Quitting the Mac app clears its identity, so pair again after relaunch. Choosing **Local On-Device Only** cancels a pending pairing. The local OpenAI-compatible API now listens separately on loopback, port 8421 by default. [Pairing and recovery](SECURITY.md#companion--local-openai-api-hardening).

Shared audio can be up to 512 MB and two hours long. If saving a clip fails, the app keeps the recovery copy. A later attempt can finish saving the clip without transcribing it twice.

Kirinki’s English Clean mode now keeps ambiguous amounts and chained corrections intact. Earlier versions could turn “five hundred fifty, wait five hundred sixty dollars” into “$55,560”. Compare important amounts, dates and quantities with the recording. On Mac the app prepares Kirinki at launch and retries a failed preparation. See [the release notes](CHANGELOG.md#0100---2026-12-22).

## What changed in 0.9.3

Before pairing with a Mac, the iPhone and iPad app now shows **Cancel** next to **Allow & Confirm**. iOS 26 was hiding the cancel button. Unpairing also stops a pairing in progress. **Labs & Diagnostics** no longer calls its on-device readings "telemetry". See [CHANGELOG.md](CHANGELOG.md#093---2026-12-22).

## What changed in 0.9.2

Adds explicit in-app Privacy Policy links, on-device model disclosures (including optional **Kirinki-110M**), `FileTimestamp` (`C617.1`) in `PrivacyInfo.xcprivacy`, updated microphone usage strings, versioned pre-pairing consent for the optional Mac Companion, `CompanionSessionController` + `forceCancel()` request isolation (including `SRBR` responses), atomic Keychain updates (`SecItemUpdate`), and cross-process-safe `LearnedWordsStore.reload(prunePersisted:)`. See [SECURITY.md](SECURITY.md) and [CHANGELOG.md](CHANGELOG.md#092---2026-12-22).

## What changed in 0.9.1

The demo films now download up to 59% fewer bytes. Browsers that decode AV1 smoothly get AV1 copies, and the rest get H.264 files that are 20% smaller. If an AV1 film fails, playback continues in H.264 from the same point. `cohere-metal` moves to `6a63cfa`, and the Swift gate runs on Swift Build. CI skips the native jobs for prose-only changes and reuses iOS compile results. See the [web report](docs/web-benchmarks.md).

## What changed in 0.9.0

Adds the optional strictly English-only **Kirinki-110M + Kirinki-Edit-14M + OfflineITN** Core ML bundle (`74.15 MB` ZIP, SHA-256 verified) alongside multilingual **Cohere Transcribe 2.0 Nano** (`cohere-metal 3ff826a`), unifies archive installation behind `VerifiedArchiveInstaller`, adds `SRBR` delta-centisecond binary Companion responses (73% smaller than JSON+LZFSE for 208 words of ordinary text), splits `KeyboardEmojiController` and `KeyboardDictationEngine` out of `KeyboardViewController`, expands formal verification to **14 TLA+ models (`4,579` distinct states, `everystate 0.4.13`)**, splits CI into parallel `swift-core` and `ios-keyboard` jobs, and trims `5.48 MB` of dead landing-page assets (median LCP `1,282 -> 1,014 ms`, 0 layout shifts). See the [benchmarks](docs/ios-benchmarks.md) and [web report](docs/web-benchmarks.md).

## What changed in 0.8.2

After a memory warning, the keyboard waits for both offline lists before showing spelling guesses or personal completions. It refreshes the current word even with swipe typing off. Turning off autocorrect stops automatic learning. Try “minha saude” and “Espero que a saude”. The keyboard accents the noun and leaves the verb alone. At the start of a field it favors “saúde”. Press Backspace once to keep the verb.

Opening emojis hides Paste. Reopening the keyboard during a confirmation restores suggestions. [See the layout and typing checks](docs/ios-benchmarks.md).

## What changed in 0.8.1

The keyboard checks typed words against two local lists of 30,000 entries each alongside iOS spelling. Try typing “informacoes” or “freind” followed by Space. Tap the literal to keep it or press Backspace once to undo a correction. Words recognized by either system dictionary usually stay as typed. The local lists cover common words and can miss names, short words and errors at the first or last letter.

The suggestion strip gives the primary replacement more room when there is no third choice. Emoji categories show complete rows at rest. The selected category uses a single highlight in light and dark mode. [See the keyboard checks](docs/ios-benchmarks.md).

## What changed in 0.8.0

When paired with a Mac in Automatic mode, the iOS app uses local recognition for overlapping previews after the first useful Mac result. The full recording still follows your chosen final route. A controlled eight-second loopback replay sent and received 88% fewer HTTP bytes. Device energy use and recognition latency still need a hardware run.

The host gives a fresh keyboard request priority over recovery. If the host is already busy, it asks you to try again. Home and keyboard Stop finish the original recording once. When formatted text is missing, History, paste and export use the original transcript. [Read the measurements and limitations](docs/ios-benchmarks.md) or [replay the public page](docs/web-benchmarks.md).

## Highlights

- **In-Process Metal Inference (`~20–35 ms`):** Links `CohereMetal` directly inside `actor CohereMetalActor`, keeping 871 MB weights mmap'd once. Calls `engine.keepWarm()` strictly while recording so M5 Pro GPU clocks stay hot without idle battery drain.
- **Formally Verified Lifecycle (`everystate` TLA+):** Core dictation, Push-to-Talk, iOS capture handoff and host ownership, keyboard interaction, keyboard planes, keyboard audio, keyboard capture ownership, warm-session, paste delivery, audio capture lifecycle, companion session, companion routing, engine routing, and model install lifecycle state machines are modeled in `Specs/` (15 TLA+ models, `5,090` distinct states), model-checked, and trace-verified (`everystate conform`) in CI.
- **Keyboard audio.** The local meter waits for a real microphone signal. If the stream stalls, the keyboard ends capture and processes any audio it received. Warm sessions send the keyboard a level every 150 ms while recording.
- **Recover dictation on iOS.** With Full Access enabled, tap the history icon beside the voice key to choose from five recent transcripts. The menu loads saved text on demand. If the destination changes, an eligible field offers **Insert here** for 12 seconds. Otherwise the saved transcript remains in History. It does not collect clipboard history.
- **Keyboard and Mac Companion.** The keyboard supports slide-to-select accents, a spacebar trackpad and three suggestion slots. Its voice bar shows the dictation language and recent levels during local and app-assisted dictation. On a 10-second synthetic signal the existing `SRB2` codec sent 44,165 B versus 98,967 B with `SRB1`. The [benchmarks](docs/ios-benchmarks.md) distinguish request bodies, response bodies and total traffic.
- **Tuned for `pt-BR` Out of the Box:** Defaults to Portuguese (`pt`), Clean mode, and **4-bit decoder precision (`INT4`)** for fast long-file throughput and real-time responsiveness, with 1-click switching to `INT8` (max precision), `EN`, `Auto`, or Neural Engine (`ANE`).
- **Live Streaming Studio & Virtualized Reader:** Opens straight into the **Sussurro Studio** (`1060×680`) with chunk-by-chunk live text streaming (`AudioChunker`), real-time `%`, `× RT`, ETA, instant cancellation, and a lazy `LazyVStack` segmented transcript reader capable of scrolling 12,000+ timed words smoothly.
- **Authentic macOS 26/27 Liquid Glass UI:** Non-activating floating `NSPanel` HUD (`GlassEffectContainer` + `.glassEffect`) over full-screen apps, `LSUIElement` menu bar popover, native sidebar Settings, and `NavigationSplitView` History.
- **Zero-Vanishing-Text Verified Paste:** Atomically persists `HistoryEntry` to the `HistoryStore` actor (`0o600`) *before* pasting, detects `IsSecureEventInputEnabled()`, guards AX IPC with `AccessibilityTimeoutGuard`, resolves `⌘V` across Dvorak/ABNT2/non-Latin layouts (`UCKeyTranslate`), skips definitely non-editable controls, snapshots **all** `NSPasteboardItem` types (up to 25 MB), restores via `Mutex`-backed `NSPasteboardItemDataProvider` read receipts + `changeCount` guard, and runs bounded non-blocking paste verification.
- **AirPods A2DP Protection, All-Format Audio & Tail Drain:** Opens `AVAudioEngine` strictly on demand with `kAudioDevicePropertyDeviceIsAlive` CoreAudio UID pinning, supports `Float32`/`Float64`/`Int16`/`Int32` planar & interleaved mics, retires engines off `@MainActor` via `AudioEngineRetirementDrain`, adds cancellable PTT tail-drain (`120 ms`), and saves compact 32 kbps `.m4a` clips (~90% smaller than WAV).
- **Word-Synced Karaoke Player & Hardened File Transcription:** Drag and drop `.wav`, `.m4a`, `.mp3`, `.flac`, `.aiff`, `.mp4`, or `.mov` files (guarded with `AVAssetReferenceRestrictions.forbidAll` + size/duration caps), click any 10 ms timestamped word (`O(log N)` binary search scrub), and export `.txt`, `.srt`, `.vtt`, or `.json`.
- **Code/URL-Safe Dictionary, Auto-Learning & Loopback OpenAI API:** `O(N)` `ProtectedSpanScanner` protects URLs, emails, and backtick code spans; bounded 15s `PostPasteCorrectionMonitor` offers 1-click rule learning (`0%` idle CPU); per-app `PolishMode` routing feeds bounded cursor context into Apple `FoundationModels`; and opt-in CSRF/DNS-rebinding-hardened `POST /v1/audio/transcriptions` exposes Cohere Metal over `127.0.0.1`.

---

## Global Triggers & URL Automation

| Trigger | Behavior | Permission |
| --- | --- | --- |
| **Hold Right Option (`⌥`)** | Push-to-Talk (cancels automatically if chorded with another key) | Accessibility |
| **Double-tap Right Option (`⌥`)** | Hands-free toggle (tap again to stop) | Accessibility |
| **`⌃⌘V`** | Paste the most recent transcript without submitting it. Enable in Settings. | Opt-in + Accessibility |
| **`⌥ Space`** | Standard Carbon global toggle | None |
| **`sussurro://toggle` \| `start` \| `stop` \| `cancel`** | URL scheme IPC (`open -g sussurro://toggle`) | None |
| **`sussurro://history` \| `settings`** | Open Sussurro windows directly | None |
| **`sussurro://paste-last`** | Opt-in re-paste (disabled by default in Settings) | Opt-in + Accessibility |

---

## Requirements & Setup

1. **macOS 26+** on Apple Silicon + **Xcode 27+ with Swift 6.4** (tested on macOS 27.3, Apple M5 Pro, Xcode 27.3 / Swift 6.4.4).
2. Clone Sussurro (SwiftPM fetches [`BradleyFarquharson/cohere-metal`](https://github.com/BradleyFarquharson/cohere-metal) pinned at `f48edd5f476d1e65d2cb652f2f1a6458dce51aec` automatically — no sibling checkout needed to build) and either export the Cohere Transcribe 2.0 Nano weights to `~/.cache/cohere-metal/nano` using `cohere-metal/tools/export.py`, install the optional Apple Neural Engine Core ML v2 bundle from [`WhisperNotesHQ/cohere-transcribe-2-nano-coreml`](https://github.com/WhisperNotesHQ/cohere-transcribe-2-nano-coreml) (`519 MB`, 5/15/35 s windows + 10 ms word timestamps) via `./Scripts/fetch_cohere_coreml.sh`, or install the optional English-only [`FeanorLabs/Kirinki-110M`](https://huggingface.co/FeanorLabs/Kirinki-110M) bundle (`74.15 MB` ZIP, pre-compiled `.mlmodelc` + Edit-14M + OfflineITN) via `./Scripts/fetch_kirinki_coreml.sh`.
3. Build, sign with Developer ID, and install into `/Applications/Sussurro.app`:

```sh
INSTALL_APPS=1 ./Scripts/package_app.sh release
```

Before you give the app to anyone else, run `./Scripts/notarize_app.sh`. It uploads the installed app to Apple, waits for approval and attaches the ticket, so other Macs open it. It needs the `asc` command, signed in with `asc auth login`.

`./init.sh` and CI use SwiftPM's default Swift Build. The deprecated native backend (`swift test --build-system native`, or `SWIFTPM_BUILD_SYSTEM=native` for packaging) cannot find the FoundationModels macro plugin on Xcode 27.2. Use it only on a toolchain where it still builds. The packaging script queries the selected backend for the binary and resource bundle paths.

For iOS, open the generated project, select your development team and a paired device, then run the SussurroIOS scheme. See [iOS architecture](docs/ios-architecture.md) for keyboard, model and App Group requirements.

```sh
./init.sh check
./Scripts/stage_ios_bundled_model.sh
xcodegen generate --spec ios/project.yml
xcodebuild test -project ios/SussurroIOS.xcodeproj -scheme SussurroIOS -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

---

Install [Everystate](https://github.com/mattzcarey/everystate) on your `PATH` before running `./init.sh check` or `swift test`. All fifteen trace checks require it. CI caches the SHA-256 verified `0.4.14` binary. `./init.sh check` runs the fast Swift tests in sequence so unrelated tests cannot delay clipboard callbacks on the main actor. Concurrency tests still exercise simultaneous operations. The fast suite skips `IntegrationTests`. Run `./init.sh check-models` for live Core ML (and Metal when `~/.cache/cohere-metal/nano/weights.bin` exists) integration tests.

The UIKit CI step uses the checked-in Xcode project and a simulator-only resource directory without speech weights. It runs the host, keyboard and recovery tests on an available iPhone with iOS 26 or later. Only `phase0DeviceTelemetryAndBenchmarks` requires real weights and is excluded. A run with zero passing tests fails. A runner without that simulator fails the job. Always stage real weights and run the full iOS scheme locally before installation.

## Architecture

```text
Sources/
├── SussurroCore/              # Pure headless Swift 6.4 library (macOS + iOS)
│   ├── Audio/                 # CoreAudio liveness + all-format AVAudioEngine + off-main AudioEngineRetirementDrain
│   ├── Companion/             # Opt-in CompanionServer + CSRF/DNS-rebinding-hardened /v1/audio/transcriptions
│   ├── Engine/                # TranscriptionEngine, CohereMetalActor, CohereCoreML*, AppleSpeechActor, AudioFileDecoder
│   ├── Hotkeys/               # CarbonHotKeyManager + CGEventTap ModifierPTTMonitor
│   ├── IOS/                   # KeyboardBridge handoff, IOSHostWork, keyboard machines
│   ├── Injection/             # AccessibilityTimeoutGuard, UCKeyTranslate, DeliveryTargetAssessment, PasteVerifier, TextInjector
│   ├── Models/                # Settings, AppPolishOverride, languages, history & metrics types
│   ├── Pipeline/              # DictationCoordinator, ProtectedSpanScanner, DictationContextSnapshot, DictionaryCorrectionDetector
│   ├── Storage/               # Persistent history.json + words/ sidecars + M4A/audio clip vault
│   └── Sync/                  # CloudKitSyncEngine
└── SussurroApp/               # Thin macOS 26/27 Liquid Glass UI shell
    ├── HUD/                   # Non-activating NSPanel + SwiftUI GlassEffectContainer pill + auto-learn prompt
    ├── Integration/           # AppIntents (ToggleDictation, PasteLastTranscript, TranscribeAudioFile)
    ├── MenuBar/               # MenuBarExtra (.window) popover with live progress + Settings/About icons
    └── Windows/               # Live Studio + Virtualized Reader + About + 7-tab Settings
ios/                           # iOS/iPadOS 26 host app, SussurroKeyboard, SussurroWidgets, SussurroShare
docs/                          # Bilingual (pt-BR / en-US) light/dark GitHub Pages site + architecture ADRs
```

## Credits

- **[`BradleyFarquharson/cohere-metal`](https://github.com/BradleyFarquharson/cohere-metal)** by Bradley Farquharson — native Apple Silicon Metal / ANE inference runtime powering Sussurro in-process with zero Python at runtime.
- **[`WhisperNotesHQ/cohere-transcribe-2-nano-coreml`](https://github.com/WhisperNotesHQ/cohere-transcribe-2-nano-coreml)** by Whisper Notes (Apache 2.0) — Core ML INT8 conversion (`5/15/35 s` adaptive encoder, multifunction `prefill` + `main` decoder, sparse BF16 CTC + boundary word timestamps).
- **[`Cohere Transcribe 2.0 Nano`](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano)** by Cohere Labs — open-weight multilingual speech recognition model (Apache 2.0).

## License

MIT License — see [LICENSE](LICENSE). Underlying model weights are released by Cohere Labs under Apache 2.0.

# Sussurro iOS & iPadOS Architecture

**Status:** v0.17.1 (build 44) · host, keyboard (hardened `mmap` v2 index, deferred mid-word probes, octave-major glide decoder, cached key-plane UIKit geometry, smart punctuation & chorded Shift), Kirinki-110M English stack, Companion consent & isolation, Live Activities and sharing
**Minimum Platform:** iOS 26.0 / iPadOS 26.0 (`TARGETED_DEVICE_FAMILY: "1,2"`, 8 GB+ Apple Silicon iPhones & M-series iPads)
**App Group:** `group.dev.mneves.sussurro`
**URL Scheme:** `sussurro-dictation://`

---

Both dictionary entry points use the same vocabulary form. Removed entries stay in a view-local undo stack until dismissal. Restoration checks for newer rules, updates deletion markers and reads the saved settings back before reporting success. Copy feedback is scoped to the displayed text. A stop confirms saving only after the history commit.

## 1. Target Topology

| Target | Bundle ID | Role |
| --- | --- | --- |
| `SussurroCore` | SwiftPM Library | Cross-platform domain, 15 formally modeled state machines (`DictationLifecycleMachine`, `PTTStateMachine`, the `KeyboardBridgeStore` capture handoff, `IOSHostWork`, `KeyboardInteractionMachine`, `KeyboardPlaneMachine`, `KeyboardAudioStream`, `KeyboardCaptureOwnership`, `WarmSessionMachine`, `PasteDeliveryMachine`, `AudioCaptureLifecycleMachine`, `CompanionSessionMachine`, `CompanionSessionController`, `EngineRoutingMachine`, `ModelInstallLifecycleMachine`), `HistoryStore`, `ReplacementDictionary`, `FoundationModelsPolisher`, `SubtitleFormatter`, `CohereCoreMLActor`, `KirinkiCoreMLActor`, `KirinkiEditActor`, `OfflineITNFormatter`, `VerifiedArchiveInstaller`, `AppleSpeechActor`, `KeyboardBridge`, `CompanionBinaryResponseCodec`, `MachMemoryTelemetry` |
| `SussurroMac` (or `#if os(macOS)` inside `SussurroCore`) | SwiftPM | macOS-only `AudioDeviceManager`, `CarbonHotKeyManager`, `ModifierPTTMonitor`, `TextInjector`, `DictationCoordinator`, and Phase 5 `CompanionServer` |
| `SussurroIOS` | `dev.mneves.Sussurro.ios` | Host app: Liquid Glass Live Studio, History + word-synced playback, File Transcriber, Model Manager, Companion pairing, Onboarding, and Phase 0 Hardware Diagnostics |
| `SussurroKeyboard` | `dev.mneves.Sussurro.ios.keyboard` | Custom Keyboard Extension (`UIInputViewController`): App Review 4.4.1 Full-Access-OFF QWERTY + Voice Bar, extracted `KeyboardEmojiController` + `KeyboardDictationEngine`, `WebKitKeyboardCapture`, `LoadGuard` + `os_proc_available_memory` gating |
| `SussurroWidgets` | `dev.mneves.Sussurro.ios.widgets` | ActivityKit Live Activity + Dynamic Island recording HUD, Control Center toggle, Lock Screen widget, Action Button `AppIntents` |
| `SussurroShare` | `dev.mneves.Sussurro.ios.share` | Share Extension accepting `public.audio` and `public.movie` (WhatsApp, Voice Memos, Files) |
| `SussurroIOSTests` | XCTest / Swift Testing | Simulator & device tests for `KeyboardBridge`, `IOSHostWork`, `CohereCoreMLInstaller`, `MachMemoryTelemetry`, and Full-Access-OFF typing |

---

### Host and extension surfaces

Home uses one column on compact displays and at accessibility text sizes, and two columns when space permits. The bottom safe-area bar holds the dictation action. The information button opens `AboutIOSView`, which reads both version keys from the app bundle. Settings summaries use the current model values. The share extension copies provider data during the provider callback and tells the user to open Sussurro if the system declines the handoff.

The keyboard resolves ambiguous spellings locally in either language priority. Short cues such as “Agora faca”, “Quero que você faca”, “Quero que voce”, “Por favor, faca”, “Você esta” and “I cant” select the automatic correction. “Uma faca” and “Quero uma como esta” keep the literal. This is a small set of rules, separate from model predictions. Custom expansions and protected words take precedence. No context leaves the keyboard for this decision.

On a word boundary the controller checks the field policy and the original document snapshot again. A selection, a missing or changed document identifier or a cursor inside a word blocks the edit. Backspace immediately after a space, punctuation or Return restores the original spelling and suppresses the next replacement when the host still exposes the full corrected suffix. Run `contextualCorrections` in SwiftPM and `contextualCorrectionCommitsAndRevertsInUIKit` in the iOS scheme.

`IOSKeyboardPreferences` stores dictionary choice, autocorrection, recent emoji and the opt-in model switch. `KeyboardNextWord` accepts up to six words at the end of an eligible field. After a 420 ms pause the controller checks the document again, requests one local suggestion, and checks the snapshot again on display and insertion. The model never replaces text automatically. The standard suggestion engine handles unavailable models and memory pressure.

### Keyboard planes and feedback

`KeyboardPlaneMachine` owns the five layers. Lowercase and uppercase support one-character Shift overrides and chorded Shift holds (including holding Shift at sentence start without cancelling uppercase), for fifteen reachable states. Context changes can change automatic casing. A manual selection survives another notification. Typing consumes a one-shot Shift, while holding Shift keeps uppercase until release. Caps Lock and symbol layers persist. Switching documents starts a fresh machine. The [TLA+ model](../Specs/KeyboardPlane.tla) covers layer changes, context, Shift, lock, chorded release and typing. The UIKit adapter handles timing and field traits.

The input view observes UIKit style, accessibility contrast, legibility, text size and reduced transparency. Automatic follows the input view’s effective appearance. The document proxy can still report the previous style after a change in the host. The controller repaints visible surfaces without rebuilding the key rows. Fixed themes only customize the keycaps and their callouts. See the [Hex palette reference](https://github.com/anomalyco/hex/blob/3c6589b3d9acc3aa86aa38c4d270c67f60186f84/ios/HEXShared/FullKeyboard/FullKeyboardPalette.swift).

A key clicks and lights up on touch-down, before any other work. It redraws only its own frame, with a small margin for antialiasing. The swipe trail has its own layer, so a moving finger never redraws the keys. Layout changes, Shift and trackpad mode still redraw the plane. The system delays touches near the screen edges in case they start a gesture. `viewDidAppear` turns that off for the keyboard window, because Q, A, P and L sit there. All layers use four rows or five when the optional number row is enabled. In five-row mode the numbers layer gains a row of symbols instead of duplicate digits.

`IOSKeyboardPreferences` defaults to system clicks when the stored payload lacks a sound setting. `KeyboardInputView` opts into system input clicks. A separate haptic intensity controls typing and the preview. Verify mute and all four strengths on a physical phone with Full Access.

The strip shares space among occupied slots. A lone undo label gets the entire suggestion area. In emoji mode the strip keeps its voice controls and hides word suggestions and Paste. Paste also rechecks that the field is empty when tapped. Timed confirmations disappear when the keyboard closes. The collection uses whole rows above a separate 44-point toolbar, with a 44-point minimum cell on phones and 52 on iPad. Dragging snaps to the nearest row. [UIKit scroll edge effects](https://developer.apple.com/documentation/uikit/uiscrolledgeeffect) are hidden because the grid does not extend under the controls. Recent items reorder on reopening the group.

### Bilingual typing

`KeyboardAutocorrectEngine` fills the strip with the typed word, its best replacement or completion, and one alternative. It asks its sources in this order:

1. Replacement rules, then the user's own words: custom vocabulary, learned words, and the contacts and shortcuts in the [supplementary lexicon](https://developer.apple.com/documentation/uikit/uilexicon).
2. The context rules above and a short table of accents, contractions and words that people write together. Space turns `concerteza` into **com certeza**, but `agente` is a word too, so **a gente** waits for a tap.
3. `KeyboardLexicon`, two bundled lists in order of use. They hold 117,397 Brazilian Portuguese and 99,271 US English words (216,668 total). Swipes use the same lists.
   A cold load builds the two language indexes concurrently when the system reports at least 64 MiB available or supplies no memory budget. With less headroom it builds them sequentially. Callers share the work until the cache write finishes. A missing or invalid cache never prevents using the bundled lists.
4. The typed word with one accent, a cedilla or both, if the iOS Portuguese dictionary knows it that way. The lists miss rarer words, and the nearest listed one can mean something else: `mostrarao` is **mostrarão** (they will show), not `mostraram` (they showed). The engine asks only when no listed word differs by accents alone, because iOS also accepts misspellings such as `divulgacão`.
5. Guesses from [UITextChecker](https://developer.apple.com/documentation/uikit/uitextchecker), when nothing above is one slip away. One guess takes 10 to 30 ms on the main thread, so a letter never waits for it. The strip asks after a pause of 150 ms, and Space asks at once.

Apple Intelligence is independent and optional.

**Touch and dictionary corrections.** The keyboard keeps a bounded trace of letter taps. A trace applies only when its letters match the current token. The suggestion bar and Space use the same correction rules. A tap outside the central half of a key can trigger a bounded search over nearby words. With centered taps, the dictionary still considers missing, repeated and swapped letters. Uncertain completions require a tap. Local lookup runs on the next main-actor turn. A pause of 150 ms allows iOS guesses and completions if the document still matches. At a word boundary, an unresolved guess can run immediately. The keyboard never waits for a tap-only completion to insert a space.

A typed candidate waits in memory for a confirmed separator and the next word in the same eligible document. Three sessions can promote it. The Learning screen displays pending counts, searchable learned words and active directional rejections. The practice receipt is short-lived and separate from History. Ordinary keyboard use does not apply practice calibration.

A first Backspace undo suppresses a correction for the session. A second rejection of the same normalized pair creates a longer suppression. Its duration follows `days < 4^(hard-1)` with a 180-day limit. The store retains at most 2,000 pairs and 128 KiB.

Each learned-word list, pending-word list and rejection map carries the current generation identifier. The shared App Group file containing that identifier is excluded from backup. Writers take the same file lock and check the generation before applying a change. An open keyboard drops cached suggestions when it receives a clear notification. A restored preference without its matching file cannot affect typing. A failed clear leaves a pending request for the next writer and Settings offers a retry. Unversioned learning from test builds remains inactive. The personal vocabulary and replacement rules have separate controls.

**Lookup indexes.** Each `RankedWords` keeps a `WordBeamIndex` (open-addressed FNV-1a `plain` hash table for O(1) `match`, contiguous `plain`-ordered code spans, packed prefix trie ranges for completions, and an edit-1 slot-deduplicated automaton for `neighbors`). All `RankedWords.neighbors` and `completions` outputs are differential-tested against the original linear `scan` order in `RankedWordsIndexTests`. `KeyboardLexicon.load(from:)` shares a single detached `userInitiated` task per bundle path (`Mutex` table of `Task<KeyboardLexicon, Never>`) so multiple controllers do not build duplicate indexes; `didReceiveMemoryWarning` sets `wordLists = nil` and calls `KeyboardLexicon.clearSharedLoadCache()` so the cached index can be released under memory pressure before a fresh reload.

**Lists.** `Lexicon-pt_br.txt` and `Lexicon-en.txt` have one line per first letter and frequency octave, such as `c7 claro coisas`. Octave *n* covers ranks 2ⁿ to 2ⁿ⁺¹ − 1, so ranks compare across the two languages without storing counts. Words keep their order inside a line, which gives each one a rank of its own. A capital key, as in `Ib iPhone`, marks a reviewed spelling. Space adds its capitals without asking iOS. A capital word under a small key, as in `a9 Apple`, may be an ordinary word too. Space adds that capital only if neither iOS nor a list knows the word in lowercase. A question mark after the key, as in `kc?kakashi`, marks words that iOS rejects and nobody reviewed. They stay as typed, but nothing suggests, corrects to or swipes them in that language (and `allowsSystemSuggestion` blocks iOS system guesses and completions unless the queried language's list offers the word, e.g. English-offered `tb`, `rs`, `nd`, `bj`, `mt`, `dms`, or the user's own vocabulary or a shortcut has it). The verdicts of iOS 27.3 are stored in `Scripts/Unknown-*.txt`, so the keyboard does not ask again. Octave `f` holds vulgar words. They also stay as typed, and nothing suggests them, iOS guesses included. See the [data sources](../THIRD_PARTY_NOTICES.md#keyboard-word-lists).

**Language.** The last two words choose the first language when their ranks add up to a lead of four octaves or more. Otherwise the dictionary preference decides, and the default `automatic` follows the dictation language. Words from the other language count as two octaves rarer, or four when the sentence is clear. Entering `transcri` offers **transcrição** or **transcript** first. `Transcriç` keeps the cedilla and the initial capital.

**Space.** A candidate's score is its typing distance plus 0.1 for each octave. Neighboring keys, swapped or doubled letters and missing accents cost less than a letter from a distant key. People skip accents on purpose but hit a wrong key by accident. A listed word that only adds accents or capitals therefore goes first, unless another one scores more than 0.35 better. `doi` becomes **dói**, although `foi` is far more common. Space inserts the best candidate only when all of this holds:

- The typed word has at least three letters, and neither iOS nor a list knows it. A listed word can gain an accent, a capital or an apostrophe, but it never becomes another word.
- The score is at most 1.2 plus 0.15 for each letter, or 1.5 for a word of three letters.
- The typed letters are no name. A name past rank 2¹⁴ still competes with other words, and the winner needs a lead of 0.4. `acim` stays, because it is a rare surname and nearly **acima**. Plurals, feminine forms, diminutives and nouns in “-dor” that come from a listed word count as such names. `levinho` stays because of **leve**, although `Kevinho` is one key away.
- The word stays in one piece. iOS guesses `nova-digital` for the brand `novadigital`, so that guess waits for a tap.
- A missing last letter points to one listed word that is 0.4 ahead of the next. `mensage` becomes **mensagem**, and `obrigad` waits for a tap on **obrigado** or **obrigada**. Longer endings always need a tap.

The keyboard checks the last 256 characters for links, email addresses, paths, `@` and `#` names and identifiers with `_`. It skips correction if the window starts inside an unresolved token or the earlier text contains a backtick. It treats `src/nao` as a path and `sim/nao` as prose. Words over 24 letters and replacement outputs such as `X,nao` stay as typed.

**Slow apps.** In the iOS 27.3 simulator the text proxy shows an edit at once, even while the app is busy or the field belongs to a web page. Apple does not promise that. If the proxy still returned the older text, the keyboard would take the wrong word for the last one. So `HostText` writes every edit and remembers which older texts the app may still show. While it shows one of them, the keyboard goes on from what it has written, so it knows whether the next word needs a space or a capital. It deletes no word then, because the app may also have refused the edit. Space corrects nothing, suggestions wait, and Backspace and word deletion take one character. All of that returns once the app shows the last edit. A letter and a Backspace lead back to an older text, so that text counts only after the app has shown the one in between. If the app shows a text that the keyboard has not written, for example after a message was sent, that text counts.

**Return.** A Return that starts a new line corrects the last word, like Space. If the key names an action, such as Search or Send, the word goes out as typed. iOS joins all insertions of one turn, and an app takes only a lone Return for such an action. Builds up to 30 corrected the word and the app did nothing. Sending Return a turn later is no way out, because in a web page it overtakes the corrected word. See the [measurement](ios-benchmarks.md#in-another-app).

**Small edits.** A correction, its undo and a tapped suggestion change only the letters that differ. For “voce” the keyboard deletes one letter and inserts “ê” with the space. Up to build 32 it deleted and wrote the whole word. While a busy web page still works on such an edit, the next key can overtake it, and a shorter edit is over sooner. The page can also refuse the insertion without telling the keyboard, and then only the changed letters are missing. Space goes out in the same turn, as plain text. Sent later it can overtake the letter, and as marked text it gets past the length limit of native fields. See the [measurement](ios-benchmarks.md#corrections-in-web-pages-build-33).

**Ambiguous words.** Space changes `meu pais` to **meu país** and preserves **meus pais**. For “saude”, a standalone word or a noun cue such as “minha” favors “saúde”. In “que a saude” and “que ele saude”, the accent requires a tap. A standalone imperative remains ambiguous. iOS takes “im”, “thats” and “whats” for words, but in English text Space still adds the apostrophe. In Portuguese “whats” stays, because it means WhatsApp. **Well** and **were** keep their literal spellings, with **we'll** and **we're** offered for a tap. A typographic apostrophe stays inside the token, so `we’re` never becomes an isolated `re` during correction.

**Loading.** The full keyboard maps both lists in the background, even with swipe typing off. When they finish, the controller refreshes the strip against the current field, including after memory pressure. It does not wait for another keystroke. Until both lists load, only built-in accents, contractions and fixed next words are available. The keyboard waits for both exclusion lists before it shows iOS guesses, personal terms, contacts, rule expansions, swipe candidates and model predictions. Turning autocorrect off stops passive learning. The store ignores terms over 128 UTF-8 bytes.

**iOS dictionaries.** In the iOS 27.3 simulator every process starts with the Portuguese dictionary from before the 2009 spelling reform. In roughly two of three processes the current one replaces it within 170 ms of the first question. The others keep the old one, often several in a row. The keyboard asks its first question before the first keystroke. A missing dictionary accepts every word, so the engine sends a nonsense word first and lets the bundled list stand in for a dictionary that accepts it. None of this has been checked on a physical iPhone.

### Swipe typing

A keyboard extension has no public API for handing a stroke to Apple's QuickPath, so the full keyboard has its own recognizer. It takes swipes in prose fields without a content type.

**Tap or swipe.** A touch becomes a swipe once the finger has gone 0.85 of the way to the next key. “As” and “oi” are only one key long, and 98% or more of the recorded swipes for such words go that far. Right after a tapped letter, or when the finger rested on its key for more than 0.25 seconds, the limit is 1.65 keys. In landscape and on an iPad keys are wider than high, so up and down both limits count in rows. A shorter slide then moves the tap to that key, as before. After a slow frame one event brings many points at once. All of them count, because the finger may already be back at its first key, as in “obrigado”. A second finger ends the swipe and commits its word first, so fast typing loses nothing. A swipe that is lifted more than half a key off the keyboard writes nothing. The margin is at least 20 points, the one for taps. A quick finger that only flies past the top row stays within that.

**Decoding.** `KeyboardGlideDecoder` compares the stroke with the straight line through the keys of every listed word that starts and ends within about two keys of the finger. A quick pass keeps the closest hundred, and a careful one ranks them by the shape and distance of both paths, the letter the finger missed by most, the distance at both ends, how rare the word is and which language the last words suggest. No single distance rejects a word, because people cut corners and overshoot. Every stroke in reach of a listed word therefore inserts one, and Backspace removes it. The weights were fitted on recorded swipes and checked on other people. See the [results](ios-benchmarks.md#swipes-and-typing-in-build-31).

**Commit.** The word goes where the cursor is when the finger lifts, like a tapped letter. Another document, an incompatible field or a selection cancels it. The keyboard adds the space between words. Alternatives and single-press deletion apply until the next edit or cursor movement. The preference defaults to enabled when reading older payloads.

Check taps, accents, spacebar trackpad, deletion, cancellation, mixed-language words and switching fields during input. Repeat on iPhone and iPad with autocorrection off, then disable swipe typing. Check the word lists inside the keyboard bundle. Physical interaction and device dictionary availability need separate verification from the Swift path tests.

### Inline keyboard dictation

`SussurroStripView` shares one 44-point row between voice status, suggestions and temporary actions. `KeyboardVoiceLayout` reserves a fixed trailing target for Dictate and Stop at each width. The language badge shows the dictation setting, including `PT-BR` for Portuguese. The typing dictionary can differ.

Starting capture keeps the key rows in place and pauses editing until cancellation or transcription finishes. Stop submits the recording. Cancel discards it and clears the pending touch so lifting a held finger cannot restart capture. The controller checks document identity, surrounding text and selection before inserting a saved result. A changed, eligible field gets a single-use offer for 12 seconds. The tap repeats the destination checks. A second change invalidates it. An unverifiable destination leaves the transcript in History.

Debug and diagnostics builds can enable a local speech preview in a full-height keyboard with an installed locale. At most 12 blocks of 3,072 samples are queued. A stalled consumer stops preview without dropping recorded audio. Only the final saved result can reach the field.

The meter shows recent levels from local samples or the warm host. Only levels cross the App Group bridge during warm recording. Reduce Motion keeps the dots in fixed positions and varies opacity. Use synthetic text to test both modes, including a moved cursor, a long press, cancellation and returning to typing.

## 2. Protocol-Isolated Transports & Inference Engines

### Host work ownership

`AppModel` claims one `IOSHostWork` phase before any suspension. The main actor serializes transitions. A running task can suspend while another activation, URL or keyboard event arrives.

| From | Event | Next and effect |
| --- | --- | --- |
| Idle | Microphone start | Preparing waits for audio retirement, then records with the optional handoff job. Failed starts release ownership. |
| Idle | Warm keyboard Start | Recording owns the original job, language and mode. The warm timer sets the maximum reactivation deadline. |
| Recording | Home Stop or a matching warm Stop | Transcribing consumes the original owner exactly once. Another Stop has no effect. |
| Idle | Import or remove model | Importing or removing holds the slot across every await. |
| Idle | Scan with a fresh keyboard handoff | Stay idle and mark the inbox pending. The host claims preparation before consuming the request or changing the language. |
| Idle | Other scan | Recovering reads finished logs and visible shared files. |
| Busy | Scan | Preserve the owner and set one pending bit. Finishing schedules a single new scan. |
| Active | Completion, cancellation or failure | Release ownership. A failed recovery leaves its input for a later request. |

When a handoff arrives during an existing operation, the host displays a retry notice and leaves the single-use request untouched. It never starts a microphone later on a timer. A warm start that finds the host busy gets a job-specific failure. The keyboard checks for that failure both while metering and after Stop.

An unlocked keyboard recording that fails recognition remains on disk. The host remembers its job ID until the next launch to avoid transcribing silence again on every activation. A locked log remains eligible as soon as its writer finishes.

A separate warm machine controls the microphone. Disabling it during transcription prevents a late completion from opening the input. A finished warm job can rearm only until the existing deadline. The model abstracts job identifiers to owner classes. Generated Swift cases check concrete IDs and stale Stop commands.

Official downloads, custom HTTPS mirrors and local archives share one installer flow. Only the active installation can publish progress. The removal phase blocks a second install, and local file access ends after reading and compilation.

The share extension copies to a hidden file and renames it on completion. The host uses the leading UUID as the history key so a retry after a successful commit cannot append a duplicate.

### Microphone routing
1. `WebKitKeyboardCapture` runs a local page after Full Access is granted. The controller derives recording state from `KeyboardInteractionMachine`. Each page message carries a recording ID. The first nonzero PCM buffer starts the meter. The watchdog allows 4.5 seconds for startup and checks for missing buffers throughout recording.
2. `DirectAVAudioCapture`: foreground `AVAudioEngine` in `SussurroIOS` using `AVAudioSession` (`.playAndRecord`, `.measurement`, `.allowBluetoothHFP`) activated strictly during active capture and deactivated with `.notifyOthersOnDeactivation` so AirPods return to A2DP.
3. The opt-in warm host captures audio for 5, 15 or 60 minutes. During dictation, it publishes the current job ID and a peak level through the App Group at most once per 150 ms poll. Stops and cancellations must match that job. If updates cease for five seconds, the keyboard cancels the job and restores its controls.
4. `OneShotAppHopCapture`: official compliant fallback (`sussurro-dictation://keyboard/record?job=…`, honoured only for a fresh single-use handoff the keyboard wrote to the App Group first; `/start` merely opens the app) capturing in `SussurroIOS` and returning transcript via App Group (`30s` post-close delivery window).

### Preview routing

One preview cursor belongs to each live recording. It ignores unchanged sample counts and copies at most the latest 240,000 samples (15 seconds at 16 kHz). In paired Automatic mode, the first nonblank Mac result enables local Cohere previews. If no local Cohere engine succeeds, the paired Mac remains the fallback. Local only never sends audio to the Mac. Final recognition uses the complete recording with no preview cursor.

### `TranscriptionEngine` Routing Matrix
1. **Mac Companion.** With consent and a reachable paired Mac, Auto or Mac Companion Only can route audio to macOS. The [reply size measurement](ios-benchmarks.md#companion-reply-size-for-ordinary-text) excludes audio and HTTP headers.
2. **In-Keyboard English Fast Stack (`KirinkiCoreMLActor`, EN-only):** Feanor Labs `Kirinki-110M` (`lut4`/`lut6-pgc16` FastConformer-TDT, CC BY 4.0) + `Kirinki-Edit-14M` (Apache 2.0) + `OfflineITNFormatter`, pre-compiled `.mlmodelc` (`74.15 MB` ZIP, with first-use initialization). Strictly rejects any `language != .en` with `KirinkiCoreMLError.unsupportedLanguage`. On iOS it targets `.cpuAndNeuralEngine` (~27 MB vendor-reported peak Jetsam footprint; physical iPhone verification pending) with a one-shot blank-frame fallback to `.cpuOnly`; on macOS it uses `.cpuAndGPU` for `Preprocessor` and `.cpuOnly` for `Decoder`/`JointDecision` to bypass the macOS 27.3 ANE blank-output bug. Separate `LoadGuard` and `KeyboardMemoryBudget.allowsKirinkiTranscription` (16 MiB headroom, <= 60 s clip).
3. **In-Keyboard Multilingual Local ANE (`CohereCoreMLActor`, `.cpuAndNeuralEngine`):** Whisper Notes v2 Core ML `int8` conversion (`CohereEncoder` 5/15/35 s, `NanoCrossKV`, multifunction `NanoDecoderStep` `prefill` + `main`), plus lazy `NanoCTC.bf16` + `NanoBoundary` (`.cpuOnly`) loaded only when word timestamps or `align` are requested. Compiled `.mlmodelc` bundles are written **only** by `SussurroIOS` into App Group `group.dev.mneves.sussurro` (while macOS writes into `Application Support/Sussurro/Models`) behind an atomic `.complete` SHA-256 marker. Guarded by `os_proc_available_memory()` + 2-strike `LoadGuard` Jetsam circuit breaker.
4. **Foreground Metal 4 (`CohereMetalActor`, pending Phase 0 device verdict):** `CohereMetal` (`MetalPerformancePrimitives`) in `SussurroIOS` foreground only — never in extensions or backgrounded state — providing full 10 ms word timestamps.
5. **Zero-RAM Instant Fallback (`AppleSpeechActor`):** iOS 26 `SpeechAnalyzer` (`SpeechTranscriber` / `DictationTranscriber`) whenever Cohere/Kirinki isn't downloaded, memory is tight, or `LoadGuard` trips.

---

## 3. Zero-Vanishing-Audio & Zero-Vanishing-Text

- **Audio WAL.** While recording, the keyboard appends 16 kHz samples to a per-job `.f32` file in the shared container. The writer holds an exclusive lock through recognition and commit. A nonblocking recovery read skips a live owner. A failure closes the file for recovery. Cancellation and successful persistence discard the file before releasing the lock.
- **Text Persistence First:** `HistoryStore.prepend(...)` (under the App Group history lock) commits **before** requesting an edit through `HostText`. `Specs/IOSCaptureHandoff.tla` covers the App Group handoff: each request records at most once, and each transcript is taken at most once.

---

## 4. Zero-Trust Mac Companion & CloudKit Sync (Phases 3–5)

- **Mac Companion.** The Mac advertises the optional TLS 1.3 listener over Bonjour (`_sussurro._tcp`). The JSON code contains the host, optional Tailscale host, port, certificate fingerprint and single-use secret. Only the newest code works. The iPhone checks the leaf certificate against the pinned SHA-256 digest. The Mac keeps its key and bearer tokens in memory. Pair again after quitting the Mac app.
- **Routing.** `CompanionSessionController` enables routing after consent and client synchronization. Selecting Local Only cancels a pending pairing. Unpairing revokes consent and preserves the routing choice. `Specs/CompanionRouting.tla` checks both transitions against the shipped controller.
- **Deadlines.** Connection setup has a separate 12-second limit. Except while pairing, a refused, unreachable or system-abandoned connection ends at once, unless iOS is holding it for Local Network access. With a Tailscale address, the client also tries it once the paired address has failed or has had 500 ms, and sends the request on the first connection to finish its TLS handshake. After connecting, the client allows 12 seconds for pairing or health and 30 seconds plus the audio duration for transcription. A reply timeout does not trigger another send over Tailscale. Automatic routing may then use a local engine. Mac Only reports failure.
- **Local API.** A separate loopback HTTP listener handles only `/v1/` routes. The default ports are 8420 for Companion and 8421 for the local API. Disabling either listener closes its connections without restarting the other.
- **Recovery.** An inbox file or unfinished keyboard recording is released after both history and audio have been committed. If a transcript already exists, the app can regenerate just its missing clip. The host removes over-limit shared files and retains unreadable ones. Live keyboard dictation still publishes the text before clip encoding finishes.
- **CloudKit sync.** The optional private snapshot excludes recordings and inline word arrays. The client fetches the record, merges edits and tombstones and uploads only content changes. It creates the zone only after a missing-zone response. Invalid payloads abort the operation.

---

## 5. App Store Compliance Matrix

| Guideline | Requirement | Sussurro Implementation |
| --- | --- | --- |
| **4.4.1** | Keyboard must function usefully without Full Access | Full QWERTY typing, punctuation, shift/caps, numbers/symbols, globe key, `UITextChecker` + `UILexicon` run with zero network and zero App Group writes; dictation prompts politely on tap |
| **2.5.1** | Extensions honor sandbox boundaries | `WebKitKeyboardCapture` is isolated behind `AudioCaptureTransport` with remote/local kill-switch falling back to App-Hop (`OneShotAppHopCapture`) |
| **2.5.4** | No unjustified `UIBackgroundModes: audio` | No persistent silent audio loop; explicit timed warm session only when user-enabled and visibly active via Live Activity |
| **5.1.1(iv)** | Pre-permission UI cannot mimic system "Allow" | Pre-permission CTA buttons strictly say **"Continue"** |
| **Privacy** | `PrivacyInfo.xcprivacy` + `NS*UsageDescription` | Included in app and every extension target; zero tracking, zero analytics SDKs |

---

## 6. 5-Phase Roadmap & Falsifiers

- **Phase 0 (Current Milestone):** Hardware falsification bench on `iMarcus` (`iPhone 18 Pro Max`, iOS 27.3) settling Mach VM ceiling, ANE vs Metal 4 speed/thermals/`pt-BR` WER, `WKWebView` first-PCM latency, and `FoundationModels` co-residency.
- **Phase 1:** Cross-platform `SussurroCore` + `Specs/IOSCaptureHandoff.tla` (`everystate` verified) + Whisper Notes Core ML v2 integration (`Scripts/fetch_cohere_coreml.sh` / `CohereCoreMLInstaller`, superseding legacy `Scripts/export_cohere_coreml.py`).
- **Phase 2:** Multi-engine iOS runtime (`CohereCoreMLActor`, `AppleSpeechActor`, foreground `CohereMetalActor` if Phase 0 wins).
- **Phase 3:** Full Liquid Glass `SussurroIOS` + `SussurroShare` + `SussurroWidgets` (Live Activity / Action Button).
- **Phase 4:** Full Hex-inspired daily-driver `SussurroKeyboard` (iPhone + docked/undocked iPadOS) + WAL recovery + `LoadGuard`.
- **Phase 5:** Zero-trust Mac Companion (`CompanionServer` / `CompanionClient`), CloudKit `CKSyncEngine` sync, and full 14-language + `pt-BR`/`en-US`/code-switch WER gate.

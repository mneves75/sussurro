# Changelog

All notable changes to **Sussurro** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.17.1] - 2027-01-01

Build 44 expands the offline keyboard dictionaries to 117,397 Brazilian Portuguese entries and 99,271 English entries. Of those, 212,614 can appear as suggestions. The remaining 4,054 stay as typed.

- The keyboard reuses its read-only dictionary index across openings, checks its structure before use and shares a cold build across concurrent requests.
- Typing reuses learned-word snapshots and key geometry. Expensive system spelling checks wait until a pause or word boundary.
- The keyboard recognizes more taps near the intended key, including mistakes in accented Portuguese words. Space can correct `famila` to **família**. Backspace restores the typed letters.
- Swipe decoding keeps the 100 best candidates from a quick comparison before comparing their paths in detail. See the [simulator and swipe measurements](docs/ios-benchmarks.md).
- SwiftPM pins `cohere-metal` at `f48edd5`. CI verifies the downloaded Everystate 0.4.14 binary before checking the fifteen models.

## [0.17.0] - 2027-01-01

Build 43 brings the bilingual interface and dictionary changes onto the 0.16.0 keyboard.

- The Mac menu, Studio, History, settings, Shortcuts and microphone prompts follow the interface language. Remote transcription failures keep their English API messages.
- On iPhone and iPad, dictation controls stay in place when recording starts. Copy and save feedback distinguish an action from a successful history write. Large text gets more room in setup and settings.
- Undo a removed replacement or a batch of vocabulary entries from either dictionary screen. A newer conflicting replacement blocks restoration.
- The keyboard recognizes more everyday and technical terms, offers next words for 151 prompts and uses context for accents such as `meu avô`, `minha avó` and `a pé`. It leaves `todos nos` intact for sentences such as `todos nos ajudaram`. The swipe decoder is unchanged.
- The simulator replay resolves relative input directories before launching the keyboard process. SwiftPM tests and Mac packaging accept an external `SWIFTPM_BUILD_DIR`.

## [0.16.0] - 2026-12-31

Build 42 applies the latest learnings from auditing `anomalyco/hex` (`dc0f6c0`) alongside a five-pass mobile and web UI polish (`/break-ui`, `/fix-layout-shift`, `/mobile-native`, `/improve-animations review`, `/emil-design-eng`).

### Keyboard & Dictation

- **Smart suggestion joiners & held mid-sentence space:** Typing `,`, `.`, `!`, `?`, `;`, or `:` right after tapping a suggestion drops the suggestion's trailing space (`“o que,”` instead of `“o que ,”`). Pressing Space or tapping a suggestion mid-sentence before an existing space or closing mark holds the space instead of doubling it, flushing it only when you start the next word.
- **Smart quotes, em dashes & quick punctuation holds:** Prose fields curl `"` and `'` (`“ ” ‘ ’`) and turn `--` into `—` while honoring `smartQuotesType == .no` and `smartDashesType == .no`. Holding `.`, `-`, `?`, `!`, `$`, `"`, or `'` opens quick punctuation and currency variants (`! ? , … : ;`, `— – •`, `R$ € £ ¥`), with automatic font scaling on narrow keys.
- **Chorded Shift & sharper auto-capitalization:** Holding Shift while tapping multiple letters keeps uppercase until you lift Shift — including at sentence start when auto-capitalization is active (`KeyboardPlane.tla` formally verified across 15 distinct states; 5,090 total across all 15 models). Auto-capitalization now recognizes closing quotes/brackets and `…`, and avoids capitalizing when a web field reports `nil` before-text while `hasText` is true.
- **Smart dictation spacing:** Persisted dictations add a leading space after an adjacent word and omit the trailing space before an existing space or closing mark, while keeping one-tap Undo exact.
- **Capture reliability & layout:** Stopping dictation before `0.30 s` ends quietly without an error toast. Lockdown Mode explains itself inline with an explicit **Open** action instead of silently hopping out of the active app. WebKit audio capture pauses its silence watchdog during transient iOS audio interruptions (bounded to 12 s) and localizes every error message in pt-BR and en-US. Added iPhone SE (`42 pt`) and iOS 27.3+ folded Duo cover (`18.5 pt`) keyboard metrics.

### Mobile & Web Polish

- Adapted iOS setup checklist rows, replacement rule rows, Home language picker, Companion actions, Model Manager download row, and Learning counters for narrow (`320 pt`) and AX5 Dynamic Type without clipping or digit jitter; stabilized Play/Pause button width in transcript playback.
- Updated `docs/` with `viewport-fit=cover` + safe-area insets, pointer-gated `:hover`, `-webkit-tap-highlight-color: transparent`, `overscroll-behavior: contain` on inner scrollable panels, `--ease-out` (`cubic-bezier(0.23, 1, 0.32, 1)`), and 140 ms tactile press feedback (reduced-motion safe).
- Guarded `DictationCoordinator.bootstrap()` history load against task cancellation.

## [0.15.1] - 2026-12-31

Build 41 integrates PR #33 (`0.14.1` build 39), PR #45 (`0.15.0` build 40, twelve performance wins) and PR #46 (`pt-BR` keyboard dictionary and autocorrect). It targets the Mac app, internal TestFlight and the App Store. `1.0 (41)` replaced `1.0 (39)` in App Review on 2026-12-31.

### Keyboard (`pt-BR`)

- Restores common Portuguese accents on 6–7 letter typos and frequent 5-letter words with centered taps while keeping unknown 5-letter names (`fadil`) literal (`score <= 1.55`), and lowers the spatial touch accent penalty (`accentCost = 0.25`).
- Restores Portuguese-only accented words whose bare spelling collides with English (`irmã`, `chão`, `mão`, `vídeo`, `câmera`, `sofá`, `café`, `áudio`, `João`, `francês`, `cadê`) without overriding Portuguese words accepted by iOS (`ele mascara`) or ambiguous English phrases (`no audio`, `do audio`, `no cafe`).
- Keeps 108 chat abbreviations, including `amgs`, `sla`, `qnd` and `oque`, out of suggestions from the Portuguese list. You can still type them, save your own spelling or tap **o que** to expand `oque`.
- The Portuguese list gains 24 entries and drops 42. Six existing abbreviations now use capital letters, including `UTI` and `AVC`.

## [0.15.0] - 2026-12-30

Build 40 makes slow paths faster and lighter. The ratios below were measured on a Mac with synthetic data. The iPhone gains still need to be timed on a device.

### Added

- A model download that loses its connection continues where it stopped if the server supports it. The app retries up to three times while new data arrives, and Retry continues from the same point. **Discard Partial Download** removes the unfinished file while no model is installed.

### Changed

- When the paired Mac refuses the connection, the iPhone no longer waits 12 seconds. It tries the Tailscale address if there is one. If neither address connects, Automatic routing uses the iPhone's own engine and Mac Only reports the failure. If the paired address stays silent, the Tailscale address is tried after half a second. A Mac that never answers took about 8 seconds in our test.
- Dictionaries with more than 512 replacement rules no longer compile every rule on each dictation (520 rules: 392 to 1.6 ms).
- The iOS keyboard saves its word index after the first launch of a build and maps it on later launches (38.8 to 2.8 ms of processor time, 26.5 to 3.6 MB of memory). If the file can't be saved, the keyboard rebuilds the index as before.
- In a warm keyboard session, the iPhone starts warming up an available local speech engine when recording begins, unless the paired Mac is configured to handle the request. If Automatic routing later falls back to the iPhone, local loading may begin after Stop.
- Uncompressed WAV, AIFF and CAF files and most M4A files are decoded once instead of twice on system 27.
- Long English recordings keep about 16 MB more memory while decoding one hour, down from 842 MB. Stopping also interrupts a running preview.
- Verifying and unpacking a model no longer holds the whole archive in memory.
- A shared file that fails to transcribe is not decoded again on every return to the app. A new launch, changed settings or a changed file tries it again.
- With the History window or the menu bar panel open, microphone levels redraw only the small signal.
- The recording overlay no longer restarts its animation for each piece of preview text.
- During playback on iPhone and iPad, only the playback controls and the words whose highlight changes are redrawn. Processor time falls by about half and an open transcript uses about 90 MB more memory.

## [0.14.1] - 2026-12-30

Build 39 targets App Store version 1.0 for iPhone and iPad.

### Fixed

- Keyboard prompts close when you switch fields or leave the keyboard. Editing a request cancels the previous answer.
- A duplicate vocabulary entry stays visible alongside the saved spelling. A transcript can use that spelling for a new replacement with explicit confirmation. Empty replacement rules show that they remove a phrase.
- Keyboard action and dismiss buttons use the full strip height. The Full Access shortcut fits narrow layouts and keeps the longer instructions for VoiceOver.
- Practice steps stay in place as their labels change. The waveform shows levels with fixed bars under Reduce Motion. A second tap on Copy restarts the confirmation.
- Live preview text and the website’s transcript times have stronger contrast.

## [0.14.0] - 2026-12-29

Build 38 targets App Store version `1.0` for iPhone and iPad. The Mac and source version is `0.14.0`.

### Added

- **Keyboard → Learning** lets you inspect words and rejected corrections, forget a spelling, restore a particular suggestion or turn learning off. You can still use your own vocabulary and undo a correction.
- Practice distinguishes typing, Full Access and a delivered dictation. You can voluntarily rate practice dictations and calibrate taps in the practice field. The ratings disappear when you leave.
- Review vocabulary conflicts and compare a new transcription with the saved one before replacing it. A concurrent edit or deletion stops the replacement.

### Changed

- The keyboard waits for the next word to confirm that an unfamiliar spelling and its space stayed in the field. A rejected space no longer counts toward learning.
- A dotted meter shows recording activity. Stop stays under the same finger. After a field change, **Insert here** can offer the saved dictation once for 12 seconds in an eligible field. History keeps the transcript.
- Mac dictation rechecks the focused window and field before paste and delayed Return. Interrupted speech can be recovered from History. Long previews use overlapping windows while the final pass receives the complete recording.

The experimental completion and swipe rankings remain off. Live words in the keyboard are available only in development builds. See [measurements and device checks](plans/011-implementation.md).

## [0.13.0] - 2026-12-29

Source build 36 targets App Store version `1.0 (36)` for iPhone and iPad. The Mac project version is `0.13.0 (36)`. Build 35 was internal TestFlight only.

### Keyboard

- **The highlighted correction works on real taps.** The keyboard uses the same dictionary rules for the suggestion bar and Space. Tapping the centers of the keys in `freind` now offers **friend** and Space accepts it. Backspace restores what you typed. A longer completion such as `transcri` → **transcrição** still needs a tap.
- **Suggestions appear sooner.** Local lookup runs on the next main-actor turn. The keyboard consults iOS for extra completions after a 150 ms pause. A tap near the edge of a key can trigger a search for neighboring letters. Centered taps skip that search and still allow confident corrections for swapped, repeated or missing letters.
- **Reverted corrections are remembered, privately.** Reverting a correction with Backspace suppresses it for the session. Rejecting the same `(typed, correction)` pair again persists a hard rejection that decays logarithmically (`days < 4^(hard-1)` within 180 days). Only ordinary prose fields that allow learning record rejections; sensitive fields (`textContentType`, secure entry, spellcheck/autocorrect off) never persist them. **Clear learned** also wipes stored rejections, rotating a backup-excluded epoch token under an exclusive cross-process lock so restored backups and stale keyboard instances never reactivate erased pairs.
- **Double Space stays two spaces in URLs and email addresses.** Fields with `.url` or `.emailAddress` keyboard type no longer turn double Space into a period.
- **Faster word lookup.** `match` is O(1) hashed, completions use a packed trie range, and 1-slip neighbors run on a compact slot-deduplicated automaton over `plain` codes instead of scanning ~12,000 words per bucket per keystroke. Typing distance reuses row buffers and a precomputed substitution table, and `KeyboardLexicon` shares one immutable index build per process.

### Security & release
- **Clear learned.** Erasing keyboard data invalidates learned words, pending words and rejected corrections on an open keyboard and after a backup restore. The app tells you when to retry. Unversioned keyboard learning from older test builds stays inactive. Your manually entered personal vocabulary and replacement rules are separate.
- **Local security events.** Pairing, unpairing, consent, revocation, Mac exports and iOS sharing record the time, action, role, source and outcome. The log accepts only predefined labels. It contains no device names, addresses, transcripts or credentials.
- **Machine-readable vulnerability disclosure.** `security.txt` carries RFC 9116 `Canonical` at the project-scoped Pages URL and `SECURITY.md` names the responding security owner.

## [0.12.3] - 2026-12-27

Source build 34 targets App Store version 1.0. Builds 31–33 were restricted to internal TestFlight. This build carries the same keyboard as 33, including the web field limitations below. The Mac app is unchanged.

## [0.12.2] - 2026-12-26

Source build 33. TestFlight shows it as 1.0 (33). The Mac app has no user-visible changes.

### Keyboard

- **Fast typing on slow web pages keeps its order.** When Space corrected a word there, your next letters could land inside it, and “voce” became something like “vovoc”. The keyboard now changes only the letters that differ, so the page is done sooner. On a test page that needs 50 ms per change, with a key every 90 ms, “voce tambem nao vai amanha” came out right in all eight tries. Build 32 wrote “tvocêtambém vnão ai amanhã”.
- **A full web field keeps your word.** Some pages limit a field with a script. When it was full, Space or a tapped suggestion could drop the word. Now only the letters that the correction changes can go missing, which is the last “e” of “voce”.

**Known limits.** On a page that needs 80 ms per change, typing a key every 90 ms still scrambles corrected words. In a full field with a script limit, a short word that changes from its first letter, such as “im” to “I'm”, can still disappear. Backspace right after such a correction can also delete letters in front of it, though fewer than before.

## [0.12.1] - 2026-12-25

Source build 32. TestFlight shows it as 1.0 (32). It has everything in 0.12.0, which was only on internal TestFlight as build 31. The Mac app has no user-visible changes.

### Keyboard

- **You can cancel a swipe.** Move your finger well off the keys, over the suggestions or past the side, and lift it there. Build 31 still wrote a word. A finger that flies a little past the top row, as it does after “Flamengo”, still writes its word.

**Known limit.** Some web pages cap the length of a field with a script. When such a field is full and Space corrects the last word, the page can drop that word. Earlier versions do this too.

### Tests and CI

- After a failed iOS test, CI no longer collects simulator diagnostics. That took until the job ran out of time and hid the result.

## [0.12.0] - 2026-12-24

Source build 31. TestFlight shows it as 1.0 (31). The Mac app has no user-visible changes.

### Keyboard

- **Swiping finds the word.** “Flamengo”, “você” and most other words now come out when you swipe them. On swipes that 505 people recorded in English, 0.11.0 inserted nothing for 13% to 23%. Now nearly every swipe inserts a word, and it is the right one for 82% to 89% (52% to 61% before). The right word is inserted or on the strip for 92% to 97%.
- **Short words too.** “As”, “de”, “oi” and “se” used to count as taps.
- **3.7 times as many Portuguese words.** The list grew from 30,644 to 112,425 words, with everyday words, names, teams, cities, verb forms and diminutives that were missing. Suggestions, corrections and swipes now share it. Of 1,020 everyday words that we wrote down before looking at the list, 0.11.0 lacked 194. None is missing now.
- **Typing keeps up with your fingers.** A key clicks and lights up before anything else happens. A letter no longer waits while iOS looks for spelling guesses, which took up to 29 ms. A moving finger redraws only its trail, and keys at the edge of the screen respond at once. The keyboard also asks for 120 Hz on iPhones with ProMotion.
- **Fast typing loses nothing.** A second finger ends a swipe and inserts its word first. A tap that drifts a little still types its letter. A swipe also counts when a busy iPhone reports it late and all at once.
- **Words written together.** Space turns “concerteza”, “denovo”, “derrepente”, “porfavor” and “apartir” into **com certeza**, **de novo**, **de repente**, **por favor** and **a partir**. “Agente” is a word too, so **a gente** waits for a tap.
- **Diminutives and brands stay.** “Levinho” no longer becomes “Kevinho”, and “Casio” no longer becomes “caso”.
- **No offensive suggestions.** The keyboard hides 448 more vulgar and offensive words, also when iOS suggests them. You can still type them.
- **Search and Send answer the first time.** When Return also corrected the last word, the app did not search or send. A Return key that says Search, Send, Go or Done now takes the word as you typed it. A Return that starts a new line still corrects it.
- **After you send a message** in the middle of swiping, the next word starts without a space.

A replay typed 400 sentences per language that nobody had read before through both versions. Each cell shows 0.11.0, then 0.12.0.

| | Portuguese text | English text |
| --- | ---: | ---: |
| Letters saved by tapping the strip | 36.7% → 37.9% | 41.2% → 41.2% |
| Slips that Space fixes | 67.9% → 68.3% | 74.2% → 73.9% |
| Slips that became another wrong word | 183 → 171 of 5,686 | 190 → 181 of 4,725 |
| Correct words changed | 1 → 1 of 2,386 | 1 → 1 of 2,797 |

**Known limits.** Nobody has published Portuguese swipes, so the Portuguese checks use drawn strokes. Speed, 120 Hz and memory on a physical iPhone were not measured. Phonetic misspellings such as “geito” and “serto” can still become another word, and one Backspace restores them. See the [method and full results](docs/ios-benchmarks.md#swipes-and-typing-in-build-31).

### Tests and CI

- `Scripts/keyboard-replay/swipes.py` decodes 500 recorded swipes with the shipped decoder and lists. The people who drew them had no part in fitting it.
- The App Review notes now live in `ios/AppReviewNotes.txt`. A test checks that the app still accepts their sample pairing code, so the reviewer can open the consent alert.

## [0.11.0] - 2026-12-23

Source build 30. TestFlight shows it as 1.0 (30). The Mac app has no user-visible changes.

### Keyboard dictionary

- **Suggestions in order of use.** Two new lists with 30,644 Brazilian Portuguese and 30,297 US English words fill the strip. TestFlight 1.0 (29) had 804 words, and they only appeared where iOS had nothing to offer.
- **The sentence picks the language.** The last two words decide which language goes first. When they give no clear sign, your dictionary choice decides, or your dictation language if you chose **Both**.
- **Words you typed correctly stay.** Build 29 could turn “friday” into “Frida”, “joão” into “jogo”, “iphone” into “phone” and “kkkk” into “kkk”. A word on either list never becomes another word now. Space still adds the capitals of well-known names and abbreviations, such as **Curitiba**, **iPhone** and **CPF**.
- **Portuguese accents.** Space changes “meu pais” to **meu país** and “um cafe” to **um café**, and keeps **meus pais**. It also restores accents in less common words such as **decidirão**, and it prefers **dói** to “foi” when you type “doi”.
- **English apostrophes.** In English text, Space fixes “im”, “thats”, “theres”, “shes”, “whats”, “wheres” and “hows”. “Me chama no whats” stays. **We'll**, **we're** and **it's** wait for a tap, because “well”, “were” and “its” are words too.
- **Endings are yours to choose.** Space adds a missing last letter only when one word clearly fits, so “mensage” becomes **mensagem**. “Obrigad” waits for you to tap **obrigado** or **obrigada**.
- **Paths and undo.** The keyboard leaves `src/nao` and punctuation inside a replacement alone. It still accents `sim/nao`. It skips automatic edits until the field has an identifier for undo.
- **Learning and suggestions.** Turning off autocorrect stops passive learning. Suggestions from spelling, personal vocabulary and swipe typing wait for both dictionaries so the keyboard can exclude words flagged as vulgar. You can still type those words yourself.
- **Next word in either language.** A familiar phrase suggests its next word even when the other dictionary has priority.
- **Swipe typing** knows 181 more Portuguese and 146 more English words, and 65 Portuguese words follow the 2009 spelling reform. The other words keep their order, and the swipe decoder is unchanged.

A replay typed 800 sentences per language through each version, with the iOS dictionaries of the simulator. None of them had been used for tuning. Each cell compares build 29 with the release replay. The slip and two-slip comparisons use the same seeded inputs on both engines at `290ddab`, before the final filtering changes.

| | Portuguese text | English text |
| --- | ---: | ---: |
| Letters saved by tapping the strip | 27.0% → 36.7% | 28.2% → 40.5% |
| The same with the other language first | 9.2% → 35.7% | 12.5% → 40.0% |
| Correct words changed | 8 → 4 of 4,773 | 5 → 4 of 5,517 |
| Slips that became another wrong word | 19.6% → 5.9% | 12.3% → 5.0% |

**Known limits.** The eight changes that remain hit rare names, or words such as “bicicletaria”, that neither the lists nor iOS know. One Backspace restores them. A word with two slips is fixed less often than before (39.1% → 27.7% in Portuguese, 46.7% → 25.7% in English), but it becomes a wrong word far less often too (36.1% → 7.4% and 29.2% → 5.5%). Typing on a physical iPhone was not measured. See the [method and full results](docs/ios-benchmarks.md#0110-build-30-keyboard-dictionary).

### Tests and CI

- `Scripts/keyboard-replay/replay.py` types sentences through the shipped keyboard engine and the iOS dictionaries of a simulator. With `--accents` it types the accented words of the Portuguese list without their accents and counts the ones that become another word.
- The fast Swift suite now runs tests in sequence. This keeps unrelated work from delaying the clipboard callbacks that three auto-submit tests wait for. The two-second deadlines and all test cases stay in place.

## [0.10.0] - 2026-12-22

Source build 29.

### Security

- **Mac Companion now requires TLS 1.3.** Update the Mac and iOS apps, then get a new code directly from your Mac. The iPhone or iPad checks the Mac’s certificate before sending credentials or audio. Only the newest unused code works. Quitting the Mac app clears its certificate and pairings.
- **Separate local API.** The OpenAI-compatible API uses its own loopback listener on port 8421 by default. Companion uses port 8420 by default. Stopping one closes its connections without changing the other service’s routes or pairing code.

### Fixed

- **Cancellation and timeouts.** Choosing local processing cancels a pending pairing. Cancelling a preview closes its connection. A silent Mac can no longer stall pairing or transcription indefinitely. The app reports certificate and Keychain errors.
- **Shared audio.** Exactly two hours of audio now fits the limit. The app explains the 512 MB and two-hour limits, keeps empty or unreadable files for retry and waits until the clip is saved before removing a recovery copy. It can restore a missing clip without duplicating its transcript.
- **Mac transcription hooks.** The app keeps the original transcript if a hook closes its input early or fails to deliver a complete result.
- **Website.** The dictation demo checks whether it is still visible before announcing a paste. The install instructions in both languages match the locked dependency.
- **Temporary exports.** Changing formats replaces the previous export. Leaving the transcript or relaunching the app removes leftover copies.
- **Numbers in English dictation with Kirinki.** In Clean mode, 0.9.0 to 0.9.3 could write a wrong number when you corrected yourself. "Five hundred fifty, wait five hundred sixty dollars" became "$55,560", and "twenty five, actually thirty five seconds" became "2035 seconds". A correction now keeps only the new wording, or everything as you said it, and two numbers never run together. If you dictated amounts, dates or quantities in English with Kirinki, compare them with the recording. Verbatim mode, other languages and the Cohere and Apple engines were not affected.
- **Pairing a Mac again.** In 0.9.2 and 0.9.3, unpairing also switched the iPhone or iPad to local recognition only, without saying so, and a new pairing was then never used. Unpairing now keeps your routing choice, and nothing is sent without your consent. If you unpaired with one of those versions, choose **Auto** again in **Privacy & Sync**, under **Inference Routing**.
- **Corrections in context.** Clean mode keeps both endpoints of a spoken range, avoids cutting a capitalized name in half and recognizes a new time in “at seven, actually eight thirty”.
- **Sentence starts.** Removing a filler word at the start of an English sentence no longer leaves a lower-case first letter.
- **Keyboard AI bar.** Text in the field can no longer pose as your request. The filter missed `<prompt>` tags and the second copy of a doubled tag.

### Changed

- **First English dictation on the Mac.** Kirinki prepares the model at launch and recording start, reuses a successful warm-up and retries a failed one. Its status now identifies the Mac GPU correctly. A very short recording can still finish before preparation does.
- **English cleanup.** The editor preserves ambiguous signs, operands and correction chains. It can leave extra words in the result. See the [measurements and limits](docs/ios-benchmarks.md).

### Models and tests

- `Specs/CompanionRouting.tla` is new. It covers pairing, consent, unpairing and routing, and the shipped `CompanionSessionController` is checked against it over 1,200 random steps.
- `Specs/IOSCaptureHandoff.tla` now describes the App Group storage the apps ship. It used to be compared with a Swift copy that no app code used, so that copy is gone (185 lines).
- All 15 models pass, with 5,042 distinct states.

### CI

- Xcode boots the iPhone simulator during the test step and runs the host, keyboard and recovery suites without the device benchmark. Missing simulators and runs with no passing tests fail the job. Both CI jobs have a 20-minute limit.

### Corrected measurement

- The 0.9.0 entry says `SRBR+LZFSE` shrinks a 200-word reply to 306 B, 95% less than JSON+LZFSE. That sample repeated the same few words. For 208 words of ordinary Portuguese, read by a synthetic voice in 86 seconds and transcribed by the real model, the reply is 2,175 B, 73% less than JSON+LZFSE (8,191 B). The audio sent to the Mac was 1,568,469 B, so the reply is a small part of the traffic either way.

## [0.9.3] - 2026-12-22

Source build 27 (App Store iOS version `1.0`, build `27`).

### Changed

- Call the memory and hardware figures in **Labs & Diagnostics** readings for this device only. They were labeled "telemetry", although nothing is sent.

### Fixed

- Show **Cancel** next to **Allow & Confirm** before pairing with a Mac. iOS 26 hides the cancel button of a confirmation dialog, so the only visible choice was to allow. An alert now shows both, for new pairings and for pairings kept from an earlier build.
- Stop a Mac pairing in progress when you unpair or start another one. Its request kept running and could still send the device name and pairing code.

### Tests

- Require an alert with both buttons for pairing consent. The check failed on the previous view.
- Run the silent-socket cancellation test for transcription, for pairing and for pairing during the TLS handshake. Both pairing cases failed before the fix.

## [0.9.2] - 2026-12-22

Source build 26 (App Store iOS version `1.0`, build `26`).

### Changed

- Add a dedicated **Privacy Policy** section to `SECURITY.md` explicitly covering iPhone, iPad, and macOS data handling, zero third-party AI data sharing, local open-weight Cohere Transcribe 2.0 Nano and optional English-only Kirinki-110M execution, one-way SHA-256 verified Core ML downloads, Apple `SpeechAnalyzer` system fallback, optional Mac Companion disclosure, macOS-only loopback API/iCloud scope, data deletion, and controller contact details.
- Expose in-app Privacy Policy links in Onboarding, About Sussurro, and Privacy & Sync settings, clarify on-device/offline model labels across Dictation, Keyboard, and Model Manager (including Kirinki-110M), add `NSPrivacyAccessedAPICategoryFileTimestamp` (`C617.1`) to `PrivacyInfo.xcprivacy`, and update host and keyboard `NSMicrophoneUsageDescription` strings for manual Dictate, Auto Start, and optional Warm Keyboard Session.
- Require explicit versioned consent (`companionConsentVersion`) and a pre-pairing confirmation dialog before pairing or reactivating upgraded Mac Companion credentials.

### Fixed

- Serialize Companion pairing, confirmation, unpair, and `.localOnly` transitions in `CompanionSessionController` with `configEpoch` checks, `NWConnection.forceCancel()`, and atomic `SecItemUpdate` Keychain writes (`SecItemAdd` only on `errSecItemNotFound`), blocking in-flight uploads, Tailscale fallbacks, and stale UI status overwrites (including `SRBR` binary responses).
- Keep `LearnedWordsStore.reload(prunePersisted: false)` read-only in the host app to prevent cross-process `UserDefaults` races while preserving "Clear learned" availability when expired pending bytes remain on disk; `KeyboardViewController` runs persisted pruning on appear.

### Tests

- Prune duplicate `learnedWordsPendingDataEnablesClearAndClearAllRemovesBothKeys` and standalone `companionPairWithoutConfigurePreservesExistingRecord` (folding staged pairing check into `companionLoopbackPairingAuthAndTranscriptionRoundTrip`); simplify `privacyPolicyAndInAppDisclosuresCoverNoThirdPartyAI` to standing policy/manifest/dialog contracts (including `Kirinki-110M`).
- Add `defer` stream cleanup across `CompanionAndSyncTests` concurrency cases, non-blocking `Mutex`-backed `withTimeout`, and regression checks for legacy preference decoding, expired-only pending word cleanup, `forceCancel()` silent-socket abort, overlapping pairing ownership, and `.localOnly` oscillation.

## [0.9.1] - 2026-12-22

Source build 25.

### Changed

- Updated `BradleyFarquharson/cohere-metal` from `3ff826a` to `6a63cfa`. It adds 2- and 3-bit trellis-coded compact weights with a bounds-checked loader. Real-weight `CohereMetalIntegrationTests` passed 5/5, including beam search.
- `./init.sh` and CI use SwiftPM's default Swift Build. The deprecated native backend cannot find the FoundationModels macro plugin on Xcode 27.2.
- The landing page plays AV1 copies of the four demo films when the browser reports smooth AV1 decoding. Chrome fetched 11,545,330 B after input instead of 28,134,115 B (−59.0%). The AV1 files scored VMAF 96.0–96.9 against the previous films. The H.264 files every other browser gets shrank 20.1% at VMAF 96.3–97.5. `Scripts/encode_films.sh` rebuilds both sets.
- The social card is a 65,747 B JPEG instead of a 281,111 B PNG.

### Fixed

- `./Scripts/package_app.sh release` still required the old cohere-metal revision, so it stopped before compiling. The guard now expects `6a63cfa`, and a test fails if `Package.swift`, `Package.resolved` and the guard disagree.
- cohere-metal `6a63cfa` refuses beam search for compact bundles whose decoder embedding is not Q4 or trellis-coded. Sussurro now reads that format from `compact.json`. It no longer offers beam search for NF3/NF4 bundles, which would otherwise fail every dictation while the setting was on. Settings explains why, and the runtime label shows the real decoder format instead of always Q4.
- If an AV1 film fails, the page switches to H.264 at the same position and keeps the error panel hidden. The panel still appears when H.264 also fails. Playback resumes only if the viewer was playing. The saved position applies only to the same film.
- The web replay waited 75 ms past the demo's 450 ms settle timer, so 7 of 16 concurrent scenarios read it too early. It now waits up to 500 ms more and fails beyond that.

### CI

- Changes that touch only `docs/`, `plans/`, `Reviews/`, Markdown or `LICENSE` skip both native jobs.
- The iOS keyboard job enables Xcode compilation caching and falls back to any earlier keyboard cache after a version bump. A warm run hit 22 of 23 cacheable compile tasks and finished the build in about 49 s instead of about 6 minutes.
- The Swift job finished in 51–52 s with a warm Swift Build cache instead of 2 min 34 s.

### Tests

- Removed a duplicated iOS memory-sample test and reduced a prompt-token test to the vocabulary IDs no other test pins.

### Verification

- `./init.sh check`: 207/207 tests in 32 suites in 1.222 s, 14 TLA+ models with 4,579 distinct states, zero `@unchecked Sendable`.
- `./init.sh check-models`: `CohereMetalIntegrationTests` 5/5 against real weights. The Core ML and Kirinki archive tests skipped because the archives are absent on this host.
- Web replay: 16 scenarios at 375, 390, 768 and 1440 px in both locales and themes, zero layout shifts. Initial wire bytes rose from 46,047 to 46,539 B (+1.1%) for the fallback code. Back-to-back median LCP was 1,472 ms at `0370a0b` and 1,300 ms on this build.
- Release gate (fresh-context cross-model review): the first round blocked on the packaging pin. It also reported upstream risks in cohere-metal `6a63cfa`. `checkTrellis` uses unchecked offset arithmetic and does not match tensor shapes to the model config. A malformed local bundle could trap or read out of bounds on the GPU, but no remote delivery path was found. `tools/trellis.py` loads a temporary dylib and `build_tiny.sh` downloads archives without digests, but neither runs during a SwiftPM build. All three are accepted for 0.9.1 and left for upstream, because compact Metal bundles come only from local folders. Revisit this before distributing compact models remotely. The second round passed on the fixes.
- Not verified here: iOS Simulator tests (no simulator runtime on this host; CI runs the UIKit keyboard suite), Safari and Firefox AV1 playback, physical devices, and an App Store or TestFlight build.

## [0.9.0] - 2026-12-19

Source build 24.

### Added

- **Kirinki-110M English Core ML stack (`KirinkiCoreMLActor`, `KirinkiEditActor`, `OfflineITNFormatter`, `KirinkiCoreMLInstaller`):** Optional pre-compiled `FeanorLabs/Kirinki-110M` bundle (`74.15 MB` ZIP, SHA-256 verified, CC BY 4.0 ASR + Apache 2.0 Edit-14M & OfflineITN) strictly isolated to English (`language != .en` throws `KirinkiCoreMLError.unsupportedLanguage`; `SussurroEngineRouter` routes non-English to Cohere). On macOS, `Preprocessor` runs on `.cpuAndGPU` and `Decoder`/`JointDecision` run on `.cpuOnly` to bypass the macOS 27.3 ANE blank-output bug; on iOS, `Preprocessor` targets `.cpuAndNeuralEngine` with a one-shot blank-frame fallback to `.cpuOnly`.
- **Shared `VerifiedArchiveInstaller` & `ModelInstallLifecycleMachine`:** Unifies strict ZIP validation, streaming SHA-256, read-only override guards, `OperationLock`, and atomic swap across Cohere and Kirinki installers.
- **`SRBR` binary Companion response codec (`CompanionBinaryResponseCodec`):** Delta-centisecond timestamped response format negotiated via `Accept: application/vnd.sussurro.response-v1` alongside LZFSE compression (`19,829 B` raw JSON -> `6,162 B` JSON+LZFSE -> `306 B` `SRBR+LZFSE`, **−95.0%** vs JSON+LZFSE on a 200-word payload).
- **Three new TLA+ state machines (14 total, 4,579 distinct states, 1,442 conforming trace observations on `everystate 0.4.13`):** `KeyboardCaptureOwnership`, `EngineRouting` (caught and fixed an ABA `switchGen` counter-wrap bug), and `ModelInstallLifecycle`, with negative counterexample tests via `checkTraceRejected`.

### Changed

- Updated `BradleyFarquharson/cohere-metal` from `0a2e85f` to `3ff826a9d4ffd43a42632aed550627dab60c6408` (enabling word timestamps on 2.15B bundles) and `everystate` to `0.4.13`.
- Extracted `KeyboardEmojiController` and `KeyboardDictationEngine` out of `KeyboardViewController` (−212 LOC in the controller) with live palette and recent-emoji providers.
- Split `.github/workflows/ci.yml` into parallel `swift-core` and `ios-keyboard` jobs with DerivedData caching, and split `init.sh` into fast `check` (`--skip IntegrationTests`) and live-weight `check-models`.
- Optimized `docs/` landing page with high-priority LCP image preload, `contain-intrinsic-block-size`, `contain: layout style paint`, `forced-colors` borders, and CSS custom-property progress transform; removed 4 unreferenced dead assets (`5,481,100 B`).

### Verification

- `./init.sh check`: **205/205** tests in 32 suites in **0.995 s** (14/14 TLA+ specs, `0` `@unchecked Sendable`, `0` `SUSSURRO_DIAGNOSTICS`).
- `./init.sh check-models`: **3/3** live Core ML tests in 2 suites in **1.775 s** (`Kirinki` load `85.2 ms`, warm `57.8 ms` / `89.8× RT`, steady-state `Edit-14M` `1.01–2.37 ms` vs `Cohere Core ML` `151.4 ms` / `34.3× RT`). `CohereMetalIntegrationTests` skipped because `~/.cache/cohere-metal/nano/weights.bin` is absent on this host.
- `SussurroIOS` Simulator (`iPhone 18 Pro`): **31/31** tests in 2 suites passed in **6.641 s**.
- Web replay (16 Chrome scenarios): **0** shifts, **0** recent-input shifts, median LCP `1,282.0 -> 1,014.0 ms` (−20.9%), FCP `1,236.0 -> 876.0 ms` (−29.1%), initial wire `46,009 -> 46,047 B`.
- Deploy-gate status: **PASS** (independent `gpt-6.3-astra` Round-3b acceptance on `b5b5208`; all `SEC-01..SEC-10` and `NEW-01..NEW-03` closed).
- See [native report](docs/ios-benchmarks.md) and [web report](docs/web-benchmarks.md) for full caveats and LOC breakdown. Physical iPhone tests remain pending.

## [0.8.2] - 2026-12-16

Source build 23.

### Fixed

- Refresh the active word when offline spelling becomes available after launch or memory pressure, including with swipe typing off.
- Preserve the verb in “Espero que a saude” in both language priorities. Keep “saúde” as the default for a standalone word.
- Clear timed confirmations on dismissal and hide Paste while browsing emoji. Recheck the empty field before pasting.

### Tests

- Check the last emoji row on compact and wide keyboards, reopen the suggestion strip during a confirmation and replay delayed dictionary loading with no system guesses.

## [0.8.1] - 2026-12-16

Source build 22.

### Fixed

- The emoji panel fits whole rows above the toolbar, settles on a row after dragging and removes the blur and inverted selection behind category icons. Word suggestions stay hidden until you return to typing.
- Longer corrections use the empty third slot. A lone undo label uses the whole suggestion area. History and Dictate keep their positions.
- Typed words can use both bundled word lists even with swipe typing off. Corrections cover more Portuguese accents, short English swaps and repeated letters such as “writting”. The keyboard still respects field settings, protected words and immediate undo.

## [0.8.0] - 2026-12-14

Source build 21 for macOS and iOS.

### Changed

- Automatic iOS previews use a bounded local window after a useful Mac response. A paired eight-second loopback replay transferred 146,326 HTTP bytes, down from 1,220,164 with stub recognition. The full final request still uses the selected route.
- The two demos in both languages now total 56,194,666 bytes, down 55.35% at the same 1080p60 resolution and frame rate. The video selector reserves space before scripts run. Switching languages keeps the release link and tablet tabs in place. Inactive panels no longer leave a large gap under mobile dictation.
- SwiftPM and the package builder pin Cohere Metal at 0a2e85f. CI verifies Everystate 0.4.12 and restores timestamps for byte-identical sources before running the same checks as local development.

### Fixed

- Home and keyboard Stop finish one original job. The host coalesces overlapping inbox scans. Expiry cannot reactivate an old microphone session.
- A fresh keyboard request takes precedence over a new recovery scan. If the host is already busy it reports the conflict and preserves the request. Failed recognition leaves the audio for the next launch.
- The three Core ML installation sources share progress and error handling. Progress from a finished operation cannot replace a newer result.
- A live audio log stays locked through commit. Sharing publishes a complete file and recovery reuses its UUID.
- Empty formatted transcripts fall back to the original for paste, display and export. Timed subtitle cues keep their original words.
- The vocabulary matcher retains boundary scores and ordered ties. A 4,000-word SRT plus VTT export fell from 9.40 to 1.74 ms. Subsecond hook deadlines take effect.

### Verification

The [native report](docs/ios-benchmarks.md) covers 197 Swift tests, 27 Simulator tests, eleven state models and timing regressions. The [browser report](docs/web-benchmarks.md) lists all 30 baseline shifts and the 16 clean replays. Physical iPhone measurements remain outstanding.

## [0.7.0] - 2026-12-14

Build 20 (iOS TestFlight / App Store submitted as `1.0 (20)`).

### Added
- **Whisper Notes Core ML v2 Neural Engine runtime (`CohereCoreMLActor`):** Upgraded to [`WhisperNotesHQ/cohere-transcribe-2-nano-coreml`](https://github.com/WhisperNotesHQ/cohere-transcribe-2-nano-coreml) (pinned Hugging Face revision `212777c`, Apache 2.0) using 4 compiled packages (`CohereEncoder` 5/15/35 s adaptive windows, `NanoCrossKV`, multifunction `NanoDecoderStep` `prefill` + `main` with 351-slot KV cache, and `.cpuOnly` `NanoBoundary` + `NanoCTC.bf16` word timestamps loaded lazily only when timestamps or forced alignment are requested).
- **`SussurroEngineRouter`:** Unified macOS engine routing between `CohereMetalActor` and `CohereCoreMLActor`, unloading the inactive backend on switch and guarding concurrent backend switches with `switchGeneration` + `configure(variant:folderURL:)`.
- **1-click Core ML download & fetch tooling:** Added `@concurrent` streaming ZIP verifier & Core ML compiler (`CohereCoreMLInstaller`, with pinned byte-length + SHA-256 verification on both default and custom HTTPS mirror URLs, pre-staging size caps, per-operation lock & cleanup, and atomic `replaceItemAt`) across macOS Settings, iOS `ModelManagerIOSView`, and [`Scripts/fetch_cohere_coreml.sh`](Scripts/fetch_cohere_coreml.sh) (kernel-atomic `renamex_np(RENAME_SWAP)`).

### Security, Reliability & UI
- Rejects non-finite audio before silence classification in `CohereCoreMLActor` / `CohereCoreMLFrontend`, degrades gracefully to text + `alignmentError` if timing assets or outputs are missing while keeping `align()` strict, treats `SUSSURRO_COHERE_COREML_DIR` overrides as strictly read-only, prevents concurrent dictation starts during active Core ML model removal (`isRemovingCoreML`), and updates Settings/About attribution and pt-BR/en-US installer localization.

### Verified
- **`./init.sh check`:** **180/180** tests in 30 suites passed (`0` `@unchecked Sendable`, `0` `SUSSURRO_DIAGNOSTICS`, `10/10` TLA+ specs), including live Core ML `CohereCoreMLIntegrationTests` (`ANE ratio=1.000`; `145.6 ms` `pt-BR`, `160.9 ms` `en-US`, `171.3 ms` code-switch) and real HF ZIP install (`2.697s`) + `renamex_np` in-place upgrade.
- **`SussurroIOS` Simulator (`iPhone 18 Pro`):** **24/24** tests in 2 suites passed.

## [0.6.0] - 2026-12-14

Build 19 (iOS TestFlight shipped as `1.0 (19)`).

### Performance, Wire Efficiency & Dependencies
- **Updated `cohere-metal` dependency:** Pinned [`BradleyFarquharson/cohere-metal`](https://github.com/BradleyFarquharson/cohere-metal) to `08e47d6` across `Package.swift`, `Package.resolved`, and `Scripts/package_app.sh`.
- **Adaptive `SRB2` wire codec + HTTP LZFSE compression:** Added blockwise Burg LPC + partitioned Rice + 3-tap Long-Term Pitch (`SRB2`) and HTTP `Content-Encoding: lzfse` with automatic fallback (`SRB2` -> `SRB1` -> JSON). In `HillclimbBaselineTests`, a 10 s 16 kHz sample dropped from `856,851 B` JSON / `98,967 B` `SRB1` to **`44,165 B`** (`-55.4%` vs `SRB1`, `-94.8%` vs JSON); compressed Portuguese audio fell from `134,258 B` to `86,214 B` (`-35.8%`), and HTTP JSON responses shrank from `19,829 B` to `6,215 B` (`-68.7%`).
- **`FuzzyVocabularyMatcher` 2-gram pigeonhole index:** Replaced linear vocabulary scans with unboxed parallel arrays, char/bigram bitmask pruning, and pigeonhole 2-gram bucketing (`fuzzy_10x_ms` improved from `45,944 ms` to **`373.90 ms`**, `~123x` faster) while preserving exact vocabulary priority tie-breaking against a brute-force oracle.

### Formal Verification & Test Speedup
- **Ten TLA+ models (`2,168` distinct states):** Added `Specs/PasteDelivery.tla` (`27` states), `Specs/AudioCaptureLifecycle.tla` (`6` states), and `Specs/CompanionSession.tla` (`729` states) wired directly to `PasteDeliveryMachine`, `AudioCaptureLifecycleMachine`, and `CompanionSessionMachine`. All ten specs pass parallel `everystate 0.4.11` model checking and `everystate conform` trace verification.
- **Fast suite & property regressions:** Expanded `BugRegressionPropertyTests.swift`, cut poll/hook/shared-model overhead across test suites (`168` unit tests in `28` suites run in `1.492s` locally), and added `./init.sh check`.
- **Faster CI:** Updated `.github/workflows/ci.yml` with cached SHA-256 verified `everystate v0.4.11`, parallel TLA+ model checking, `--build-system native` + SwiftPM caching, and a `SUSSURRO_DIAGNOSTICS` leakage guard.

### Security & Hardening
- **Closed four security-gate findings:** Ordered `consumeRecordingHandoff` ahead of applying URL `lang` in `SussurroIOSApp`; guarded `CKContainer.default()` with `hasICloudContainerEntitlement()` in `CloudKitSyncEngine`; enabled iOS `.completeFileProtectionUntilFirstUserAuthentication` in `HistoryStore`; and declared `NSLocalNetworkUsageDescription` + `_sussurro._tcp` in `ios/project.yml`.
- **Codec & HTTP bounds:** Hardened `decompressLZFSE` against silent `compression_decode_buffer` truncation (`expectedSize + 1` check), enforced `16 MiB` decompression-bomb and `CompanionClient` receive size caps, checked `SecRandomCopyBytes` return status, and revalidated macOS Secure Input + `postSubmitEvent` results after the clipboard-restore grace period.

### Website (`docs/`)
- **Over 50% fewer bytes & zero CLS:** Cut throttled cold-load Chrome 3G response wire bytes to **`36,232 B`** (`4` requests; `-71.3%` vs desktop baseline `126,307 B`, `-50.8%` vs mobile `73,713 B`), converted `docs/` styles to `@layer` + `light-dark()` + logical properties (`2,051 -> 586` CSS LOC; `3,304 -> 1,692` total web LOC, `-48.8%`), eliminated inline `<script>` via `@media (scripting: enabled)` with `<noscript>` iOS preview fallbacks, locked Reader heights across modes, and verified **`0` layout shifts** across all 8 scenarios and `320..1440px` in [landing page measurements](docs/web-benchmarks.md).

## iOS 1.0 (18) - 2026-12-13

- Typing, swipe and correction behave as in build 17. Some swipes on the device still insert nothing. [Plan 004](plans/004-keyboard-decoding-v2.md) tracks the fix.
- Developer builds made with `SUSSURRO_DIAGNOSTICS` record why a swipe or correction was dropped. Release builds contain none of this code.
- The privacy manifest now declares the keyboard's elapsed-time check (35F9.1) and the host app's active-keyboard check (3EC4.1).
- **iCloud sync is no longer offered on iPhone and iPad.** The iOS app has no iCloud entitlement, so turning the option on made the app close at every launch. Build 18 ignores the setting if an earlier build saved it. The Mac keeps its own option.
- The privacy policy now covers the iPhone and iPad app: it collects no data, and audio leaves the device only for a Mac you pair.

## iOS 1.0 (17) - 2026-12-13

- Swipe typing now works in ordinary text fields even with spell checking disabled. The decoder considers neighboring start and end keys, and can reload its indexes after memory pressure.
- Brazilian Portuguese and US English corrections prioritize swapped letters and restore common accents in either language order. The space bar shows that order. Long presses put Brazilian accents first and offer ordinal forms on digits.

## iOS 1.0 (16) - 2026-12-13

- Dictation brings the recording status and finished text into view even when started from the bottom of Home. Empty final Nano results get a local fallback. Blank transcripts no longer appear as successful dictations.
- Settings rows respond across their full width. Home no longer polls setup every second or repeatedly inspects bundled model metadata.

## [0.5.3] - 2026-12-12

Build 14 (internal TestFlight, 2026-12-13)

- The bilingual iOS keyboard corrects “Quero que voce faca” to “Quero que você faça” with either language first. It keeps “uma faca” and supports immediate undo.

Build 12

- iOS keyboard recognizes short Portuguese and English cues when an ambiguous word is valid in the dictionary. Space now changes “Agora faca” to “Agora faça” and preserves “uma faca”. Backspace restores the original spelling. The keyboard skips unnecessary dictionary and pattern checks while typing.

## [0.5.2] - 2026-12-12

Build 10

### Keyboard
- Follow light and dark changes while the keyboard stays open. Automatic uses flat, matching letter and modifier keys. Fixed themes retain their key colors while the surrounding controls follow the host.
- Repaint the keys, suggestions and visible callouts together. Keep key geometry and VoiceOver elements intact when only the appearance changes.

## [0.5.1] - 2026-12-12

Build 9

### Keyboard
- Keep letter weight stable across Shift changes. Double-tapping Shift now locks capitals at sentence start too. Honor the field’s capitalization mode and explicit light or dark appearance. Keep the number row and bottom keys stationary across typing layers.
- Add a key sound toggle alongside haptic strength. The settings preview uses the keyboard’s impact intensity.
- Redraw only affected keys for ordinary taps. Reuse a dictionary index until its inputs change and compute each candidate’s typo score once during sorting.
- Add [keyboard plane transitions](Specs/KeyboardPlane.tla), randomized trace checks, simulator render attachments and [synthetic performance results](docs/ios-benchmarks.md).

### Website and CI
- Reserve space for translations and reader states. Reduce cold response bodies by 55.7% in the [Chrome measurements](docs/web-benchmarks.md). The smaller on-demand video uses 720p30.
- Refresh the SwiftPM build cache per version and verify all seven models with Everystate 0.4.10.

## [0.5.0] - 2026-12-12

Build 8

### Added
- Swipe to type in the full iOS keyboard. Lift to insert a word, tap an alternative or use Backspace immediately to undo. Two local [word indexes](THIRD_PARTY_NOTICES.md#glide-word-indexes) cover 30,000 Brazilian Portuguese and 30,000 English entries.
- Keyboard settings now show **Both** as the default language priority. Swipe typing, autocorrection and optional Apple Intelligence suggestions have separate switches.

### Fixed
- Check both iOS dictionaries before changing a word automatically. Keep ambiguous words such as “ill” and “lets” literal and offer contractions on tap. Discard stale suggestions after a field or cursor change.
- History and transcript exports fall back to the original text when the formatted version is empty. Timed subtitles retain their cues. Export errors offer a retry.
- Kept controls steady as dictation status wraps, expanded timed word tap targets, and shortened keyboard practice instructions. Trackpad feedback is immediate. The homepage has larger touch controls, simpler motion and updated bilingual guidance.

## [0.4.1] - 2026-12-12

Build 7

### Fixed
- The keyboard shows live levels in the inline strip for both local and warm-host dictation. Quiet speech gets logarithmic gain. A WebKit startup message alone can no longer switch the UI to recording.
- Stops, cancellations, missing audio, disconnected tracks and failed page setup release the recording. Late buffers from an older recording cannot enter the new one. Pending audio writes finish before cleanup.
- History entries with identical timestamps have a stable order before truncation. Repeated CloudKit syncs skip unchanged uploads.

### Changed
- Updated CohereMetal and the GitHub Actions pins. CI downloads a checksum-verified Everystate binary, skips the launch film checkout, and runs SwiftPM once. All six trace checks use the same checker on `PATH`.
- Added a sixth model for keyboard PCM, a real WebKit test using synthetic input, and distinct accessible labels for the website’s copy buttons.

## [0.4.0+6] - 2026-12-11

### Changed
- Reconciled the launch-film branch with the published build 5. The Mac app, iOS app and extensions now use build 6. Runtime behavior is unchanged.
- Updated the keyboard guide, architecture notes and release checks for inline dictation, cancellation, the language badge and the difference between local and app-assisted recording.

## [0.4.0+5] - 2026-12-11

### Changed
- The website now plays the 45-second launch film at 1080p60 with Portuguese and English captions.
- The Mac and iOS apps share a seven-bar voice signal. On iPhone and iPad the recording action remains available while you scroll.
- The keyboard keeps its keys in place during dictation, with separate stop and cancel buttons. Local capture shows live levels. App-assisted capture shows a static indicator. Recent dictations and tap-only predictions remain available while typing.

## [0.4.0] - 2026-12-11

### Added
- About on iOS and iPadOS, plus a redesigned Mac About window. Both read the installed version and build from the bundle and link to the website and GitHub.
- Brazilian Portuguese and US English keyboard preferences, a grouped emoji picker with recent choices, and optional on-device next-word suggestions using Apple Foundation Models. A tap inserts the suggested word.
- The keyboard history menu offers five recent transcripts on demand. An opt-in Mac shortcut pastes the latest transcript without submitting it.

### Changed
- Mac Studio, the menu bar, capture HUD, History and playback now separate recording controls from text. Settings uses a sidebar.
- The iPhone and iPad host keeps dictation controls accessible while scrolling. Onboarding, setup, history, transcript export, settings, models and diagnostics adapt to available space.
- The share extension reports import progress and failure. Live Activities distinguish recording, processing and completion.
- The bilingual website includes the launch video, captions and GitHub link. Swift CI uses the Xcode 27 runner to match the Swift 6.4 toolchain.

### Fixed
- Coordinated app and keyboard writes to shared history. Media cleanup follows a successful save. Recovery keeps audio when transcription fails.
- Prevented a cancelled tail drain from stopping a subsequent recording and respected per-app settings that disable automatic Return.
- Preserved warm-session results and protected URL fragments from keyboard autocorrection.

## [0.3.0] - 2026-12-11

### Added
- **`SRB1` binary Companion protocol (−88.45% wire bytes):** `CompanionBinaryCodec` (in `CompanionProtocol.swift`) converts Float32 PCM to Int16 little-endian, compresses with LZFSE only when that shrinks the payload, and frames it as `magic + JSON header + payload`; decoding bounds the header (16 KB), sample count (9.6 M) and LZFSE output before allocating. `CompanionClient` prefers `POST /transcribe-bin` and falls back to the JSON `/transcribe` route only on `404`. Measured on a 10 s, 16 kHz synthetic speech-like test signal (`HillclimbBaselineTests`): **856,851 → 98,965 bytes**; real speech will vary.
- **`SussurroKeyboard` iOS/iPadOS 26 keyboard (FullKeyboard architecture adapted from Hex, MIT):** single CoreGraphics multi-touch `SussurroKeyPlaneView` with rollover typing, key-callout magnifier, slide diacritics, spacebar trackpad, backspace repeat, `KeyboardAutocorrectEngine` 3-slot bilingual (pt-BR + en-US) predictive strip with one-tap revert, `LearnedWordsStore`, Apple-calibrated `SussurroKeyboardLayout`/`SussurroKeyboardPalette` metrics, and a Liquid Glass recording drawer.
- **In-keyboard capture:** `WebKitKeyboardCapture` (pooled `WKWebView` `getUserMedia` transport adapted from Hex) feeding `StreamingPCM16Resampler` (phase-continuous 44.1/48 kHz → 16 kHz), with `LoadGuard` Jetsam headroom accounting and an Apple Speech fallback when Core ML cannot run in the extension.
- **iOS state machines, model-checked and trace-conformance-tested:** `WarmSessionMachine` + `Specs/WarmSession.tla` and `KeyboardInteractionMachine` + `Specs/KeyboardInteraction.tla` (five specs in total, all run in CI).
- **`KeyboardDocumentSnapshot` late-insert protection (design reference: Keyboard-Live, Apache-2.0):** a late transcript never lands in a different field or after the caret moved; it is still saved to history.
- **Live Apple Intelligence preview (macOS + iOS):** `LivePreviewStabilizer` (LocalAgreement-2) splits the live preview into confirmed and volatile words; the opt-in `FoundationModelsLiveRefiner` refines only the confirmed prefix off the ASR path and rejects outputs longer than 1.6× the input. The macOS HUD shows it as a floating Liquid Glass capsule anchored at the caret (`CaretAnchorLocator`).
- **macOS delivery & capture options:** direct Accessibility insertion without touching the clipboard (`AccessibilityTextInserter`, falls back to verified paste), optional output mute while dictating (`SystemAudioMuter`, restores only what it muted), automatic microphone switch when the MacBook lid is closed (`ClamshellDetector`, IOKit), and an opt-in post-transcription script hook (`TranscriptionHookRunner`: owner/permission validation, stdin transport, hard timeout, fails open).
- **Personal vocabulary on iPhone/iPad** with iCloud sync of words and deletions (`vocabularyTombstones` + per-word `vocabularyAddedAt`). The Mac's own vocabulary list is not synced yet.

### Fixed
- **History wipe on one bad entry (data loss).** `HistoryStore.loadEntries` returned `[]` when any single element failed to decode (or the file was unreadable), and the next dictation then overwrote `history.json` with one entry. Elements now decode individually, the original bytes of any skipped row are kept once in a content-addressed `history.corrupt-<hash>.json` (`0o600`; if that copy cannot be written the file is moved aside instead), an unparseable file is moved aside before any save, and Clear History also deletes these recovery copies.
- **iCloud sync overwrote the cloud copy on every sync.** The CloudKit payload was written with ISO 8601 dates but read with the default numeric decoder, so the remote snapshot never decoded and was replaced by the local one. One shared codec (`SyncSnapshot.encodeCloudPayload`/`decodeCloudPayload`) is used both ways, and a missing, mistyped or undecodable payload now aborts the sync instead of being overwritten.
- **Vocabulary deletions never reached other devices.** The merge compared a tombstone with the whole snapshot's `updatedAt`, so a device that still held the word always looked newer and resurrected it everywhere. Each word now carries its add time; it survives a deletion only if it was re-added afterwards.
- **Companion dropped long transcriptions.** A single 15 s watchdog covered receipt *and* inference, cancelling the connection mid-transcription. Receipt and response delivery are now bounded separately, and inference is not. The server also refuses duplicate `Content-Length` and any `Transfer-Encoding` (`400`).
- **Auto-submit could press Return in the wrong app.** After a clipboard paste, the delayed `Return`/`⇧Return`/`⌘Return` now fires only if the app that was frontmost at paste time (the dictation target, or for Paste Last the app under ⌘V) is still frontmost; direct Accessibility insertion re-checks the target app too.
- **Forced AI polish leaked into the next dictation.** `toggleRecordingWithPolish` set the flag before the start could be refused (busy, mic permission, lifecycle); it is now bound to the recording only once capture starts.
- **System output stayed muted after quitting mid-dictation**, and a failed restore could unmute a different device the user had muted. Quitting now restores the mute, and restore only touches the device Sussurro muted.
- **Keyboard extension crash (`SIGTRAP`) on field changes:** `UITextDocumentProxy.documentIdentifier` is declared non-null but returns `nil` on iOS 27; it is now read through `KeyboardDocumentProxySafety` (KVC + `responds(to:)`).
- **Keyboard dictation never started / recorded silence:** wrong `WKUIDelegate` media-permission selector, an unmounted `WKWebView`, a suspended `AudioContext`, and `evaluateJavaScript` on async functions returning an unsupported Promise (now suffixed with `; true;`).
- **Warm-session dictation transcribed minutes of stale room audio (privacy).** While the iOS warm session was idle, the tap kept every sample since warm start, and a keyboard dictation transcribed all of it. Idle warm capture now keeps only a rolling 500 ms pre-roll; on start the app keeps exactly the audio since the keyboard's start timestamp (covering the ~150 ms command latency, so neither idle audio nor the first syllable is lost), and cancelling discards it (`AudioCaptureEngine.discardBufferedSamples`, `setIdleRetentionLimit`). Turning Warm off while a start is pending no longer opens the mic; expiry no longer strands an in-flight keyboard dictation, an orphaned keyboard capture (keyboard dismissed or killed mid-dictation) is cancelled after 5 minutes, and a Stop after expiry no longer opens a new warm period.
- **iOS warm session left half-alive by an in-app recording**, and two capture starts could race past their guards; in-app recording now stops the warm session properly and an `isStartingCapture` guard serialises starts.
- **Keyboard privacy:** typed words are learned only in plain prose fields: autocorrect on, not secure, standard keyboard, spell-check on, and no declared `textContentType` at all (the Keep Literal chip obeys the same gate), so password, one-time-code, e-mail, payment, phone and address fields (and future types) never feed the learned dictionary (`KeyboardLearningPolicy`, fail-closed); text redirected to the clipboard is local-only (no Universal Clipboard) and expires after 120 s.
- **Keyboard behaviour:** "Open Sussurro" works from the extension (`ContainingAppOpener`), the globe key shows the system keyboard list on long-press (`handleInputModeList`), dark-styled fields get the dark keyboard (`keyboardAppearance`), delete-word with a selection deletes only the selection, and the memory debug badge is DEBUG-only.
- **iOS dictation recorded silence after the first capture:** both iOS start paths now `await captureEngine.prepareForNextCapture()` so the off-main `AVAudioSession` deactivation cannot race the next start.
- **Auto-submit and clipboard restore could be silently dropped:** `TextInjector` pending restore/verify work is keyed per `NSPasteboard.name` instead of process-global statics.
- **Fuzzy vocabulary matching swallowed adjacent non-ASCII words** ("Cohere não funciona."), and oversized Companion audio now goes straight to the JSON route.
- **Spec gaps:** `LivePreviewOnlyWhenRecordingOrStoppedClean` was defined but never checked (now an `INVARIANT`); `KeyboardInteraction.tla` dropped an unreachable `pushToTalk` state and models "transcribed but not persisted → never insert".

### Changed
- **Website:** new "What's new in v0.3.0" section; payload −56% vs v0.2.0 (WebP hero icon via `<picture>`, dedicated 64/180 px icons), CLS `0`, Lighthouse 1.0 on performance, accessibility, best practices and SEO; English footer version fixed; scroll fade-ins removed.
- **Companion refuses large bodies before authorization:** the body limit is decided from the headers, so an unpaired LAN peer (or a request with a wrong token) announcing a large body gets `401` without the server buffering it; only an authorized audio route may send up to 64 MiB, other requests are capped at 64 KiB, and at most 8 connections are served at once.
- **iOS recording URL requires a keyboard handoff:** `sussurro-dictation://keyboard/record` starts the mic only for a fresh (≤ 10 s), single-use handoff the keyboard wrote to the App Group just before opening the app, so another app cannot start a recording; `/start` no longer turns Warm mode on by itself. Long-press "learn" in the suggestion strip obeys the same sensitive-field policy as passive learning.
- **Keyboard inserts only its own dictations:** the app publishes a transcript to the keyboard only for a dictation the keyboard started (app hop or Warm); dictations made in the app and imports stay in history. The keyboard auto-inserts a transcript only for a job it issued itself (kept in the extension's own storage, 15 min), and only once.
- **iCloud sync no longer drops dictations saved during a sync:** on macOS and iOS the sync result is reconciled with the history as it is after the sync (`CloudSyncMerger.reconcile`), so an entry saved while the sync was in flight — or while a failed sync handed back the old snapshot — is kept; deletions the sync learned still apply.
- **iOS version follows `version.env`:** the app and all extensions now ship `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` (0.3.0, build 3) instead of a hard-coded 1.0.0 (1); a test fails if `ios/project.yml` drifts from `version.env`.
- **Known CI gap:** the project requires Swift 6.4, but GitHub's `macos-26` runner ships Swift 6.3.3 (Xcode 26.6), which rejects the audio-engine retirement hand-off as a possible data race. CI is red on `main` and on this release branch until a Swift 6.4 runner is available or the hand-off is restructured; the local gates below pass.
- **CI:** model-checks all five TLA+ specs and fails on any `@unchecked Sendable` in `Sources/` or `ios/`.
- **Tests:** 138 SwiftPM tests in 27 suites (`swift test --no-parallel`, ~17–22 s incl. real Cohere inference) and 7 iOS simulator tests; the SRB1 benchmark test now asserts the binary payload is ≥ 8× smaller than JSON, which fails if LZFSE is not applied.

### Known limitations
- The LAN Companion is plaintext HTTP (Bearer token, no TLS yet); use it on a trusted network or over Tailscale. The loopback OpenAI-compatible API has no token (see `SECURITY.md`).
- On hook timeout only the hook process itself is killed; processes it spawned keep running.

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

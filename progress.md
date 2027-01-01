# Sussurro 0.17.1 (build 44) · 2027-01-01

Integrated the bilingual keyboard with `9b42d0c`. The first simulator run on `768fd37` passed 76 tests. Two independent reviews identified a prefix that could become a different word, ambiguous Portuguese accent cues, an unfiltered vocabulary source, and a difference between the tested and installed index loader. The follow-up uses the same loader, separates saved vocabulary from learned terms and includes real Space and Backspace touches. The same probe observed 16 incorrect replacements before the fixes and none after them, with both positive controls intact. The full local iOS selection passed 77 tests. The CI recovery test missed the two-second deadline on both initial revisions. Saving in the background alone did not resolve that failure.

The simulator checked 126,826 Portuguese and 111,126 English candidates. It rejected three additional spellings. Regeneration left 212,614 eligible entries and 4,054 preserve-only entries. The four-width website replay measured no shifts in 16 scenarios, including interactions.

Parallel cold construction cut the three-run median from 1.335 to 0.688 seconds. The memory guard keeps sequential construction when headroom is limited. The recovery test passed on CI at `3ba3b2f` and locally after integrating `210805b`. The 77 local simulator tests passed with zero skipped. Both language priorities retained the preposition in five additional phrases that formerly changed on Space. The two English replays with the older Portuguese dictionary passed separately after iOS initially supplied the current dictionary.

The [build 44 results](docs/ios-benchmarks.md) include the 330-slip comparison, incorrect replacements, the four alternating timing rounds, noisy taps, accents and swipes. The keyboard uses local dictionary and touch evidence. A model call for every keystroke would require a separate device budget and field consent. Prediction remains optional and tap-only. The repository has 15 Swift-backed TLA+ models and no TypeScript sources. No lifecycle changed. The measurements do not substantiate a 100-fold app-wide speedup, a 50% network reduction or a head-to-head result on hardware. Check signing, distribution and actual device performance independently.

# Sussurro 0.17.0 (build 43) · 2027-01-01

Integrated the Mac and iOS localization changes from `90f942c`, the feedback and dictionary restore flows from `2e72aac` and selected bilingual dictionary improvements from `e1026aa` on top of `38257b4`. Kept the shipped swipe decoder, memory-mapped index, privacy controls and held-space behavior. The older decoder from the closed PR #28 stays out.

The initial regression check caught six contextual errors. The focused run passed 46 tests, and the first iPhone 18 Pro simulator run passed 75 tests with zero skipped. Regenerating both dictionaries twice produced identical checksums. The release checks must also cover both system spell-checker versions, unaccented words, the recorded swipes and the signed bundles. Device microphone and VoiceOver checks remain manual.

# Sussurro 0.16.0 (build 42) · 2026-12-31

Full [`anomalyco/hex`](https://github.com/anomalyco/hex) audit (`dc0f6c0`, 4,063 tracked files since Sussurro’s Dec 29 snapshot `584c4c7`), keyboard ergonomics and capture hardening ([plan 012](plans/012-hex-keyboard-audit-and-polish.md)), five-pass mobile/web UI polish (`/break-ui`, `/fix-layout-shift`, `/mobile-native`, `/improve-animations`, `/emil-design-eng`), and independent cross-model defect fixes (`V1`–`V10`).

- **Native suite & formal models (`./init.sh check`):** Passed **349/349 Swift tests in 54 suites** (`45.233s`), all **15 TLA+ models (`5,090` distinct states)** including `KeyboardPlane.tla` (`15` distinct states with `ChordRequiresHeld` and `AutoCapHoldRequiresUpperHeld` invariants and `everystate conform` trace verification), zero `@unchecked Sendable`, and zero `SUSSURRO_DIAGNOSTICS`.
- **Keyboard swipe replay (`Scripts/keyboard-replay/swipes.py`):** 500 recorded swipes: **84.6% top-1, 92.0% top-3, 0.0% empty, 5.1 ms median, 9.5 ms p95**.
- **iOS Simulator suite (`xcodebuild test` on iPhone 18 Pro, iOS 27.3):** Passed **71/71 tests (85 parameterized runs, 0 failed, 0 skipped, 0 runtime warnings)** covering smart quotes/em dashes, curly-apostrophe contraction autocorrect and word deletion, `.nextWord` and suggestion joiners, held mid-sentence spacing (before letters, quotes, and emoji), password/OTP/ASCII-only opt-outs, `HostText` full-field/selection safety on `--`, chorded Shift mid-sentence and at sentence start, tap-to-cancel auto-cap, smart dictation boundary spacing + exact Undo, Lockdown Mode chip, localized WebKit capture error codes, Duo cover / iPhone SE metrics, and `typingAndRepeatedHostNotifications` XPC read budget. Simulator payload passed `Scripts/audit_ios_app.py`.
- **Live-weight model integration (`./init.sh check-models`):** Passed **9/9 Core ML tests across 3 suites** (`CohereCoreMLIntegrationTests`, `KirinkiCoreMLIntegrationTests`, `KirinkiLongAudioCoreMLIntegrationTests`; `CohereMetalIntegrationTests` skipped because `~/.cache/cohere-metal/nano/weights.bin` is absent on this host, and optional HF archive install test skipped without ZIP).
- **Website & preflight checks:** `PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working` passed **16/16 scenarios with 0 layout shifts** (`shifts: 0, recentShifts: 0`), including landscape safe-area insets on `.container`, hover gating, tactile press, and `--ease-out` motion polish. `Scripts/test_audit_ios_app.py` passed **6/6**; `Scripts/site_targets.test.mjs` passed **2/2**.
- **Independent review (`claude-opus-5-6`):** First-round audit found zero security vulnerabilities and 10 functional/polish defects (`V1`–`V10`), including curly-apostrophe autocorrect bypass, `.nextWord` spacing, unconfirmed em-dash deletion, sensitive/ASCII-only smart punctuation, held-space loss before opening quote/emoji/paste, sentence-start chorded Shift inversion, landscape `.container` safe-area inset, unlocalized `getUserMedia` errors / silent `<0.30 s` failure, worktree folder drift in `project.pbxproj`, and missing `ChordRequiresHeld` in `KeyboardPlane.cfg`. All 10 were fixed with regression tests and verified.
- **Unverified:** Physical iPhone typing/microphone routing/Lockdown Mode/VoiceOver/memory pressure, iOS 26, `CohereMetalIntegrationTests` (weights absent), and live Mac paste in external apps.

# Sussurro 0.15.1 (build 41) · 2026-12-31

Build 41 combines #33 (`f3a641c`), #45 (`0cd48a6`) and #46 (`9ddd425`). Merging the published 0.15.0 (`85d3825`) into the release branch produced `0f64156` with the same tree as `bfa5ce6`. Both PR checks passed on `0f64156`.

The Mac package and the second run of 348 Swift and 69 iOS tests used `bfa5ce6`. The iOS export, model tests and keyboard replays used `ce5523e`. The app sources, tests, word lists and build settings match across these revisions.

- `./init.sh check` passed 348 tests in 54 suites and checked 5,082 states across 15 models.
- The [integrated replay](docs/ios-benchmarks.md#results-after-integration) preserved 210 correct Portuguese words and 221 English words with either language first. Of 128 simulated Portuguese slips with PT first, Space corrected 108, left 20 unchanged and inserted zero wrong words. All five centered names survived. Without coordinates, the engine would replace `fadil` with `fácil`.
- All 500 recorded English swipes returned a word. Top-1 was 84.6%, top-3 was 92.0% and p95 was 28.4 ms.
- The iOS suite passed 69 tests with zero failures or skips. Only the device telemetry benchmark was excluded. The simulator initially stalled while loading from the external drive. Both the replay and the simulator suite finished on the internal SSD with identical inputs. The 48 keyboard attachments cover key layouts, appearance changes, emoji and recording previews.
- All nine Core ML tests and five Metal tests passed. The installer initially skipped without its ZIP. It passed on the second run with the pinned 518,807,947-byte archive.
- On 70 audio chunks the middle memory step was 0 MB. With the fix removed from #45, the two long-audio tests failed as expected and the step was 2.984375 MB. The actor, tests and runner matched the build 41 sources byte for byte.
- Mac 0.15.1 (41) passed strict signature verification. All four exported iOS bundles identified themselves as 1.0 (41) and passed the distribution signature, profile, entitlement and dSYM checks.
- The website passed 608 actions across 16 combinations of width, language and appearance. No layout shifts or errors were recorded.
- Compared the candidate with a direct merge of #45 and #46. Production sources, scripts, word lists and iOS tests match. The only test delta is in `KeyboardIndexFileTests`.
- On `28e3389`, all six package audit fixtures and both site target tests passed. The app, project, website and release notes agree on 0.15.1 (41).
- The mapped index test compares spelling, accent restoration and system suggestions with a fresh index in both language priorities.
- Build 41 replaced 39 in App Review on 2026-12-31. The uploaded file matches the verified export by MD5 and size. The labels in the review notes exist in the 41 sources, the notes read back from App Store Connect match `ios/AppReviewNotes.txt`, and strict validation found zero errors or warnings.

## Dictionary checks on #46 before integration

- Portuguese context restores accents before the keyboard offers an English surname. The tests keep `ele mascara` and `no audio` literal. Centered touches also preserve the name `fadil`. `oque` offers `o que` on tap. Personal vocabulary stays available.
- Both generator runs produced the same Portuguese file (`a22b3bd6…`). It contains 112,407 ranked entries, with 24 additions, 42 removals and 6 capitalization changes. Another 108 entries now carry `?`. The 30,300 English entries are unchanged.
- **Verified locally (iPhone 18 Pro simulator, iOS 27.3):** `./init.sh check` passed **289/289 Swift tests in 45 suites** (`35.247s`), **15 TLA+ models (5,082 distinct states)**, zero `@unchecked Sendable`, zero `SUSSURRO_DIAGNOSTICS`; `ReleaseBlockerRegressionTests` **10/10** on `0.14.0 (38)`; `keyboardVocabularyReplay` passed; `swipes.py` **84.6% top-1 / 92.0% top-3 / 0.0% empty** (`6.5 ms` med / `11.7 ms` p95); `replay.py` normal/old/typed **100.0% correct** on all 4 rows (`pt/pt no accent` `63.3% → 73.3%` normal / `76.7%` old / `73.3%` typed; `pt/pt typed first letter` `80.5% → 93.0%`; `pt/pt slip` wrong `5 → 3` normal, `0` typed); `--taps` `0/5` dead-center rewrites; `--accents` **pt 15,682 restored / 25 wrong**, **en 15,341 restored / 37 wrong**; UIKit `SussurroIOSTests` **62/62 passed** (`74` dynamic runs, incl. `portugueseAccentedTapsAndContextInUIKit` via real key-plane touches); `audit_ios_app.py` passed; `test_audit_ios_app.py` 6/6; `site_targets.test.mjs` 2/2; `cccc 1.8.0 --no-cache --min 0` 0 parse errors across 290 functions.
- **Unverified:** physical iPhone typing, latency, memory, microphone routing, iOS 26 and live Mac paste.

# Sussurro 0.15.0 (build 40) · 2026-12-30

Twelve performance changes (#32 and #34 to #44), each measured before and after. The App Store submission stays at 1.0 (39), from #33.

- Each change passed the Swift and iOS suites on its own branch. The results for the combined tree are in the release pull request.
- Not verified on a physical iPhone: launch time and memory with the saved word index, whether the keyboard can write that file without Full Access, Stop to text in a warm session, a real Tailscale network and system 26.
- Playback highlighting halves processor time and costs about 90 MB in an open transcript.
- `keyboardWebKitDeliversOnlyCurrentAudiblePCM` failed once in CI because its page needed more than 10 seconds to load. The same commit passed on a second run.

# Sussurro 0.14.1 (build 39) · 2026-12-30

## Mobile polish

Keep dictation, corrections and keyboard drafts predictable in narrow fields, with separate acceptance checks for each interaction. Work starts at `c941fb0`. The App Store version stays at 1.0. Recognition, language ranking, network routes and learning policy stay unchanged.

Each check below depends on the previous one. Run the existing Swift, UIKit, website and archive checks before replacing the submission.

1. Stress inputs. Keep duplicate vocabulary visible. Allow an explicit rule for a saved spelling. End prompt ownership on a field change. Check both languages at 320 pt.
2. Check layout stability while controls appear and disappear. Compare loading, editing and recording states.
3. Verify touch, focus, safe areas and accessibility on narrow and wide keyboards.
4. Verify interrupted animations and Reduce Motion.
5. Review the final controls, their feedback and their labels in Portuguese and English.

The original Full Access instruction needed at least 256 pt at its smallest scale. Less than 70 pt remained beside the action and dismiss buttons at 320 pt. The short label needs at most 114 pt at full size, with the setup path retained for VoiceOver. These are font measurements before UIKit validation.

[Run 52701240002](https://github.com/mneves75/sussurro/actions/runs/52701240002) passed 287 Swift tests. Two of 64 simulator cases failed. When the Full Access hint became Paste, the action lost its spoken label at all three widths in both languages. The strip now assigns the new localized label on every reuse. The prompt and saved spelling checks passed.

WebContent took 19.03 seconds to launch on that runner. The capture test requires the actual keyboard page in ten seconds and two valid audio chunks in eight seconds.

[Run 52703015580](https://github.com/mneves75/sussurro/actions/runs/52703015580) passed the Swift job. With a manual simulator boot and Safari launch, both iOS attempts reached the 20-minute job limit. GitHub retained no iOS log, so the step alone cannot identify the stalled command. Xcode now manages startup. Separate build and test steps use the same device and DerivedData. The checks still reject an empty run and inspect the signed keyboard.

[Run 52711152356](https://github.com/mneves75/sussurro/actions/runs/52711152356) on `eb7a1e3` passed 287 Swift tests, 64 simulator tests and 15 formal models with 5,082 distinct states. Both failed cases passed, including the localized Paste checks and the actual WebKit page. The embedded keyboard passed its signature and resource audit.

The test review kept the three new cases. Import counts alone would miss a blocked replacement for a saved spelling. A pasted label can disappear even when its container is visible. Leaving the keyboard can keep a draft alive even when an ordinary field switch works. The production routines exercised by these cases scored 8 to 16 in `cccc`.

The first build 39 archive at `542093a` and the CI revision `eb7a1e3` had identical app, extension, site and package inputs. The test iPhone reported version 1.0 (39) and refused launch while locked.

After the first archive, the iOS 27.3 settings resources confirmed “Permitir Acesso Total” on iPhone and iPad. The practice field, keyboard and setup now use that label. The existing prompt check also covers a key pressed after a field becomes secure and a submission after a field switch, both before the app reports the change.

[Run 52714951921](https://github.com/mneves75/sussurro/actions/runs/52714951921) on `977a9d0` passed 287 Swift tests, 64 iOS tests and all 15 formal models. On the local simulator all 37 keyboard controller tests passed with no skips. The 21 emoji and voice preview screenshots matched the earlier images pixel for pixel. The permission shortcut was checked separately by its labels, hit regions and compiled strings.

The revised archive and distribution export are both 1.0 (39). The package check accepted the export with the store version and rejected it with the source version. A development archive also passes the store version check. A separate check confirmed Apple Distribution signatures, store profiles and matching debug symbols for all four exported bundles. The model files matched the staged copies. Once the test phone was unlocked, a background launch succeeded. Two process checks matched the new installation path. Physical microphone routing, VoiceOver, memory pressure and live Apple Intelligence cancellation remain unverified.

The key that detects a stale prompt is discarded. Forwarding it could send private text to the next recipient. The next key after dismissal reaches the field. Settings allows accented variants while import prompts for a spelling decision. A Swift replay confirmed that deleting a phrase preserves the surrounding spaces. A literal space is a separate replacement. Neither rule changed the protected URL or a longer word.

The iPhone waveform and the Mac menu and History windows share the Reduce Motion change. They keep bar heights fixed and vary opacity with the input level. The Mac visual behavior was checked in source.

On the Mac, `./init.sh check` passed all 287 tests in 45 suites, including vocabulary replay. All 15 formal models passed with 5,082 distinct states. Four Core ML tests exercised live models. The optional archive installer case skipped because its ZIP was unavailable. A separate run using the external model cache passed all five Cohere Metal tests.

The signed Mac app reported 0.14.1 (39) at `977a9d0`. The strict signature check passed. The app used Developer ID and the hardened runtime, included the Metal bundle and had microphone access with debugging disabled.

Chrome ran both languages and themes at 375, 390, 768 and 1440 px. The desktop cases timed out during Chrome startup or navigation on both external drives. With profiles on the internal SSD, all four desktop cases passed in sequence with the original 12-second deadlines. Across 16 scenarios, 608 actions and 160 gesture checks completed without a browser error or a layout shift, including shifts after input. The replay also checked cancellation when the control leaves the viewport.

[Run 52761253469](https://github.com/mneves75/sussurro/actions/runs/52761253469) on `780080f` confirmed 287 Swift tests, 64 simulator tests, all 15 formal models and the embedded keyboard audit. The only changes since the signed source at `977a9d0` are documentation and verification records.

# Sussurro 0.14.0 (build 38) · 2026-12-29

[Plan 011](plans/011-implementation.md) covers reviewable learning, a saved-dictation offer tied to a field, improved Mac focus and audio recovery, and developer-only local text preview. The current ranking stays in place. The measured first-choice gains were 1.20 points in Portuguese and 0.93 in English against a three-point goal.

The pre-release tree `58639aa` passed 288 Swift and 61 simulator tests, 15 formal models (5,082 states), four live Core ML tests and 16 website scenarios. The optional archive and Cohere Metal fixtures were unavailable. The simulator cannot settle hardware microphone routing, VoiceOver or extension memory pressure.

Build 38 restores the two-minute local expiry on explicit generated-reply copies and adds a separate signed-bundle check for App Store 1.0. The simulator still checks source version 0.14.0. Both require build 38. Six artifact tests and two site-link tests passed. The test review removed `earlyDrainCanMissALateFinalSoundAfterAPause` because its locally constructed policy and fixed constants could not detect a production change. The real microphone lifecycle and interruption checks remain.

# Sussurro 0.13.0 (build 35) · 2026-12-28

Spatial touch decoding on Space/pause, private two-tier rejection learning, and indexed word lookup speedups. App Store review keeps `1.0 (34)` in queue; build 35 targets TestFlight (`1.0 (35)` in internal group `Sussurro Interno`) and macOS (`0.13.0 (35)`), each deployed only if its own independent security gate verdict passes on the final tree.

- `verify-exact` differential checks matched brute-force `scan` on 23,663/23,663 cases (`errTotal=0`).
- `./init.sh check` passed 262 tests in 37 suites on `f44612f`, 15 TLA+ `everystate` models and concurrency/static checks.
- UIKit `SussurroIOSTests` on iPhone 18 Pro simulator (iOS 27.3, CI filter) passed all 46 tests locally on `f44612f`. Two CI runs timed out on vocabulary recovery. The test now checks the memory probe and the refreshed suggestion separately.
- Holdout modern/old `right` and `wrong` auto-replacement outcomes and `--accents` counts (15,652 / 25 pt, 15,337 / 38 en) matched baseline on every row; letters-saved rose slightly on three rows once replay's system `completions` bridge was enabled. Noisy Gaussian tap replay cut wrong touch auto-rewrites from 5.2% to 1.1% (pt) and 4.4% to 0.5% (en).
- Engine thread CPU per key averaged ~13 µs in the six-pair benchmark before the final fixes (median paired ratios ~43.7× mean, ~43.1× p50, ~49.1× p95 on a shared Mac; quiet pairs >50× mean). Simulator median per-key time with `UITextChecker` fell from 0.50–0.69 ms to 0.04–0.06 ms.
- Not verified: physical iPhone finger input, physical keyboard extension memory headroom with the ~25 MB index, physical keyboard microphone and iOS 26. Existing web-field limitations remain.

# Sussurro 0.12.3 (build 34) · 2026-12-27

App Store candidate 1.0 (34) uses the same runtime as 33. All 241 Swift tests, 15 state models and 43 iOS simulator tests passed. The site passed 16 scenarios. Physical typing and iOS 26 remain unverified. The web limits below still apply.

# Sussurro 0.12.2 (build 33) · 2026-12-26

A correction changes only the letters that differ. That keeps fast typing in order on slow web pages and keeps the word in a full field with a script limit.

- `fullWebFieldsKeepTheWord` failed before the fix and passes after it. All 42 iOS tests pass in an iPhone 18 Pro simulator with iOS 27.3.
- `./init.sh check` passed 241 tests in 34 suites and 15 models with 5,042 distinct states.
- In the simulator, the keyboard itself wrote 40 of 40 words correctly into a page that needs 50 ms per change, at one key every 90 ms. Build 32 scrambled them. See the [measurement](docs/ios-benchmarks.md#corrections-in-web-pages-build-33).
- Still open: in a full web field with a script limit, the letters that a correction changes can go missing, and Backspace right after it can delete letters in front of the word. A page that needs 80 ms per change still scrambles a key every 90 ms.
- Not verified: a finger on a physical iPhone, including undo by Backspace in an ordinary field, swipes that people drew in Portuguese, and iOS 26.

# Sussurro 0.12.1 (build 32) · 2026-12-25

Brings the keyboard work of build 31 to `main` and lets a swipe be cancelled. The decoder and the word lists are the ones of build 31.

- `aSwipeLiftedFarOffTheKeysWritesNothing` failed on CI before the fix and passes after it. The replay of 500 recorded swipes is unchanged: 84.6% first, 92.0% among three, 0.0% empty.
- `./init.sh check` passed 241 tests in 34 suites and 15 models with 5,042 distinct states. CI passed 41 iOS tests on commit `bb65c1c`, including the lift far off the keys that failed before the fix.
- Still open: a script-capped web field that is full can drop the word that Space corrects. Marcus accepted this for internal TestFlight until December 29, 2026.
- Not verified: a finger on a physical iPhone, swipes that people drew in Portuguese, and iOS 26.

# Sussurro 0.12.0 (build 31) · 2026-12-24

Swiping finds “Flamengo”, “você” and most other words, the Portuguese list is 3.7 times as long, and a key answers before the keyboard does anything else. Numbers, method and limits are in the [iOS report](docs/ios-benchmarks.md#swipes-and-typing-in-build-31).

- On recorded swipes that no weight was fitted on, the right word is inserted for 82.2% of 7,124 How We Swipe strokes (52.4% in 0.11.0) and for 88.7% of 7,340 FUTO strokes (60.8%). None comes back empty (22.6% and 12.8%). Both sets are in English. The Portuguese strokes are drawn.
- The Portuguese list grew from 30,644 to 112,425 words. Of 1,020 everyday words written down before looking at any list, 0.11.0 lacked 194 and this version lacks none. In sentences that nobody had read, 0.90% of the words are missing (3.33%).
- On 400 unread sentences per language, the strip saves 37.9% of the letters in Portuguese (36.7%) and 41.2% in English (41.2%). Slips that became another wrong word fell from 183 to 171 of 5,686 and from 190 to 181 of 4,725. One correct word changed in each language, as before.
- Typing whole classes of words found errors that averages hide: diminutives, feminine forms and rare names became their neighbors. With the iOS dictionaries none of 92,869 ordinary Portuguese words changes now.
- Real touches on the installed keyboard lost “obrigado”. iOS had delivered the whole stroke in one slow frame, and the keyboard only looked at the last point. A UIKit test failed before the fix and passes now. The next run got all 40 everyday words right, after repeating 20 strokes that the busy simulator had cut or joined.
- A review by another model found text loss in apps that confirm edits late, vulgar relatives of hidden words and a swipe limit that was too high in landscape. All are fixed.
- `./init.sh check` passed 240 tests in 34 suites and 15 models with 5,042 distinct states. Both iOS suites passed, 39 tests in total, on an iPhone 18 Pro simulator, and the keyboard images were inspected. The site replay had no layout shifts in 16 scenarios.
- Not verified: a finger on a physical iPhone, which includes latency, 120 Hz and memory. iOS 26 was not tested. Phonetic misspellings such as “geito” can still become another word.

# Sussurro 0.11.0 (build 30) · 2026-12-23

The iOS keyboard has a new Portuguese and English dictionary. In TestFlight 1.0 (29) the 804 bundled completions only filled slots that iOS left empty, and autocorrect could change correct words such as “friday”, “joão” and “iphone”. Two ranked lists of about 30,000 words each now supply the strip and the corrections, and iOS judges them. Numbers, method and limits are in the [iOS report](docs/ios-benchmarks.md#0110-build-30-keyboard-dictionary).

- On 800 unseen sentences per language, tapping the strip saves 36.7% of the letters in Portuguese (27.0% before) and 40.5% in English (28.2%). With the other language first it saves 35.7% (9.2%) and 40.0% (12.5%).
- In the paired benchmark at `290ddab`, slips that turned into another wrong word fell from 19.6% to 5.9% in Portuguese and from 12.3% to 5.0% in English. Correct words changed: 4 of 4,773 and 4 of 5,517. No missing accent became another word.
- Reading errors from two earlier sets of 800 sentences found that verbs missing from the lists, such as “decidirao”, always became their past tense. Typing whole classes of words then found 28 listed words such as “ceus” that became a commoner neighbor. After the fixes 242 of 243 such verbs are right and 6 of 4,236 listed words change.
- `./init.sh check` passed 237 tests in 34 suites and 15 models with 5,042 distinct states. Nine of the ten live model tests passed. The five Cohere Metal ones used the full-precision weights through `COHERE_METAL_DIR`. The archive installer test skipped because it needs a downloaded archive.
- The full iOS suite passed 31 tests with none skipped on an iPhone 18 Pro simulator, and the keyboard images were inspected. The site replay had no layout shifts in 16 scenarios.
- Release review found that the keyboard could learn with autocorrect off and commit edits without an undo target. The UIKit controller replay reproduced both using isolated defaults. Recovery, hidden terms, relative paths and punctuation in rule outputs are covered by the Swift replay.
- Not verified: typing, memory and the state of the iOS dictionaries on a physical iPhone. Swipe decoding is unchanged and still needs [plan 004](plans/004-keyboard-decoding-v2.md).

# Offline bilingual typing · TestFlight 1.0 (29) · 2026-12-22

The iOS 1.0 beta adds 804 offline completions. Regenerating the swipe dictionaries preserved every existing bucket prefix and added 84 missing terms. The expanded Swift dictionary checks produced 68 failed assertions before the changes and zero after. Use [the bilingual keyboard replay](AGENTS.md#keyboard-dictionary) for priority, accent and literal-word checks. Physical typing and swipe accuracy need a phone.

The [beta replay](docs/ios-benchmarks.md#offline-bilingual-typing--testflight-10-29) passed 30 iOS tests. The first Swift run returned a malformed HTTP response in the Companion watchdog test during two simultaneous builds. The isolated check passed and a complete repeat after compilation passed 222 tests and all 15 models.

# Sussurro 0.10.0 (build 29) · 2026-12-22

Companion now verifies the Mac’s certificate over TLS 1.3. Update both apps and pair again. This release also fixes spoken number corrections in English and checks the shipping controllers against their state machines. Measurements are in the [iOS and engine report](docs/ios-benchmarks.md).

- Only the newest unused pairing code works. Choosing local processing cancels a pending pairing. The loopback API stays separate when either service restarts.
- Recovery keeps the source until the clip is saved. The simulator test passed with an isolated inbox and failed at the expected assertion when oversized copies were deliberately kept.
- At `b1f71dd`, 231 tests passed in 34 suites and 15 models covered 5,042 states. All ten live integration checks passed, including Kirinki, Cohere Metal, Cohere Core ML and archive installation. The iOS run on `8df20d3` passed 32 tests across three suites with the speech-weight benchmark excluded. The physical microphone and memory pressure remain unverified.
- Review reproduced a lost interval, a partial name, a rejected time correction, a missing clip reference after keyboard termination, stale clip publication after deletion and a missed concurrent pairing transition. The regression cases pass. The simulator job now covers the host and recovery. Removed a mock-only launch call check (cognitive complexity 2). The live router test measures the first encoder pass.
- The final browser replay recorded no layout shifts in 16 scenarios, including recent input.
- Edit-14M applied 40 of the 48 fixture corrections and left eight intact. The merged fixtures caught a positive sign being dropped and a real model check exposed a Mac GPU reported as the Neural Engine. Both now pass.
- The Mac retries failed preparation. Its first encoder pass measured 47.17 ms with launch preparation and 419.87 ms without it. This comparison excludes the preparation itself. A hook that exits with unread input no longer replaces the original text.
- Unpairing a Mac keeps the routing choice, so pairing again works. The pairing controller now has its own model and trace check.
- The capture handoff model follows the shipped storage instead of a test-only copy.
- The 306 B reply size reported for 0.9.0 came from a sample of repeated words. For 208 words of ordinary text it is 2,175 B.

# Sussurro 0.9.3 (build 27) · 2026-12-22

Makes the Mac pairing choice clear before iOS version `1.0` goes back to App Review.

- Build 26 was signed and uploaded but never submitted. On iOS 26 its pairing dialog hid the cancel button. An alert now shows **Cancel** and **Allow & Confirm**. On the simulator both appeared in pt-BR and en-US, Cancel left the app unpaired, and Cancel stayed reachable at the largest text size.
- An independent review found that unpairing did not stop a pairing in progress. The request could still send the device name and pairing code. Two new test cases failed before the fix and pass now.
- `./init.sh check` passed 214 tests and 14 models with 4,579 distinct states. The five tests with the real Cohere model passed. Three more skipped because the Core ML and Kirinki archives are absent on this host. The iOS suite passed 30 tests on an iPhone 18 Pro simulator.
- The site replay covered 16 scenarios with no layout shifts.
- Known limit: the Companion still uses unencrypted HTTP on the local network. The alert and [SECURITY.md](SECURITY.md) say so.
- Not verified: a physical iPhone, or pairing build 27 with a real Mac.

# Sussurro 0.9.2 (build 26) · 2026-12-22

Resolves Apple App Store Review Guidelines 5.1.1(i) & 5.1.2(i) on top of `v0.9.1` (`ff27d13`), including optional **Kirinki-110M** disclosures, in-app Privacy Policy links, `PrivacyInfo.xcprivacy` `FileTimestamp` (`C617.1`), versioned Mac Companion consent, `CompanionSessionController` + `configEpoch` + `NWConnection.forceCancel()` (including `SRBR` responses), atomic `SecItemUpdate` Keychain writes, cross-process-safe `LearnedWordsStore.reload(prunePersisted:)`, and `cccc`/`mneves-prune-tests` cleanup.

# Sussurro 0.9.1 (build 25) · 2026-12-22

Updates `cohere-metal` to `6a63cfa`, moves the Swift gate to Swift Build, speeds up CI and cuts demo-film bytes. Plan and triage: [plan 006](plans/006-deps-ci-bytes-0.9.1.md).

- `./init.sh check` passed 207/207 tests in 1.222 s. Everystate 0.4.13 checked 14 models and 4,579 distinct states, and all conformance tests passed. Real-weight `CohereMetalIntegrationTests` passed 5/5. The Core ML and Kirinki archive tests skipped because the archives are absent on this host.
- In Chrome the page fetched 59.0% fewer bytes after input with AV1 films (VMAF 96.0–96.9). The H.264 fallbacks are 20.1% smaller. All 16 replay scenarios had zero layout shifts. Initial wire bytes rose 1.1%.
- On the runner, the Swift job took 51–52 s with a warm cache instead of 2 min 34 s. The iOS build hit 22 of 23 compile-cache tasks and built in about 49 s instead of about 6 minutes. Prose-only changes skip both jobs.
- Release-mode numbers are already small: the SRB2 round-trip test takes 28 ms, a fuzzy vocabulary pass 1.7 ms and a glide decode 18 µs. The 1.2 s test in the debug suite is build-mode cost, so the codecs were left alone.
- Not met or not verified: 100× speed and halving the source (no proven dead code was found), iOS Simulator tests on this host (no simulator runtime; CI runs the UIKit keyboard suite), Safari and Firefox AV1 playback, physical devices, and an App Store or TestFlight upload (this host has no signing identity and no App Store Connect key).
- The release gate's first round blocked: `package_app.sh release` still expected the old cohere-metal pin. The guard is fixed and a test pins all three files together. The ad-hoc release package now builds, signs and verifies. Compact NF3/NF4 bundles no longer offer beam search, which the new cohere-metal rejects. The AV1 fallback now keeps a paused film paused and drops a saved position when the viewer switches films. Chrome confirmed both. The upstream bounds-checking and tooling notes are recorded in the CHANGELOG as accepted risks.
- One CI run failed three `TextInjector` auto-submit tests on a cold runner. The rerun and every later run passed. The cause is unconfirmed.

# Sussurro 0.9.0 (build 24) · 2026-12-19

Integrates optional strictly English-only `FeanorLabs/Kirinki-110M` + `Kirinki-Edit-14M` + `OfflineITNFormatter` (`74.15 MB` ZIP, SHA-256 verified), updates `cohere-metal` to `3ff826a` and `everystate` to `0.4.13`, adds shared `VerifiedArchiveInstaller`, `SRBR` delta-centisecond binary Companion responses (the −95.0% reported here came from repeated words; see 0.10.0), splits `KeyboardEmojiController` + `KeyboardDictationEngine` out of `KeyboardViewController`, expands formal verification to 14 TLA+ specs (`4,579` distinct states, `1,442` trace observations), splits CI into parallel `swift-core` and `ios-keyboard` jobs, and cuts landing-page median LCP `1,282 -> 1,014 ms` with 0 layout shifts (`5,481,100 B` dead assets removed). `./init.sh check` passed 205/205 tests in `0.995 s`; `./init.sh check-models` passed 3/3 Core ML integration tests in `1.775 s` (Kirinki load `85.2 ms`, warm `57.8 ms` / `89.8× RT`, steady-state Edit `1.01–2.37 ms` vs Cohere Core ML `151.4 ms` / `34.3× RT`); `SussurroIOS` passed 31/31 Simulator tests in `6.641 s`. Deploy gate: **PASS** (independent `gpt-6.3-astra` Round-3b acceptance on `b5b5208`). Remaining unverified: physical iPhone Jetsam/audio/typing run for Kirinki and `CohereMetalIntegrationTests` (Metal weights absent at `~/.cache/cohere-metal/nano`). Open PR #16 (`fix/app-review-5-1-privacy`) left untouched.

## Sussurro 0.8.2 (build 23) · 2026-12-16

[Keyboard follow-up](plans/005-keyboard-reopen.md) covers stale controls, delayed vocabulary and ambiguous Portuguese words. The [iOS replay](docs/ios-benchmarks.md) passed 31 tests with 39 images. SwiftPM discovered 198 tests in 33 suites. 197 passed, including real Metal and Core ML inference. The optional archive-install test skipped because the archive was absent. Everystate checked 11 models and 2,184 states. All 1,050 trace observations matched. The [site replay](docs/web-benchmarks.md) had zero shifts in 16 scenarios. Real typing, audio routing and memory pressure on hardware remain separate checks.

## Sussurro 0.8.1 (build 22) · 2026-12-16

Keyboard layout and typed corrections now share the [documented bilingual lookup](docs/ios-architecture.md#bilingual-typing). The [iOS results](docs/ios-benchmarks.md) cover whole emoji rows, category selection, both dictionary priorities and a simulated loss of system spelling. The [web replay](docs/web-benchmarks.md) covers both languages. Physical typing and microphone behavior remain unmeasured.

## Sussurro 0.8.0 (build 21) · 2026-12-14

Native baseline ce8cdc3. The web baseline moved to 3e1cdfa when the two localized demos shipped. The [CI update](https://github.com/mneves75/sussurro/pull/14) is included in the [integrated change](https://github.com/mneves75/sussurro/pull/15). Source version 0.8.0 does not imply a new App Store or TestFlight build.

- Swift 6.4.4 passed 197 tests across 33 suites with both real model backends and the verified Core ML archive enabled. The iPhone 18 Pro Simulator passed 27 tests and produced 15 keyboard attachments. Developer ID signing and strict bundle verification passed for the Mac package. The simulator bundle also verified.
- Everystate 0.4.12 checked 11 models and 2,184 distinct states. All 1,050 trace observations matched. Clearing a pending scan on Finish failed the temporal check. See the [state and regression map](docs/ios-benchmarks.md).
- In paired local runs the full native median went from 10.26 to 8.33 seconds. The warm fast gate went from 2.55 to 3.16 seconds. A cached GitHub verification job took 44 seconds after queueing. The initial cold jobs took 144 and 128 seconds. All quick-run counts exclude the real Metal suite and skip the optional archive when it is absent.
- The [page replay](docs/web-benchmarks.md) covered four widths, two languages and both themes. Thirty layout shifts became zero, including 26 flagged as recent input. Four localized videos shrank 55.35% together. Cold response bytes fell 0.62%.
- The measured production subset covers Swift in Sources and ios excluding iOS tests, plus the landing HTML, JavaScript and CSS. It fell from 35,770 to 35,727 lines. New verification code increased the repository total. Global 100× speed and 50% source reduction remain unmet.
- Physical-device capture, thermal and power behavior, a complete proof of every implicit invariant and generated tests for every historical defect remain unverified. The report distinguishes modeled logic, example tests and device checks.

---


# Sussurro 0.7.0 (Build 20) — Core ML v2 ANE Runtime & Hardening (2026-12-14)

Release `0.7.0 (20)` (iOS TestFlight / App Store `1.0 (20)`) integrates the Whisper Notes Core ML v2 runtime (`WhisperNotesHQ/cohere-transcribe-2-nano-coreml`, Apache 2.0) alongside `CohereMetal` via `SussurroEngineRouter`, adds lazy `NanoCTC.bf16` + `NanoBoundary` 10 ms word timestamps, hardens installer/runtime security across two `gpt-6.3-astra` review rounds and two `claude-opus-5-5` security-gate rounds, and updates documentation/benchmarks.

Verified gates for `0.7.0 (20)`:
- **`./init.sh check`:** `0` `@unchecked Sendable` (`Sources/`, `ios/`), `0` `SUSDIAG` leakage, **10/10** `Specs/*.tla` (`2,168` distinct states) pass `everystate` in parallel, and **180/180** tests in 30 suites pass (including real-weight `CohereCoreMLIntegrationTests` with `ANE ratio=1.000`, `pt_br` `145.6 ms` / 13 words, `en_us` `160.9 ms` / 12 words, `code_switch` `171.3 ms` / 16 words).
- **HF Core ML ZIP & Atomic Upgrade:** `./Scripts/fetch_cohere_coreml.sh` verified fresh `518,807,947 B` download (`SHA-256 978146f4...`), 4-package `.mlmodelc` compilation, `renamex_np(RENAME_SWAP)` in-place upgrade, `chmod 000` / non-bundle rejection, and `CohereCoreMLInstaller` real ZIP install (`2.697s`).
- **`SussurroIOS` Simulator (`iPhone 18 Pro`):** **24/24** tests in 2 suites passed.
- **Security Gate & Cross-Model Reviews:** `gpt-6.3-astra` (`high`, 2 rounds) and `claude-opus-5-5` (`high`, security gate) findings resolved (pinned HTTPS mirror enforcement, pre-staging archive size caps, read-only override directory, atomic `replaceItemAt` / `renamex_np`, per-op `OperationLock` + `isRemovingCoreML` entry guards, and graceful timing degradation).

# Sussurro 0.6.0 (Build 19) — Potato 2 Overhaul & Hardening (2026-12-14)

Release candidate `0.6.0 (19)` (iOS TestFlight `1.0 (19)`) completes dependency upgrades, wire-byte reduction, CI/test acceleration, three additional TLA+ state machines, web CLS elimination, and resolves all four open security-gate items from Build 18 below.

Resolved Build 18 security & hardening items:
- `handleIncomingURL` (`ios/SussurroIOS/SussurroIOSApp.swift:940-952`): `selectedLanguage` now updates only after `consumeRecordingHandoff(jobID:)` verifies the job.
- `CloudKitSyncEngine.swift:248-273`: `hasICloudContainerEntitlement()` verifies iCloud container entitlement (`SecTaskCopyValueForEntitlement` on macOS, `ubiquityIdentityToken` on iOS) before touching `CKContainer.default()`.
- `ios/project.yml:60-62` & `ios/SussurroIOS/Info.plist:43-48`: declares `NSLocalNetworkUsageDescription` and `NSBonjourServices: [_sussurro._tcp]`.
- `Sources/SussurroCore/Storage/HistoryStore.swift:317-334`: applies `.completeFileProtectionUntilFirstUserAuthentication` on iOS history/sidecar writes alongside `0o600`.
- `.github/workflows/ci.yml:52-55` & `init.sh:16`: enforce CI & release rejection if `SUSSURRO_DIAGNOSTICS` / `SUSDIAG` appears in build configs or release binaries. (Remaining informational item: `ContainingAppOpener` still uses Objective-C runtime `openURL` responder traversal when no App Group extension shortcut exists.)

Verified gates for `0.6.0 (19)`:
- `./init.sh check`: `0` `@unchecked Sendable` (`Sources/`, `ios/`), `0` `SUSDIAG` leakage, **10/10** `Specs/*.tla` (`2,168` distinct states) pass `everystate 0.4.11` in parallel, and **168/168** tests in 28 suites pass in **`1.492s`** (including `everystate conform` on all 10 machines, `SRB2` LZFSE truncation/bomb-cap tests, and `FuzzyVocabularyMatcher` brute-force oracle checks at **`373.90 ms`**, `~123x` vs `45,944 ms` baseline).
- `CohereMetalIntegrationTests`: **5/5** tests passed in `3.540s` offline against exported `cohere-transcribe-2.0-nano` FP16 (`08e47d6`).
- `SussurroIOS` Simulator (`iPhone 18 Pro`): **24/24** tests in 2 suites passed in `6.597s`; `same-input` (light/dark/restored) and 12 `key-plane` PNGs visually verified.
- Web (`docs/`): **0** CLS shifts and **`36,232 B`** cold wire bytes (`4` requests; `-71.3%` desktop / `-50.8%` mobile) across all 8 slow-3G cache-disabled Chrome runs + `320..1440px` (`styles.css` `2,051 -> 586` LOC, inline `<script>` removed via `@media (scripting: enabled)`).

## Historical iOS 1.0 (18) notes

Build 18 is the first App Store candidate since build 16 was withdrawn. Typing, swipe and correction are unchanged from build 17, including the swipe loss below. It adds diagnostics that only developer builds compile. The device session in plan 004 Phase 0 is still pending.

The release security gate found that iCloud sync crashed the iOS app. The app has no iCloud entitlement, and `CKContainer.default()` raises `CKException` without one. A saved setting crashed every later launch. Build 18 removes the option from iOS and ignores a saved value. `launchWithSavedICloudSettingNeverStartsCloudKit` failed with that crash before the fix. Sync on iOS needs the iCloud capability and a CloudKit container first.

Open items from that gate:
- `handleIncomingURL` applies the `lang` of a keyboard URL before the handoff check refuses the URL. Apply it only after the check passes.
- No entitlements file in the repository declares iCloud, yet the Mac coordinator calls the same `CKContainer.default()` path. Check the Mac app before relying on its sync.
- Mac discovery on iOS has no `NSLocalNetworkUsageDescription` or `NSBonjourServices`.
- History and WAL files use the default file protection.
- `ContainingAppOpener` reaches `openURL` through the Objective-C runtime.
- CI does not yet check release binaries for `SUSDIAG` strings.

# Keyboard status after build 17

On 2026-12-13, Marcus tested build 17 on an iPhone 18 Pro Max in Notes, Messages, Instagram and Slack. The swipe trail appeared but no word was inserted. Autocorrect also missed accents and neighbouring-key typos, changed words it should leave alone, and mishandled contractions.

A replay of real English gestures puts silent swipe loss at 16–24%. The device cause is still unconfirmed. [Plan 004](plans/004-keyboard-decoding-v2.md) starts with a counter-instrumented session on the device. Build 16 was withdrawn from App Store review. Build 17 was only in internal TestFlight.

# Sussurro 0.5.3

Build 12 packages contextual keyboard corrections for both language priorities. The local preview used build 11. See [the regression cases and timing limits](docs/ios-benchmarks.md#053-contextual-autocorrection). Typing in the original third-party field remains unverified.

## Historical 0.5.2 keyboard checks

Build 10 fixes keyboard appearance changes while a field stays focused. The iPhone 18 Pro simulator passed the 14-test suite. Both the key plane and the suggestion strip returned to their original images after switching from light to dark and back. The Swift suite passed 162 tests and Everystate accepted all seven models and traces. [Verification details](docs/ios-benchmarks.md) distinguish the simulated surfaces from the physical host keyboard.

## Historical 0.5.1 keyboard checks

Build 9 builds on `7c47639` to preserve bilingual swipe typing. The Swift suite passed 162 tests across 29 suites. The iPhone 18 Pro simulator passed 13 tests, including synthetic WebKit audio, two-tap Caps Lock and 12 keyboard render attachments across six geometries. Everystate 0.4.10 accepted seven models and seven traces. The keyboard plane replay had 501 observations. Signed Release builds for macOS and iOS passed strict signature checks locally.

See [keyboard results](docs/ios-benchmarks.md) and [web transfer and layout results](docs/web-benchmarks.md). CI caches now refresh with the release version. Local reuse varied from 2.95 to 3.34 seconds wall time on a 153-test subset, versus 16.78 seconds to rebuild changed sources. The test execution itself stayed near 1.3 seconds. The [PR 7 verification job](https://github.com/mneves75/sussurro/actions/runs/48992168244/job/150689002931) completed in 114 seconds on the first run. Physical sound, haptics, microphone routing and memory pressure require separate checks.

## Historical 0.5.0 keyboard checks

- Fetched and fast-forwarded against origin/main at 841441f. Installed and launched the 0.4.1 (7) baseline on macOS and iMarcus.
- Chose bilingual by default. Both system dictionaries validate every ordinary word. The primary language orders results. Glide is optional and independent of autocorrection and Apple Intelligence.
- The public iOS spelling API supplies guesses, not a gesture recognizer. Match finger paths locally against key centers and separate, attributed frequency data. No text or gestures go to a service.
- Red-green seams measured with cccc before writing behavioral checks. KeyboardAutocorrectEngine.suggestions (34) protects legitimate mixed-language words and corrects typos. KeyboardGlideDecoder.suggestions (9) ranks sampled paths with noise, accents and repeated letters. These checks do not exercise hardware or live iOS dictionaries.
- Independent improve reviews found ambiguous contractions, stale suggestions and competing pending taps. See plans/README.md.

## 1. /break-ui

Simulator-only fixture toggles covered 0, 1, 3, 4 and 200 records (the storage cap), pt-BR, a long filename, an email address and a blank formatted transcript. At 320 points with accessibility text, the detail was blank even though History showed the original. Details, copy and subtitle/text export now fall back to the original. Empty sources lose the orphan separator and format choices use short labels. Rechecked the same record visually.

A separate optimized run sampled 45 bilingual traces against both full indexes. The initial run matched 44 first choices. A failing case for olá showed rounding noise overriding dictionary order. Stable score bins restored 45 of 45 for this synthetic set.

## 2. /fix-layout-shift

Home → status → language and mode controls. Simulator video at 320 points showed the controls and latest transcript moving down when a delayed status wrapped. Reserved a two-line minimum with Dynamic Type, letting longer messages expand. Repeated the capture and checked the settled frame against the one-line frame. This is a native SwiftUI check, without browser CLS scoring.

## 3. /mobile-native

Expanded timed word controls to 44-point hit regions. On the homepage, give touch controls room and press feedback, keep text selectable, preserve zoom, and scope hover to supported pointers. The hold-to-talk demo still owns its gesture.

## 4. /review-animations

Removed the repeated cross-dissolve when entering and leaving the keyboard trackpad. Capped the live refinement rim at 30 fps and kept the Reduce Motion behavior. Removed the homepage blur entrance and the 600 ms text highlight transition. Shortened panel exit and progress feedback.

## 5. /emil-design-eng

The real keyboard practice prompt was truncated at normal size. Shortened it and moved the globe and swipe instructions into a wrapping footer. Removed the temporary simulator fixture from the app.

iPhone 18 Pro simulator, installed keyboard without Full Access, ordinary practice field. A straight T→O swipe offered multiple interpretations. Choosing To, swiping twice, then tapping Delete yielded “To tio”. Tapping nao, ill, dont and Space in sequence yielded “não ill don't”. The field retained both languages without switching.

## Review and pruning

The spec and standards reviews identified lost drags in restricted fields, diagonal tap corrections on a floating iPad, an extra deletion on a short Backspace swipe, touch cancellation on field changes and lost subtitle timing. Adjusted those paths, moved index loading off the main actor, reused the default transcript and offered export retry.

The new tests target suggestions in KeyboardGlideDecoder (cccc 11) and KeyboardAutocorrectEngine (35). Reviewed the new behavior against existing tests. Preserved the numerical tie reproduction, noise and refusal cases, spelling with either priority and the unhealthy checker case. No obsolete or unanchored test was found. The simulator tests and the 45-word trace sample cover different inputs.

The local website passed both languages, theme and tab switches, and width checks at 320, 390 and 1440 pixels in Chrome. Touch emulation cannot establish physical Safari behavior.

The final simulator gesture check produced “Tio tio” from two swipes. A 29-point left drag on Backspace left “Tio” as intended. The practice field could hide when the extension replaced the initial short input bar. Recenter the focused field on keyboard frame changes. The iPad Pro 13-inch simulator displayed the two-column home.

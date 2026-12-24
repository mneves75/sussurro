# Sussurro iOS Phase 0 Hardware Benchmarks & Falsification Log

## 0.12.0 (build 31) swipe typing on recorded strokes

Measured on December 24, 2026 on an M4 Mac mini. The strokes were recorded on phones, and the keyboard's own code replayed them on the Mac. Nothing here was measured on a physical iPhone.

### Method

[How We Swipe](https://osf.io/sj67f/) has English strokes from 1,338 people who swiped prompted words on their own phones (MIT License). `Scripts/glide-replay/extract.py` keeps the strokes that the study accepted. `replay.py` then places each one on the iPhone key layout and runs the promotion rule, the word lists and the decoder of the app.

The study used a keyboard with other proportions. The “aligned” rows remove a fitted vertical offset per row, which also removes any real habit of touching below the key. The “as recorded” rows keep it. Read each result as a range between the two.

70% of the people were used to choose the weights and rules. The other 30% stayed unopened until the code and the lists were final, and were then replayed. A check of the lists afterwards found that ten contractions such as “dont” had gone missing. They were put back and the replay ran again, with every percentage unchanged. All tables below show those people and compare build 30 with 0.12.0.

### Build 30 and 0.12.0 on the same strokes

| 19,857 English strokes | Aligned, English first | As recorded, English first | Aligned, Portuguese first |
| --- | ---: | ---: | ---: |
| Intended word first | 56.6% → 75.9% | 50.0% → 72.2% | 54.3% → 70.7% |
| Intended word among the three offered | 67.2% → 88.0% | 59.2% → 84.8% | 66.8% → 85.2% |
| Swipe that gives no word | 16.3% → 0.0% | 22.1% → 0.0% | 16.3% → 0.0% |
| Swipe taken for a tap or cancelled | 2.8% → 0.9% | 4.7% → 2.9% | 2.8% → 0.9% |

The denominator is every stroke whose word is on the English list. 10% of the strokes ask for a word outside it, and those always fail. Build 30 is measured on 92 more strokes, whose words are vulgar or fragments that 0.12.0 no longer lists. Lifting more than 20 points outside the keys counts as cancelled in 0.12.0 only.

### Portuguese

There are no public recordings in Portuguese. `portuguese.py` takes the errors of real English strokes, meaning the distance between each finger path and the ideal one, and adds them to Portuguese words drawn in order of use. This tests the Portuguese list and the choice between languages. It does not show how people swipe in Portuguese.

| 16,584 simulated Portuguese strokes | Aligned, Portuguese first | Aligned, English first |
| --- | ---: | ---: |
| Intended word first | 50.9% → 70.9% | 48.3% → 65.1% |
| Intended word among the three offered | 63.3% → 86.3% | 62.5% → 83.0% |
| Swipe that gives no word | 19.0% → 0.0% | 19.0% → 0.0% |
| Swipe taken for a tap or cancelled | 4.7% → 1.2% | 4.7% → 1.2% |

### Speed

One swipe takes 0.33 ms at the median and 1.5 ms at the 95th percentile on the Mac. Build 30 took 0.36 and 2.3 ms. The time on a phone is unknown.

### What still goes wrong

With English first, the most frequent misses are “im” read as “in” (70 strokes), “has” as “had” (38), “too” as “to” (33), “will” as “well” (31) and “there” as “the” (29). With Portuguese first, English strokes lose “are” to “ate” (89). In the simulated Portuguese, “isto” becomes “isso” (21). Most of these pairs have nearly the same path, so only the sentence could tell them apart. The decoder does not read the sentence yet. That is Phase 2 of [plan 004](../plans/004-keyboard-decoding-v2.md).

### Known limits

- The study rejected 19.9% of the attempts, and they are not in the table. Counting every attempt, the tuning strokes had the intended word first in about 63%.
- The rule for quick swipes between neighboring keys turned 22 of 721 one-letter strokes of the study into a swipe. How often a hurried tap does that in real typing is unmeasured.
- Right after letters you typed, only a long slide counts as a swipe. A short word swiped there without a space first adds one letter instead. The replay covers swipes at the start of a word.
- Swipes write contractions without the apostrophe, such as “dont”.
- Landscape, iPad and floating layouts share the code, but no strokes were recorded on them.
- The guided session on a phone and the 60-word list of plan 004 are still pending.

## 0.11.0 (build 30) keyboard dictionary

Measured on December 23, 2026 on an M5 Pro Mac, in an iPhone 18 Pro simulator with iOS 27.3. Nothing here was measured on a physical iPhone.

### Build 29 and 0.11.0 on the same sentences

The replay types correct sentences letter by letter through the keyboard engine, its word lists and the iOS dictionaries. It then damages words in fixed ways and checks what Space would insert. The sentences come from [Tatoeba](https://tatoeba.org) (CC BY 2.0). They have four to 14 words and leave out its stock names, such as Tom and Mary. Expect different numbers for chat messages.

Tuning used 500 sentences per language. Two further sets of 800 exposed the accent errors described below. The table uses a third set of 800 that stayed unopened until the paired benchmark at `290ddab`. Each cell shows build 29, then the 0.11.0 engine before the final filtering changes. “First” is the dictionary the user put first.

| | Portuguese text, Portuguese first | Portuguese text, English first | English text, English first | English text, Portuguese first |
| --- | ---: | ---: | ---: | ---: |
| Letters saved | 27.0% → 36.9% | 9.2% → 35.8% | 28.2% → 40.6% | 12.5% → 40.1% |
| Correct words changed | 8 → 4 of 4,773 | 8 → 4 of 4,773 | 5 → 4 of 5,517 | 5 → 4 of 5,517 |
| Missing accent, restored | 68.8% → 69.1% | 68.8% → 69.1% | – | – |
| Missing accent, offered | 28.1% → 28.9% | 21.8% → 28.1% | – | – |
| Missing accent, another word | 3 → 0 of 800 | 3 → 0 of 800 | – | – |
| Slip in 5 or more letters, fixed | 74.7% → 81.2% | 72.0% → 80.5% | 83.5% → 84.9% | 81.6% → 84.7% |
| Slip in 5 or more letters, another wrong word | 19.6% → 5.9% | 22.3% → 5.9% | 12.3% → 5.0% | 14.3% → 4.8% |
| Slip in 3 or 4 letters, fixed | 42.4% → 58.7% | 34.9% → 58.2% | 62.2% → 69.0% | 57.5% → 68.8% |
| Slip in 3 or 4 letters, another wrong word | 27.7% → 6.6% | 35.2% → 7.1% | 15.9% → 5.3% | 20.7% → 5.3% |
| Two slips, fixed | 39.1% → 27.7% | 37.9% → 26.8% | 46.7% → 25.7% | 45.2% → 25.4% |
| Two slips, another wrong word | 36.1% → 7.4% | 37.3% → 7.6% | 29.2% → 5.5% | 30.7% → 5.3% |
| Name without its capital, another word | 33.3% → 3.2% of 63 | 33.3% → 3.2% of 63 | 49.1% → 2.7% of 110 | 49.1% → 2.7% of 110 |
| Time per key, median | 5.5 → 0.15 ms | 5.4 → 0.15 ms | 5.5 → 0.11 ms | 5.5 → 0.14 ms |
| Time per key, 95th percentile | 22.1 → 1.6 ms | 22.0 → 1.5 ms | 19.9 → 1.2 ms | 19.7 → 1.2 ms |

“Letters saved” is the share of letters still to type when the strip first offers the word, counted from the second letter in words of four or more. The tap itself is not subtracted.

`python3 Scripts/keyboard-replay/replay.py <folder> --sentences 800` repeats the 0.11.0 half. It gave the same letters saved and the same four changed words per language. Its slips use another random sequence. It fixed 81.7%, 81.4%, 86.7% and 86.6% of them and got 5.5%, 5.5%, 4.6% and 4.6% wrong. Build 29 needed a separate harness because its engine has a different interface.

With the old Portuguese dictionary that iOS sometimes keeps (`--state old`), Space changed three Portuguese and four English words. Letters saved stayed within 0.1 points.

### Final release replay

After the review fixes (`420b370`), the same 800 sentences per language saved 36.7%, 35.7%, 40.5% and 40.0% of letters in table order. These are 0.1 to 0.2 percentage points below the first run. The four changed words per language and the slip rates from the repository runner stayed the same. With the old Portuguese dictionary, three Portuguese and four English words changed. Both priorities preserved `src/nao` and `assets/freind`, corrected `sim/nao` and kept the distinction between `meu pais` and `meus pais`.

### What the averages hid

The first two sets reported good averages while one class of words failed every time. The future tense of verbs that the lists lack became the past tense, so “decidirao” turned into “decidiram”. Only two such verbs were among 800 sentences. Listing whole classes found the problem, and then a second one. Each row types the words without accents, with Portuguese first. The second class holds every accented word of the Portuguese list whose form without the accent is on neither list.

| Class | Build 29 | Before the accent fixes | 0.11.0 |
| --- | ---: | ---: | ---: |
| 243 future verbs that the lists lack, restored | 237 | 0 | 242 |
| 4,236 listed words, turned into another word | not measured | 28 after the first fix | 6 |

Of those 4,236 words, 3,580 are restored and 642 are offered, mostly because iOS takes the form without the accent for a word too. With English first, 9 become another word. `python3 Scripts/keyboard-replay/replay.py . --accents --examples` repeats this check.

### Checks on single words

- All 61,628 listed words were typed exactly, in four states: with both dictionaries, without either one and without both. None became another word. This check ran on the Mac with the answers of the iOS dictionaries stored in a file.
- 2,166 slips of vulgar words led to no vulgar suggestion, with either language first.
- All 355 names and abbreviations with a reviewed spelling get their capitals on Space.
- `./init.sh check` includes 22 keyboard tests. The full iOS suite passed 31 tests with none skipped. The images of the key planes, themes and emoji rows were inspected.

### Known limits

- A word that neither the lists nor iOS know can still turn into a listed neighbor. In the table these were Fadil (three times), “bicicletaria”, Guus, Karima, Saeb and Sanda. One Backspace restores them.
- iOS also accepts words that nobody uses. “Regiao” becomes **região**, but the slip “regio” becomes “régio”.
- Space adds one missing letter, so “obrig” becomes “obriga” rather than **obrigado**, which the strip offers.
- Memory, typing speed and the state of the iOS dictionaries on a physical iPhone remain unmeasured.

## Offline bilingual typing · TestFlight 1.0 (29)

The two UTF-8 suggestion lists total 7,855 bytes. They contain 416 Brazilian Portuguese and 388 US English terms. Regeneration produced identical SHA-256 hashes twice. Every original first/last-key bucket retained its original ordering, followed by 46 new words across the Portuguese buckets and 38 across the English ones. The resulting indexes have 30,046 and 30,038 unique words respectively. These are vocabulary counts. Accuracy and latency on a physical keyboard remain unmeasured.

On December 22, 2026, the new Swift examples produced 68 assertion failures with the previous behavior. The 16 focused Swift tests then passed. A separate UIKit replay caught `transcri` offering Portuguese first under English priority. The final run passed all 30 iOS tests in two suites in 15.866 seconds on an iPhone 18 Pro simulator. The unavailable-dictionary case reads the extension bundle, checks both language orders, preserves `Transcriç` and rejects automatic commitment of completions. Review the 39 keyboard captures for key positions, appearance changes and emoji rows.

Run the entire `KeyboardControllerTests` class using the [repository checks](../AGENTS.md#keyboard-dictionary). In this replay a method filter without parentheses selected zero tests. The result count check rejected that run and accepted the complete suite.

## 0.10.0 (build 29) spoken numbers, first dictation and reply size

On December 22, 2026, the integrated source at `b1f71dd` passed 231 tests in 34 suites and all ten live model tests on this Mac. The earlier generated-sentence experiments predate the final changes. Their aggregate scores do not measure this revision.

### Spoken corrections

A proposed edit could turn “Add one hundred and two hundred, no, three hundred” into “Add 300.” The guard now preserves ambiguous operands, signs and chained corrections. With the published Edit-14M weights, 40 of 48 corrections were applied and eight were kept as spoken. A name, range, price and clock can each need different context. Run `swift test --filter 'SpokenNumberTests|KirinkiAndFormalTests'` to check these cases, randomized labels and the long-input cost check.

### First English dictation on Mac

At launch and recording start the coordinator asks the router to prepare the engine for the current language. Kirinki runs a silent prediction and, when installed, the optional editor. It reuses the prepared model until unload or replacement. Failed preparation remains retryable. A recording stopped immediately can still wait for this work.

`./init.sh check-models` exercises the launch path, then times the first encoder pass against a fresh unprepared router. This excludes preparation, microphone capture, decoding and paste. The earlier 58–184 ms observations were from a quiet development Mac. They are not a launch-to-paste guarantee. The keyboard does not perform this warm-up. Real device memory and microphone behavior remain unverified.

With the real launch path through `DictationCoordinator`, the first encoder pass took 47.17 ms after preparation versus 419.87 ms without it in one run. The Mac status check now verifies GPU selection. The earlier, router-only comparison at `5d3c2fe` measured 28.47 ms and 403.16 ms.

### Companion reply size for ordinary text

| Fixture | Earlier encoding | Current encoding | Body reduction |
| --- | ---: | ---: | ---: |
| Ten-second synthetic signal | SRB1 98,967 B | SRB2 44,165 B | 55.4% |
| Bundled pt-BR recording | SRB1 134,258 B | SRB2 86,214 B | 35.8% |
| Portuguese text with generated word times | JSON + LZFSE 8,856 B | SRBR + LZFSE 2,210 B | 75.0% |

These are codec comparisons from `HillclimbBaselineTests` on the same inputs. Compressed JSON sizes vary a little with key order. All four encodings already existed in 0.9.3.

An earlier, separate 208-word recording produced 8,191 B and 2,175 B replies. With the same 1,568,469 B audio request, total body size fell from 1,576,660 B to 1,570,644 B (0.38%). The old 306 B example used repeated words with uniform timing. None of these body measurements counts HTTP headers, retries or previews. A 50% reduction in total app traffic has not been established.

### Models

Everystate 0.4.13 checked 15 models with 5,042 distinct states. `CompanionRouting` is new (442 states). Before the final local-only cancellation change, the routing test caught nine deliberate defects, including the preference reset from 0.9.2. `IOSCaptureHandoff` has 168 states and now follows the shipped App Group storage. Four deliberate defects were all caught.

### Companion and shared audio

The handoff trace now reads expiring jobs from the keyboard’s own ledger. The negative control rejects a replayed recording request. The routing replay includes 12 generated traces. A loopback check with a matching certificate rejected a TLS 1.2-only server. The control with TLS 1.2 explicitly enabled on both sides succeeded, as did the normal TLS 1.3 exchange.

In the [isolated iPhone simulation](https://github.com/mneves75/sussurro/actions/runs/51151468623) based on `8df20d3`, 32 tests passed without the optional live-weight benchmark. Removing the oversized-file cleanup in a separate run made `sharedInboxDropsOnlyFilesOverTheLimit` fail because the synthetic copy remained. This check uses an isolated directory. It does not exercise a physical microphone.

## 0.9.1 (build 25) cohere-metal 6a63cfa and Swift Build

| Check | Result |
| --- | --- |
| `./init.sh check` on Swift Build | 207/207 tests in 32 suites, 1.222 s test time |
| Clean build with tests / rebuild after touching every source / no-op | 22 s / 10.4 s / 1.0 s |
| `CohereMetalIntegrationTests` (real `nano` weights, `cohere-metal 6a63cfa`) | 5/5, including beam search on pt-BR |
| Release-mode SRB2 round trip test / fuzzy vocabulary pass / glide decode | 28 ms / 1.7 ms / 18 µs |
| Everystate 0.4.13 | 14 models, 4,579 distinct states, conformance tests pass |

Companion payload sizes are unchanged from 0.9.0 (`SRB2` 44,165 B for 10 s of synthetic speech; see 0.10.0 for the corrected reply size). The Core ML and Kirinki archive tests skipped because the archives are absent on this host. This host also has no iOS Simulator runtime, so the UIKit keyboard suite ran only in CI.

## 0.9.0 (build 24) Kirinki-110M, SRBR codec, formal specs & fast gate

Measured December 19, 2026 on macOS 27.3 (M5 Pro, Swift 6.4.4, Xcode 27.3, `everystate 0.4.13`). These results measure individual workloads honestly; they do **not** claim a global 100× app speedup or 50% source reduction.

### Live Core ML head-to-head (`en_us_sample.wav`, 5.19 s)

| Engine | Load | Enc | Dec | Edit-14M | Total | RTFx | Words | Output note |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| Kirinki-110M (cold GPU warmup, verbatim) | 622.0 ms | 692.5 ms | 25.9 ms | — | 718.8 ms | 7.2× | 12 | `...for Cisero.` |
| Kirinki-110M + Edit-14M (warm GPU + CPU dec/joint, clean) | — | 14.5 ms | 29.0 ms | 4.06 ms | 113.3 ms¹ | 45.8×¹ | 12 | `...for Cisero.` |
| Cohere Core ML v2 (`int8`, ANE ratio 1.000) | 303.5 ms | — | — | — | 229.6 ms | 22.6× | 12 | `...for Cicero.` |

¹ `113.3 ms` includes the first-time `KirinkiEdit.mlmodelc` load inside `edit()`. Summing steady-state phases (`14.5 + 29.0 + 4.06 = 47.6 ms`, ~109× RT). On macOS 27.3, running `Kirinki` `Preprocessor.mlmodelc` on `.cpuAndNeuralEngine` returned 0 tokens (all blank); switching macOS to `.cpuAndGPU` (`Decoder`/`JointDecision` `.cpuOnly`) resolved it, and iOS retains `.cpuAndNeuralEngine` with a one-shot blank-frame fallback to `.cpuOnly`. Steady-state `KirinkiEditActor` calls measured `1.99–3.38 ms`:
- `"Um, meet me at seven, actually eight thirty on v four point two."` → `"meet me at 8:30 on v4.2."` (`2.18 ms`)
- `"Q four budget review. Marketing is at sixty two percent."` → `"Q4 budget review. Marketing is at 62%."` (`1.99 ms`)
- `"This started in build four point two wait, no, four point three."` → `"This started in build 4.4 point three."` (`3.38 ms`; the labels deleted `"two wait, no,"`, which left `"four four point three"`. Fixed in 0.10.0).

macOS `phys_footprint` rose `22.78 → 59.72 MB` on Kirinki load (`292.63 MB` after GPU infer in the shared test process; GPU Metal buffers count toward `phys_footprint` on macOS, while ANE offload `773.03 → 1039.66 MB` also shared the process with `CohereCoreMLIntegrationTests`). Physical iPhone Jetsam RAM (`27.3 MB` vendor-reported on A17 Pro) remains unverified on hardware. `CohereCoreMLIntegrationTests` also passed `pt_br` (`276.4 ms`, 13 words), `en_us` (`263.4 ms`, 12 words), and `code_switch` (`273.9 ms`, 16 words). `CohereMetalIntegrationTests` was skipped because `~/.cache/cohere-metal/nano/weights.bin` is absent on this host.

### Wire bytes, latency & verification gates

| Metric | Baseline (`0.8.2`) | `0.9.0` (build 24) | Delta |
| --- | ---: | ---: | ---: |
| 200-word Companion response with repeated words, corrected in 0.10.0 (`JSON` / `JSON+LZFSE` / `SRBR` / `SRBR+LZFSE`) | 19,829 / 6,191 B | 19,829 / 6,162 / 4,312 / **306 B** | **−95.0%** vs `JSON+LZFSE` (**−98.5%** vs JSON) |
| Synthetic 10 s audio (`JSON` / `SRB1` / `SRB2`) | 856,851 / 98,967 / 44,165 B | 856,851 / 98,967 / 44,165 B | −55.4% vs `SRB1` |
| `pt_br_sample.wav` (`SRB1` / `SRB2`) | 134,258 / 86,214 B | 134,258 / 86,214 B | −35.8% vs `SRB1` |
| Fast gate `./init.sh check` (debug) | 56.934 s (incl. integration) | **0.995 s** (205 tests, 32 suites) | Integration split to `check-models` (`1.775 s`) |
| `fuzzy_10x_ms` / `glide_25x_ms` (debug) | 359.97 / 2.36 ms | 421.92 / 3.33 ms | Within debug noise |
| `SussurroIOS` Simulator (`iPhone 18 Pro`) | 31 tests (2 suites) | **31/31 tests** (2 suites, `6.641 s`) | All passed (`q8q4` staged) |
| Production LOC (`Sources` + `ios` prod + `docs` web) | 35,841 | 39,654 (`Sources=27,168`, `ios_prod=10,742`, `web=1,744`) | +3,813 (new engine/formal/installer/hardening code; `KeyboardViewController` −212) |
| Test LOC (`Tests` + `ios/SussurroIOSTests`) | 8,012 | 8,707 (`Swift=7,421`, `iOS=1,286`) | +695 |

Post-hardening live Core ML replay (`./init.sh check-models`, `2.200 s`): `Kirinki` `load=148.5 ms`, cold verbatim `554.3 ms` (`9.4×`), warm clean `78.2 ms` (`enc=8.6 ms`, `dec=12.6 ms`, `edit=3.02 ms`, `66.4× RT`), steady-state `Edit-14M` `1.42–2.49 ms`; `Cohere Core ML v2` `load=192.8 ms`, `total=168.2 ms` (`30.9× RT`), `pt_br 178.9 ms`, `en_us 160.2 ms`, `code_switch 208.5 ms`. Deploy gate verdict: **PASS** (independent `gpt-6.3-astra` Round-3b acceptance on `b5b5208`).

### Formal verification (`everystate 0.4.13`, 14 specs, 4,579 distinct states, 1,442 trace observations)

Added `KeyboardCaptureOwnership` (5 states, 155 obs), `EngineRouting` (2,360 states, 153 obs — caught & fixed an ABA `switchGen` wrap bug), and `ModelInstallLifecycle` (30 states, 84 obs), plus negative counterexample checks via `checkTraceRejected`. Existing 11 specs unchanged (`AudioCaptureLifecycle` 6/12, `CompanionSession` 729/20, `DictationLifecycle` 190/19, `IOSCaptureHandoff` 147/11, `IOSHostWork` 16/198, `KeyboardAudioStream` 4/228, `KeyboardInteraction` 46/14, `KeyboardPlane` 7/501, `PTTStateMachine` 1,007/13, `PasteDelivery` 27/21, `WarmSession` 5/13).

## 0.8.2 (build 23) keyboard regression checks

Xcode 27.3 ran 31 tests in two suites on the iPhone 18 Pro Simulator. The [full scheme command](../README.md#requirements--setup) includes the synthetic WebKit audio case. The 39 screenshots cover 12 emoji views, 24 key planes and three appearance changes in one input. The emoji controller checks the first and last visible rows at 320 × 260, 440 × 329 and 852 × 205 pt. It exercises drag targets, repeated insertion, deletion and return to letters.

- In `emojiPanelFitsWholeRowsAndInsertsRepeatedly`, reopening during a timed confirmation and switching to emoji with a simulated Paste control produced six failed assertions on build 22. All six passed on build 23.
- In `bundledCorrectionWithoutSystemDictionaries`, two “que a saude” phrases in both language priorities produced four unwanted replacements. All four now stay literal. “Minha saude” and “Cuide da saude” still get an accent. The 24 offline cases and 30 UIKit cases below passed again.
- In `refreshesTypedWordAfterVocabularyRecovery`, type “porutgues” before the lists are ready. With swipe off and no system guesses, the strip offers “português” after recovery. Space commits it. The simulator reports zero headroom, so this test supplies 32 MiB without changing the device threshold. It verifies the reload callback, not memory behavior on hardware.

## 0.8.1 (build 22) keyboard regression checks

On December 16, 2026, Xcode 27.3 ran 30 tests on the iPhone 18 Pro Simulator. The 31 images cover four emoji categories, four key planes at six sizes and three changes of appearance in the same input. The emoji test opens the actual controller at 440 × 329 pt. It verifies full rows, a single selected category, the drag destination, repeated insertion, deletion and return to ABC. On the old controller the row checks failed in three groups. At 320 pt the two-choice strip gave the replacement 65.3 pt. It now gets 109.8 pt with History present. The installed simulator extension also reproduced a clipped undo label for “informacoes”. The single undo slot now uses the available width.

| Synthetic replay | Before | Build 22 |
| --- | --- | --- |
| 12 typos × two language priorities, system checker accepts everything | 0/24 expected corrections | 24/24 |
| 15 typos × two priorities using UIKit and a synthetic document proxy | 26/30 on first run, 28/30 on repeat | 30/30 |
| 12 accent and six swap cases × two priorities, no system suggestions or word lists | 34 misses after the initial irmãos fix | 0 misses |

Run `swift test --filter KeyboardAutocorrectAndDictionaryTests` and the iOS scheme described in the [setup instructions](../README.md#requirements--setup). The first two rows exercise `KeyboardControllerTests`. The last row isolates the built-in rules. The negative cases include “uma faca”, learned words, a URL and autocorrection off. Results are regression examples, not an accuracy estimate for conversations. Dictionary availability, real finger input and behavior in third-party apps still need a device check.

## 0.8.0 (build 21) compared with 0.7.0 (ce8cdc3)

The test machine ran Swift 6.4.4 and Xcode 27.3. These results concern individual workloads. They do not establish a 100× app or test-suite speedup, half as much source, or half the traffic for every user.

### Companion HTTP replay

Three trials per row used the production loopback server, a fresh synthetic pairing, the client request and response buffers, and stub engines. The clock injected one new chunk per tick. The host received the first preview and the entire final recording. Local Cohere handled the intervening previews. The two eight-second cases combine the Portuguese and English WAV fixtures. The separate 20-second case repeats the code-switch fixture. Counts cover HTTP headers and bodies for transcription only, excluding pairing, discovery and lower network layers.

| Audio and tick | Previews | HTTP calls | Bytes before | Bytes after | Change |
| --- | ---: | --- | ---: | ---: | ---: |
| 8 s, 500 ms | 15 | 16 → 2 | 1,220,164 | 146,326 | −88.01% |
| 8 s, 2 s | 3 | 4 → 2 | 355,306 | 173,780 | −51.09% |
| 20 s, 500 ms | 39 | 40 → 2 | 5,651,659 | 210,609 | −96.27% |

For the first row the median request went from 1,215,586 to 145,670 B summed across the session, and responses from 4,578 to 656 B. Fifteen route and fallback cases passed. Local inference consumes device resources. Automatic mode can still send later previews if local inference fails. No reduction is promised in Mac-only mode. Real iPhone latency, thermals, memory pressure, microphone routing and transcript quality remain unmeasured.

A separate stress case retained a preview while appending to a 180-second recording. A bounded suffix and count cursor cut the median append from 256.750 to 1.042 microseconds in five runs. With new audio on 30 of 60 polls it emitted 30 windows instead of 60. This isolates copy-on-write cost. It excludes recognition and rendering.

### Runtime and build measurements

Six alternating optimized replay pairs compared the same inputs. SRT plus VTT export for 4,000 words went from 9.400 to 1.735 ms. The timestamp outputs matched in 40,022 comparisons. A floating-point pruning boundary previously lost seven of 600 scalar cases. An additional exact-match threshold case failed. Both are now covered. The dictionary medians in milliseconds were 3.209 → 2.962 on the large case, 3.078 → 2.952 held out and 1.077 → 0.915 on clustered vocabulary. The small case rose from 0.705 to 0.743 and the repository case from 2.759 to 3.042. An additional 1,000 synthetic texts matched the old output byte-for-byte.

| Gate, median wall time | Baseline | Candidate |
| --- | ---: | ---: |
| Fresh checkout timestamps with an existing Swift build, three local runs each | 14.136 s | 6.066 s |
| Warm local fast gate, three alternating pairs | 2.55 s | 3.16 s |
| Full native Swift suite, three alternating pairs | 10.26 s | 8.33 s |

The first row isolates timestamp restoration on the updated dependency graph. Touching every Swift source forced 106 compilations. Restoring only byte-identical inputs reduced that to zero. A changed test recompiled and failed, and the restored test passed. A damaged Everystate archive failed its checksum. GitHub Actions has separate runner and cache costs. The first cold jobs for PRs 14 and 15 took 144 and 128 seconds, versus 82 seconds on the earlier main job. A [cached repeat on 56630a6](https://github.com/mneves75/sussurro/actions/runs/49364988698) took 44 seconds on the runner, including 6 seconds for restore, 3.30 seconds of Swift build time and 4.556 seconds of tests. It waited nearly eight minutes for a runner. Cold and cached jobs have different inputs.

For paired local runs, use the same exported FP16 weights, installed Core ML model, and no optional ZIP. Warm each checkout once, then alternate old/new, new/old, old/new. Run the following commands separately.

~~~sh
./init.sh check
swift test --force-resolved-versions --disable-index-store -debug-info-format none --no-parallel
~~~

The [partial cache hit on ae6d108](https://github.com/mneves75/sussurro/actions/runs/49367588981) took 56 seconds including a 15.77 second Swift build. A repeat of the full local suite with the archive enabled passed in 177.73 seconds wall time under concurrent load, including 151.84 seconds installing the archive. The fast check with the archive enabled took 156.45 seconds. These deliberately include a prerequisite omitted in the paired timings.

The candidate added 12 tests. An earlier set run during simulator and build load measured 8.71 s fast and 11.58 s full versus 2.99 and 9.23 s before. Timing is sensitive to machine load. A separate normal Swift run enabled the verified 518,807,947-byte Core ML ZIP and passed all 197 tests in 33 suites. All 27 iPhone 18 Pro Simulator tests passed, including the WebKit bridge and every integral voice bar width from 280 to 1,366 points.

### Model and regression coverage

Everystate 0.4.12 checked 2,184 distinct states across eleven independent specifications. Swift traces matched 1,050 observations. These are finite abstractions checked individually. They do not prove all possible app interleavings or all implementations.

| Model | States | Trace observations | Transition and invariant |
| --- | ---: | ---: | --- |
| DictationLifecycle | 190 | 19 | Start, stop, polish, cancel and load keep capture and mic tests exclusive |
| PTTStateMachine | 1,007 | 13 | Press, chord and release preserve hold and hands-free intent |
| IOSCaptureHandoff | 147 | 11 | Capture, termination, recovery and insertion preserve persistence order |
| IOSHostWork | 16 | 198 | Claim, defer for keyboard, queue, stop and finish preserve ownership and pending work |
| KeyboardInteraction | 46 | 14 | Hold, slide, audio and stop gate recording and insertion |
| KeyboardPlane | 7 | 501 | Shift and plane switches restrict overrides to letters |
| KeyboardAudioStream | 4 | 228 | Start, signal, drain and abort gate listening on current PCM |
| WarmSession | 5 | 13 | Authorization, record, stop and expiry close idle unauthorized inputs |
| PasteDelivery | 27 | 21 | Validate, paste, verify and submit at most once with matching focus |
| AudioCaptureLifecycle | 6 | 12 | Drain, prepare and start enforce retirement before capture |
| CompanionSession | 729 | 20 | Pair, receive, infer and send separate watchdog responsibilities |

A negative control cleared the pending flag on Finish. Everystate rejected the trace idle → preparing → queued while preparing → idle with no pending request, reporting OnlyInboxConsumesPending. The fixed model retains the request until recovery starts. Swift also rejects stale job IDs across 256 generated sequences.

The Simulator reproduced a scan racing a keyboard URL. Before the fix the scan failed to defer, and the busy host consumed the one-use handoff. The regression now checks the pending bit, language, busy notice and single-use claim without opening a microphone. Installer checks also cover an invalid mirror, a missing archive and exclusion during removal.

The 21 non-merge fix subjects in history up to ce8cdc3 map to these checks. Some still depend on simulator or visual tests. A commit subject cannot establish that every historical defect has a generated property.

| Earlier fixes | Current check and remaining limit |
| --- | --- |
| 8565616, 683e078 | Audio, Companion and paste model traces, codec parity and truncation, fuzzy oracle and browser probes. OS paste still needs manual verification. |
| 212390d, 32f587f, b650d8c | Launch with old sync settings, compile the keyboard test target, validate both privacy reason declarations. |
| 264eb9f, 65355a3, 1e394f8, d0ab5c1 | Bilingual priorities, Portuguese context, delayed host edits and Return undo in UIKit. |
| 78c6327, 7c47639, 9070534, cb57e86 | Simulated Home scroll and 1,087 voice bar widths. Practice-field viewport changes still require device inspection. |
| 95e8830, 06eddb2 | Slow mobile and desktop browser runs, keyboard navigation, recent-input shifts and viewport checks. |
| 8ced919, 17e4689 | Same-field light/dark/light snapshots, plane geometry, weight, suggestions and feedback settings. |
| 1364290, 3068a54, 3c18b32 | Gesture ownership, all six priority orders with repeated samples, formatted and raw export with and without timed words. |
| d59bc52 | Synthetic WebKit audio, stream trace and timeout cases. A physical microphone remains a separate check. |

## 0.7.0 (Build 20) Core ML v2 ANE verification (2026-12-14)

- **Real-weight Core ML v2 (`CohereCoreMLIntegrationTests`, M5 Pro ANE):**
  - `CohereEncoder.mlmodelc` (`5/15/35 s` adaptive buckets): **`ANE ratio=1.000`**.
  - `pt_br_sample.wav` (`4.70 s`, clean + 10 ms alignment): **`145.6 ms`** (`enc=16.9 ms`, `dec=81.5 ms`, `align=16.6 ms`, `13` words) in full `./init.sh check`; **`187.4 ms`** in cold `/Volumes/MARCUS_S7` integration run.
  - `en_us_sample.wav` (`5.19 s`): **`160.9 ms`** (`12` words).
  - `code_switch_sample.wav` (`6.82 s`): **`171.3 ms`** (`16` words).
  - `CohereCoreMLInstaller` real 519 MB ZIP install: **`2.697 s`** (`Scripts/fetch_cohere_coreml.sh` `renamex_np` in-place swap verified).
- **Core & iOS Simulator suites:** **180/180** SwiftPM tests (`30` suites, `./init.sh check`), **10/10** TLA+ models (`everystate`), and **24/24** `SussurroIOS` Simulator tests (`iPhone 18 Pro`) passed.

## 0.6.0 (Build 19) verification & core speedups (2026-12-14)

- **`iPhone 18 Pro` Simulator (`xcodebuild test`):** **24/24 tests in 2 suites passed** (`6.597s` run on `8565616`), including WebKit audio capture (`keyboardWebKitDeliversOnlyCurrentAudiblePCM`), contextual correction & single-Backspace undo (`contextualCorrectionCommitsAndRevertsInUIKit`), light → dark → light `same-input` PNG invariance, and 12 multi-geometry `key-plane` PNG renders (visually inspected).
- **Offline `CohereMetalIntegrationTests` (macOS debug against exported `nano` FP16):** **5/5 tests in 1 suite passed in `3.540s`** (`pt-BR` 8-bit, `zh`/`ja`, Int4 multi-chunk streaming, `BAL` alignment + beam search, multilingual fixtures).
- **`CompanionProtocol` `SRB2` & HTTP LZFSE (`HillclimbBaselineTests`):**
  - 10 s 16 kHz sample: `856,851 B` JSON → `98,967 B` `SRB1` → **`44,165 B` `SRB2`** (**`-55.4%` vs `SRB1`**, `-94.8%` vs JSON).
  - Real `pt-BR` sample: `134,258 B` `SRB1` → **`86,214 B` `SRB2`** (`-35.8%`).
  - HTTP JSON response compression: `19,829 B` raw → **`6,215 B` `Content-Encoding: lzfse`** (`-68.7%`).
- **`FuzzyVocabularyMatcher` 2-gram index (`HillclimbBaselineTests`):** `fuzzy_10x_ms` improved from **`45,944 ms`** to **`373.90 ms`** (`~123x` faster) while matching brute-force priority tie-breaking in `BugRegressionPropertyTests`.
- **Formal state machines (`Specs/*.tla`):** **10/10** models verified with `everystate 0.4.11` (`2,168` total distinct states, `0` errors) and `everystate conform` trace validation across `swift test` (**`168/168`** core tests in `1.492s`).
- **Limits:** Simulator tests and synthetic audio/text benchmarks do not verify physical keyboard extension microphone routing, App Store distribution binaries on-device, or `plan 004` real-gesture hardware capture on iPhone; TestFlight `1.0 (19)` upload covers device distribution verification next.

## Build 17 swipe baseline on real gestures

This replay used 17,838 English strokes from 1,338 people in the [How We Swipe](https://osf.io/sj67f/) dataset (MIT). The strokes were mapped key-for-key onto the iPhone 18 Pro Max portrait layout and run through the build 17 glide pipeline.

| Measure | Result |
| --- | ---: |
| Strokes that insert nothing | 16.2–24.0% |
| Correct word first | 51.3–57.8% |
| Correct word in the top 3 | 61.2–69.2% |

The range comes from the vertical mapping, plain versus row-calibrated. The largest cause is losing the intended word before scoring, at 6.2–9.5%. Key-centre fixtures passed for builds 16 and 17, and both builds failed on the phone.

These numbers do not cover Portuguese gestures, device sampling or host apps. See [plan 004](../plans/004-keyboard-decoding-v2.md).

## 0.5.3 contextual autocorrection

The iOS simulator test `contextualCorrectionCommitsAndRevertsInUIKit` uses the system spelling provider, suggestion strip and a text view. Check “Agora faca” → “Agora faça” on space, “uma faca” unchanged, immediate Backspace, disabled correction and edits inside a word. The simulator test does not exercise a third-party host or the physical keyboard.

On the development Mac, a Swift `-O` replay compared 58e698c with ece4b66 across five alternating rounds of 20,000 calls after 1,000 warm-ups each. Median round p50 fell from 4.125 to 1.708 µs and p95 from 6.209 to 1.916 µs. The synthetic checker and five phrases in `contextualReplay` isolate engine work. These figures exclude UIKit, rendering and device input latency.

## 0.5.2 keyboard appearance regression

On the iPhone 18 Pro simulator, `keyboardRepaintsInPlaceWhenWindowStyleChanges` switches a single window from light to dark and back. It compares the transparent key and suggestion layers separately, before adding a synthetic background for the three PNG attachments. Each layer must change in dark mode and return to its initial image byte for byte. The first VoiceOver element keeps its identity. The six fixed key themes keep their key colors. High contrast uses opaque dark keys.

A separate run changed the simulator’s system appearance with `xcrun simctl ui <UDID> appearance dark` and then `light` while the same input view was mounted. The two light captures matched. Both checks run in the test app. The remote extension inside another app, actual glass and physical input latency need a device check.

## 0.5.1 keyboard measurements

Local debug SwiftPM tests on Apple silicon with Swift 6.4.4. The baseline used `7c47639` and the same synthetic workloads. The checker is deterministic. These timings exclude UIKit, real dictionaries, IPC and finger-to-screen latency.

| Workload | Before | After |
| --- | ---: | ---: |
| 120 prefix queries, 3 dictionary terms, median | 29.54 µs | 25.21 µs |
| Same queries with 2,000 additional terms, median | 2,628.92 µs | 25.00 µs |
| Same larger vocabulary, 95th percentile | 16,562.96 µs | 82.50 µs |
| 12 typo rankings with 16 guesses each | 55.09 ms | 6.54 ms |

Run `swift test --filter keyboardVocabularyReplay` and `swift test --filter typoRankingKeepsBestCorrectionAndStableAlternatives`. Both returned zero errors. Ten additional runs of the larger workload produced medians of 13.58–25.92 µs. The extra terms start with a different letter from most queries. A vocabulary rebuild or a crowded initial can cost more. The first lookup builds the index and is included in each replay. Keep cold and incremental build timings separate.

The iPhone 18 Pro simulator exposed a weight mismatch, stale uppercase and two four-row layouts with the five-row setting. The updated test renders both cases in six geometries and attaches 12 PNGs to the test result. These images cover the real key plane on synthetic backgrounds. They exclude the host’s glass and the voice strip. Real clicks, haptics, live microphone routing and extension memory pressure still require a device.

## 0.5.0 validation scope

The [verification ledger](https://github.com/mneves75/sussurro/blob/main/progress.md) distinguishes simulator, synthetic audio and model checks. The hardware results below belong to earlier builds. They do not establish a physical keyboard reproduction on build 8. An optimized local sample ranked the intended word first on 45 of 45 synthetic key-center paths after rounding numerical ties. This small fixture is not a prediction of user accuracy.

**Historical status:** **Verified on physical `iMarcus` (`iPhone 18 Pro Max`, UDID `00008160-000E0C1234400036`, `Apple A20 Pro GPU`, iOS 27.3 Build 24C65, 11.32 GB RAM)** with bundled **Cohere Transcribe 2.0 Nano (Q8/Q4, 463 MB)**. Pending on-device install for `iPadProMN` (`iPad Pro 11" M1`, UDID `00008103-001E64121AEA001E`).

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

## Keyboard Crash Fix, Liquid Glass Icon, HIG Audit & Hillclimb Results (2026-12-10)
- **Keyboard `SIGTRAP` Root Cause & Fix:**
  - Pulled `SussurroKeyboard-2026-12-10-152529.ips` from `iMarcus`: `EXC_BREAKPOINT` (`SIGTRAP`) at `_dispatch_assert_queue_fail` in `KeyboardViewController.loadLexiconAsync()` because UIKit's `requestSupplementaryLexicon(completion:)` executes its callback on an XPC background queue while Swift 6 inferred `@MainActor` isolation on the trailing closure.
  - Fixed `ios/SussurroKeyboard/KeyboardViewController.swift` (`loadLexiconAsync`) and `ios/SussurroShare/ShareViewController.swift` (`loadFileRepresentation`) by explicitly annotating `@Sendable` closures and hopping back to `@MainActor` via `Task { @MainActor [weak self] in ... }`.
  - Added deterministic extension height (`keyboardHeightConstraint`, priority `999`: `266pt`/`310pt` full, `112pt` bar, `+44pt` docked iPad) and explicit `44pt` key rows / `36pt` fixed `voiceBar` height.
- **Native iOS 26+ Liquid Glass Icon:**
  - Added Xcode 27 `ios/SussurroIOS/AppIcon.icon/` (`icon.json` with `display-p3` fill, dark `fill-specializations`, `specular: true`, `Assets/WaveBars.svg`, `Assets/CenterPulse.svg`) + wired `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` and `ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS: YES` in `ios/project.yml` (`Assets.car` verified via `xcrun assetutil --info`).
- **`hig-doctor` Audit & Zero-Layout-Shift Changelog:**
  - `npx -y hig-doctor ios/ --stdout`: **`46 -> 25` concerns** (`132 -> 152` good patterns; **0 SwiftUI view concerns** remaining — remaining 25 are AppKit/UIKit theme constants in `KeyboardLayoutEngine.swift` and offscreen `1x1` `WKWebView` in `WebKitKeyboardCapture.swift`).
  - `npx -y hig-doctor Sources/SussurroApp/ --stdout`: **`11 -> 6` concerns** (`190 -> 195` good patterns).
  - **Zero-layout-shift fixes:** Fixed `28pt` reserved `WaveformStripIOSView` slot (`0.25` idle opacity) and `56pt` fixed Hero Dictate button + always-populated single-line status in `HexHomeIOSView.swift`; `.monospacedDigit()` on live timers/counters (`HexHomeIOSView.swift`, `HistoryIOSView.swift`, `ModelManagerIOSView.swift`, `Phase0DiagnosticsView.swift`, `SussurroWidgets.swift`, `HistoryWindowView.swift`, `LiveStudioView.swift`); reserved `44pt` audio player slot in `TranscriptDetailIOSView.swift`; `>=44pt` hit targets and VoiceOver labels across iOS/macOS views.
- **Formal TLA+ State Machines & Property Regression Suite:**
  - Added `Specs/KeyboardInteraction.tla`/`.cfg` (`KeyboardInteractionMachine`) and `Specs/WarmSession.tla`/`.cfg` (`WarmSessionMachine`) alongside `DictationLifecycle.tla`, `PTTStateMachine.tla`, and `IOSCaptureHandoff.tla`.
  - Fixed trailing-signature idempotence and lowercase preservation in `DictationStyleFormatter.format`, verified with `Tests/SussurroCoreTests/BugRegressionPropertyTests.swift` (`1,000`-step randomized property loops + `everystate conform -trace`).
- **Hillclimb Ledger:**

| Iter | Hypothesis | Metric | Before | After | Delta | Verdict | Summary |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `iter1` | `companion_bin` | `companion_bin_bytes` (10s @ 16 kHz) | `856851` | `98965` | **`-88.45%`** | `keep` | `CompanionBinaryCodec` (`SRB1` Int16 LE + LZFSE) over `/transcribe-bin` with `/transcribe` 404 fallback |
| `iter2` | `formatter_static_regex` | `formatter_200_ms` (200 calls) | `53.680` | `14.407` | **`-73.16%`** (`3.73x`) | `keep` | Hoisted 31 `NSRegularExpression` instances in `DictationStyleFormatter` to `private static let` + preserved signature case |
| `iter3` | `ci_workflow` | `ci_steps_eliminated` | `dup_build + uncached_brew` | `0_dup + cached_brew + 5x_tla` | `cached` | `keep` | Aligned `cohere-metal` ref `03ee5b8c`, cached Homebrew `everystate`, removed duplicate `swift build`, added `Sendable` + 5x TLA+ checks |
| `iter4` | `loc_audit` | `swift_loc` (`Sources/` + `ios/`) | `19705` | `19905` | `+1.02%` | `keep` | Audited `Sources/` + `ios/` (`19905` LOC); net `+200` LOC covers binary codec, explicit FSMs, and property/Hillclimb suites without dead bloat |

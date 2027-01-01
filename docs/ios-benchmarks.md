# Sussurro iOS Phase 0 Hardware Benchmarks & Falsification Log

## 0.17.1 (build 44) — keyboard replay

The two lists have 216,668 entries. Counting the entries eligible for suggestions by line marker, excluding the blocklist and unknown words, gives 116,915 in Portuguese and 95,699 in English. Build 43 had 112,131 and 29,199 respectively. This adds 71,284 eligible entries across the two languages.

The simulator measures the engine at word boundaries. Recorded swipes measure the decoder. Neither test measures physical finger latency, memory pressure on a phone or microphone routing.

### Corrections and suggestions

The typed replay used the same sentences in both versions, with the language of the sentence first. The table combines the `slip` and `short slip` classes. “Unchanged” includes a correct suggestion that requires a tap. “Wrong” counts automatic replacements with another word. The 43 reference is `9b42d0c`, before its last preposition change.

| Version and text | Trials | Corrected | Unchanged | Wrong |
| --- | ---: | ---: | ---: | ---: |
| 43 Portuguese | 155 | 111 | 43 | 1 |
| 44 Portuguese | 155 | 125 | 29 | 1 |
| 43 English | 175 | 118 | 53 | 4 |
| 44 English | 175 | 146 | 26 | 3 |

All 210 correct Portuguese words and 221 correct English words stayed intact with either language first. With the opposite language first, build 44 corrected 124 of 155 Portuguese slips and 146 of 175 English slips. The four wrong replacements in the matching-language replay were `fuca → fuça`, `managr → manage`, `sihning → shining` and `sould → would`. The expected words were `fica`, `manager`, `signing` and `should`. The lists were left independent of these individual examples.

For simulated noisy taps, using coordinates increased correct automatic replacements from 46 to 59 of 77 in Portuguese and from 61 to 81 of 100 in English. Wrong replacements fell from one to zero and from three to one respectively. None of the five centered name controls changed with either priority.

Of 18,711 Portuguese words typed without accents, 16,703 regained their accents automatically with Portuguese first and 1,991 were offered. Two became different words. With English first, 16,371 regained accents, 2,270 were offered and five became different words.

### Timing under load

The four-process typed replay changed direction between runs. In the last one, p95 was 12.50 ms for 43 and 15.10 ms for 44 in Portuguese, and 10.85 versus 12.85 ms in English. To isolate contention, the next comparison ran one simulator process at a time. Each version went first twice and second twice on the same sentences. The table gives the median of each run's median and p95 in milliseconds at mistyped word boundaries.

| Language first and text | 43 median | 44 median | 43 p95 | 44 p95 | Rounds with lower p95 on 44 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Portuguese | 1.622 | 1.528 | 9.536 | 9.190 | 2 of 4 |
| English | 1.097 | 0.818 | 6.525 | 6.103 | 3 of 4 |

Portuguese p95 overlapped substantially. No claim of a consistent improvement on device or a comparison with Apple's keyboard follows from this test.

The static site transferred 50,076 to 50,084 HTTP bytes on initial load in Chrome, five bytes above 43 at the two common widths. Both the request and response counts are included. The 16 combinations of locale, theme and width (375, 390, 768 and 1440) recorded zero shifts with or without recent interaction. Keyboard corrections use no network service.

### Recorded swipes

| First language | English recordings | Top 1 | Top 3 | Empty | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| English | 500 | 84.2% | 92.2% | 0% | 4.9 ms | 9.6 ms |
| Portuguese | 500 | 73.6% | 88.2% | 0% | 5.2 ms | 10.7 ms |

With English first, 43 had 84.4% top 1 and 92.0% top 3. The newer decoder lost one first choice and gained one top-three match. All 500 recordings remained in scope. These recordings cannot measure Portuguese swipe accuracy.

### First use after losing the cache

The recovery test waits one second after a memory warning, checks the available memory, then gives the keyboard two seconds to offer “português” for “porutgues”. The first two candidates missed that second deadline on CI. Moving the cache write out of the way was insufficient. Both indexes still had to be built.

Each comparison below uses the same 216,668 entries. The simulator ran unoptimized Swift to reproduce the test configuration. Within one process, the median of three cold builds fell from 1.335 s to 0.688 s when the two languages could build concurrently. In a separate trial, starting a new process for each build gave the following medians over three runs per variant.

| Cold construction | Elapsed | Peak process RSS |
| --- | ---: | ---: |
| Sequential | 1.348 s | 59,113,472 bytes |
| Concurrent | 0.746 s | 60,784,640 bytes |

The extra peak was 1.59 MiB. Below 64 MiB of reported headroom the keyboard builds one language at a time. Cached loads still map the file. On the Mac, the index fixture measured 19,787,520 bytes of additional heap for the built index and 145,472 for the mapped one. This comparison excludes mapped pages and does not measure the whole app.

## 0.15.1 (build 41) — integrated results (#33 + #45 + #46, 2026-12-31)

Build 41 combines #33 (`f3a641c`), #45 (`0cd48a6`, including the memory-mapped index from #36) and #46 (`9ddd425`). The integrated replay ran at `ce5523e` on an iPhone 18 Pro simulator with iOS 27.3. After `b08fdd8`, #45 changed only its changelog entry.

### Results after integration

The replay preserved all 210 correct Portuguese words and 221 correct English words with either language first. That held for both versions of the iOS Portuguese dictionary and for simulated typing. On the 30 Portuguese inputs with a missing accent, it restored 22 automatically and offered the other 8. The old dictionary restored 23 and offered 7.

In the table, “unchanged” includes cases where a tap would have applied the right suggestion. “Wrong” means Space would have inserted a different word. The first three rows cover the same 128 single slips. The noisy taps use a separate sample.

| Input and first language | Trials | Corrected | Unchanged | Wrong |
| --- | ---: | ---: | ---: | ---: |
| Portuguese, PT first, normal | 128 | 113 | 12 | 3 |
| Portuguese, PT first, old dictionary | 128 | 114 | 11 | 3 |
| Portuguese, PT first, typed | 128 | 108 | 20 | 0 |
| Portuguese, EN first, typed | 128 | 107 | 21 | 0 |
| English, either priority, typed | 115 | 104 | 8 | 3 |
| Portuguese, PT first, noisy taps | 77 | 58 | 19 | 0 |
| English, EN first, noisy taps | 100 | 79 | 19 | 2 |

Other errors are harder. With Portuguese first, typing two slips in a word led to 7 correct replacements, 56 unchanged mistakes and 7 wrong replacements in 70 trials. Omitting the last letter led to 39 correct, 85 unchanged and 4 wrong in 128 trials.

- For 17,847 Portuguese spellings stripped of accents, PT first restored 15,682, offered 2,123 and changed 25 to another word. EN first restored 15,341, offered 2,417 and changed 37 to another word.
- Both priorities marked `meu pais` for correction to `meu país` and preserved `meus pais`, `ele mascara`, `no audio` and `oque`. Only PT first corrected `no cafe` automatically. Centered taps kept all five unknown names intact in both priorities. The UIKit test also kept `fadil` when Space followed centered touches. With no touch coordinates, `--strip` marked `fadil` for replacement with `fácil` in both priorities.
- Of 500 recorded English swipes, 84.6% ranked first, 92.0% ranked in the first three and none returned an empty result. The median was 13.4 ms and p95 was 28.4 ms. Accuracy matched #46. The slower time was measured in a separate run, without a paired baseline.
- Typed timings cover the suggestion engine at the word boundary. For PT first the median was 1.041 ms and p95 was 6.999 ms per traced typo.

Physical iPhone typing, latency, memory, microphone routing and system 26 remain unverified.

### Before integration

The following measurements compare #46 (`2e9cbc2`) with the 0.13.0 keyboard at `0495ebf` on the same simulator model and OS version.

| Metric | Baseline (`0495ebf`) | Branch (`t3/improve-ptbr-dictionary`) |
| --- | --- | --- |
| `Lexicon-pt_br.txt` words (2 deterministic runs, SHA-256 `a22b3bd6...`) | 112,425 | 112,407 (24 added, 42 removed and 6 capitalization changes). All 30,300 English entries are unchanged. |
| Normal replay (`pt text, pt first`) `correct` / `no accent` / `slip` | 100.0% / 63.3% / 87.5% (5 wrong) | **100.0% / 73.3% / 88.3% (3 wrong)** |
| Old-dict replay (`pt text, pt first`) `correct` / `no accent` / `slip` | — | **100.0% / 76.7% / 89.1% (3 wrong)** |
| Typed replay (`pt text, pt first`) `first letter` / `no accent` / `slip` | 80.5% / 63.3% / 78.1% | **93.0% / 73.3% / 84.4% (0 wrong)** |
| Normal / Old / Typed `correct` on all 4 priority rows (`pt/pt`, `pt/en`, `en/en`, `en/pt`) | 100.0% | **100.0% (0 wrong)** |
| Noisy taps (`sigma=0.30`, `pt` 77 trials / `en` 100 trials) | pt 75.3% / 0 wrong; en 79.0% / 2 wrong; 0/5 dead-center | **pt 75.3% / 0 wrong; en 79.0% / 2 wrong; 0/5 dead-center** |
| Swipe holdout (500 recorded strokes) | 84.6% top-1, 92.0% top-3, 0.0% empty (8.4 ms med, 15.5 ms p95) | **84.6% top-1, 92.0% top-3, 0.0% empty (6.5 ms med, 11.7 ms p95)** |
| `--accents` (17,847 unaccented PT words) | pt 15,652 / 25 wrong; en 15,337 / 38 wrong (build 35, 17,845 words) | **pt 15,682 / 25 wrong; en 15,341 / 37 wrong** |
| Bilingual `--strip` controls | Missed `irmã`, `vídeo`, `câmera`, `sofá`, `café`, `áudio`, `é`, `está`, `país`, `avó`, `tão`, `cadê`; `amga→amgs*`; `famila→Camila*` | **All positive PT controls restore; `ele mascara`, `no audio`, `oque`, `sla`, `qnd`, `meus pais`, `amga` stay literal** |

The count excludes the separate list of blocked terms. A case-sensitive comparison gives 30 new spellings and 48 removed spellings. Six pairs refer to the same abbreviations (`AVC`, `DJ`, `HD`, `QG`, `TPM` and `UTI`). The 108 terms newly marked `?` still count as entries.

## 0.14.1 (build 39)

A SwiftUI sizing check with a 17 pt font compared the empty and filled practice field messages in Portuguese and English. At widths of 246 and 300 pt, the original label shrank from 40 to 20 pt. Measuring both states kept the row at 40 pt. At 600 pt both states stayed at 20 pt. This measured the SwiftUI layout on Mac. The iOS suite separately checks hit testing on the keyboard at 320, 440 and 852 pt.

## 0.14.0 (build 38)

The [implementation record](../plans/011-implementation.md) separates unchanged mistakes from wrong replacements, reports swipe results by language priority and explains which experiments remain disabled. These timings measure the engine. Screen and host timings still need a physical device.

## Touch autocorrect, fluidity and lookup speed (build 35, source 0.13.0)

Measured on December 28, 2026 on an M5 Pro Mac (shared with other agent workloads, `loadavg` varying from ~20 to ~500 during measurement) and an iPhone 18 Pro simulator (`45E686C2-B01C-4022-8B55-DE344866A9EF`, iOS 27.3, Xcode 27.3). No physical iPhone finger input, physical keyboard memory or physical extension microphone was tested.

### Exact equivalence of indexed lookups

A standalone `-O` differential verifier (`VerifyExact` during this work, mirrored permanently in `Tests/SussurroCoreTests/RankedWordsIndexTests.swift`) compared `WordBeamIndex.match` (both `anyAccent` false and true), `completions(limit: 8)` and ordered `neighbors` against the original brute-force linear `scan` algorithm on the shipped `Lexicon-pt_br.txt` and `Lexicon-en.txt`: **23,663 / 23,663 checks matched with 0 differences** (12,000 match, 6,000 completion, 5,663 ordered neighbor checks).

### Engine thread CPU (`CLOCK_THREAD_CPUTIME_ID`, synthetic checker)

A synthetic in-memory `KeyboardSpellChecking` stub (identical `validPerKey` ≈ 6.20 and `guessPerKey` ≈ 0.27 for `HEAD` and build 35, so speedups do not come from making fewer checker calls) ran interleaved `HEAD` (`63959d4`) and build 35 pairs with identical pre-shuffled contexts. Results on this shared host vary with external load/cache pressure; medians across 6-pair runs were consistently **~43–48× mean**, **~43–47× p50** and **~49–55× p95**, and quiet-window pairs exceeded **50× mean** (best single pair **57.9× mean / 53.7× p50 / 70.3× p95**). The six-pair run before the final release fixes measured the following times.

| Metric (thread CPU per key) | `HEAD` (`63959d4`) | Build 35 | Median paired ratio |
| --- | ---: | ---: | ---: |
| Mean | 563.6 µs (range 546.6–587.7 µs) | 13.46 µs (range 11.50–13.67 µs) | **43.7×** (pairs 40.6×–49.0×) |
| Median (`p50`) | 524.5 µs | 12.71 µs | **43.1×** |
| 95th percentile (`p95`) | 1,209 µs | 26.17 µs | **49.1×** (pairs 44.2×–54.1×) |

A single uniform **50× median speedup is NOT established on mean and `p50` on this shared host**; `p95` exceeds 50× in most pairs and reaches 49–55× on medians. Cold lexicon index build CPU measured separately in the same harness was **~25 ms** (median 25.4 ms) for build 35 (`loadCPUms`, background load) versus ~4.7 ms for `HEAD`'s unindexed `RankedWords`. Steady physical footprint delta for loading both indexed lists in this benchmark was **~25 MB** over `HEAD`'s `RankedWords` (~0.5 MB); shared `Task` caching means one copy per process rather than per controller.

### Simulator replay with real `UITextChecker` (`replay.py` on 400 unseen Tatoeba sentences per language)

| Metric | Baseline (`HEAD` before changes) | Build 35 |
| --- | ---: | ---: |
| Holdout `right` and `wrong` auto-replacement rates/counts (all 9 classes × 4 language/priority rows) | Baseline | **Identical on every row** for both modern and `--state old` dictionaries |
| Holdout `letters saved` (pt/pt, pt/en, en/en, en/pt) | 36.8%, 36.3%, 40.2%, 39.8% (modern); 36.8%, 36.2% (old) | Modern: **36.9%, 36.3%, 40.6%, 40.1%**; Old: **36.8%, 36.3%** (slightly higher or equal; system completions now active in replay bridge) |
| Accent class (`--accents`, 17,845 unaccented forms) | pt: 15,652 restored, 2,149 offered, 25 wrong; en: 15,337, 2,419, 38 | **Identical** (pt 15,652 / 2,149 / 25; en 15,337 / 2,419 / 38) |
| Simulator per-key time, pt text pt first (median / p95) | 0.50 ms / 8.6 ms | **0.04 ms / 1.5 ms** |
| Simulator per-key time, pt text en first (median / p95) | 0.50 ms / 8.2 ms | **0.04 ms / 1.4 ms** |
| Simulator per-key time, en text en first (median / p95) | 0.69 ms / 8.2 ms | **0.06 ms / 1.7 ms** |
| Simulator per-key time, en text pt first (median / p95) | 0.69 ms / 8.6 ms | **0.06 ms / 1.7 ms** |

Replay runs use `Scripts/keyboard-replay/replay.py` (plus `--taps`); it exercises `suggestions` directly with the system checker rather than UIKit touch routing. `SystemSpelling` in the replay now implements `completions` with the exact `UITextChecker.completions` call used by the shipped UIKit bridge, so system completions participate when list matches leave a slot free. With that fuller bridge, strip `offered` rates shift on some rows (13 cells differ in `offered`, e.g. pt text, pt first no last letter: 59.4%→59.5%, pt text, pt first short slip: 5.3%→5.1%, pt text, pt first slip: 3.7%→3.5%, pt text, pt first swapped start: 2.7%→2.6%), and letters-saved rose slightly on three rows; **`right` and `wrong` auto-replacement counts/rates are identical to baseline on every class** (both dictionary states). On a load spike run earlier in the day the same holdout read 0.04 ms median / 1.4 ms p95; treat sub-0.1 ms medians on the simulator as host-cache sensitive, while per-class accuracy counts were invariant.

### Synthetic Gaussian tap replay (`replay.py --taps`)

Seeded Box–Muller Gaussian tap offsets (`σ = 0.30` key pitch) around intended key centers derive both the letter the key plane writes (nearest key center to each tap) and the `TouchTrace` points. Classic (no trace) and touch-enabled `suggestions` are compared on the **same** trials (`touchTrace` is supplied directly to the engine as on full passes):

| Language | Trials | Classic right / offered / wrong | Touch right / offered / wrong | Touch-only right / classic-only right | Dead-center unknown name rewrites |
| --- | ---: | --- | --- | ---: | ---: |
| Portuguese | 730 | 59.6% (435) / 1.5% / 5.2% (38) | **59.3% (433)** / **30.1%** / **1.1% (8)** | 127 / 129 | **0 / 5** |
| English | 849 | 60.4% (513) / 0.8% / 4.4% (37) | **61.1% (519)** / **24.9%** / **0.5% (4)** | 130 / 124 | **0 / 5** |

Traced missing-ending coverage (1,086 pt and 1,222 en words with last letter dropped) matched classic exactly (230 and 364 right in both). On a separate synthetic block of accented words typed at noisy base letters (`σ = 0.22` pitch), touch full-pass replacement right counts were slightly below classic (pt 217 vs 224 of 591; en 48 vs 64 of 258), and touch wrong auto-rewrites overall were 4.5–5× lower than classic. Recorded swipe replay (`Scripts/keyboard-replay/swipes.py`) is unchanged: **500 swipes, 84.6% first, 92.0% top-3, 0.0% empty**.

### Automated gates

- `./init.sh check`: passed **262 tests in 37 suites** on `f44612f`, all 15 TLA+ `everystate` models and trace conformance, and the `@unchecked Sendable` / `SUSSURRO_DIAGNOSTICS` checks.
- iPhone 18 Pro simulator (`xcodebuild test`, CI filter `SussurroIOSTests` excluding `phase0DeviceTelemetryAndBenchmarks()`, `-parallel-testing-enabled NO`): **46 passed, 0 failed** locally on `f44612f`, including the four new UIKit tests (`borderTapsFixMultiSubstitutionTyposEndToEnd`, `deadCenterTapsDoNotAutoRewriteUnknownNamesInUIKit`, `doubleSpaceDoesNotInsertPeriodInURLOrEmailFields`, `repeatedRevertsPersistPairRejectionAndRespectPrivacy`).
- Two GitHub runs on `f44612f` timed out waiting for the pending word after a memory warning. The recovery test now checks the memory probe and the resulting suggestion separately. It also verifies the host keeps the original word until Space.
- Unoptimized (`-Onone`) full lexicon index build measured **~0.75–1.0 s CPU** locally (versus ~2.9 s before the raw-pointer/packed-key build rewrite), and `KeyboardLexicon.load` shares one detached `userInitiated` task per bundle path per process so multiple controllers do not rebuild indexes concurrently.

**Known limits.** Synthetic Gaussian taps and UIKit proxy tests do not establish real finger behavior on a physical iPhone. Physical keyboard extension Jetsam headroom with the ~25 MB index, physical microphone routing and device latency at 120 Hz remain unmeasured. Spatial decoding runs on Space/pause only, and touch `automatic` gates are intentionally conservative, so multi-substitution border slips that fail those gates stay as typed or as tappable alternatives. The 0.12.2 web-field limits below are unchanged.

## Swipes and typing in build 31

Measured on December 23 and 24, 2026 for version 0.12.0, on an M5 Pro Mac and in an iPhone 18 Pro simulator with iOS 27.3. The recorded swipes come from other people's phones. No finger touched a physical iPhone with this build.

### Recorded swipes

Both versions decoded the same strokes, moved key by key onto the layout of an iPhone 18 Pro Max. [How We Swipe](https://osf.io/sj67f/) has English swipes from 1,338 people. The weights were fitted on about 70% of them, and the table uses the others. The second set is the test part of [swipe.futo.org](https://huggingface.co/datasets/futo-org/swipe.futo.org), which played no part in the fitting. Only words that both versions know count.

| | How We Swipe, 7,124 swipes by 402 people | FUTO, 7,340 swipes by 103 people |
| --- | ---: | ---: |
| Nothing inserted | 22.6% → 0.0% | 12.8% → 0.0% |
| Right word inserted | 52.4% → 82.2% | 60.8% → 88.7% |
| Right word inserted or on the strip | 62.0% → 91.6% | 72.6% → 97.0% |

The old decoder rejected a word when one point of the stroke was too far from its ideal line, and it only considered words that began and ended on the keys next to the finger. “Flamengo” often failed both tests. The new one scores those distances instead. See [how it works](ios-architecture.md#swipe-typing).

One swipe takes 9 ms of processor time on the Mac (95th percentile 15 to 16 ms). An iPhone was not measured.

`python3 Scripts/keyboard-replay/swipes.py` decodes 500 of the unseen strokes with the code and lists in the repository. The right word comes first for 84.6% and among three for 92.0%. No stroke comes back empty.

### Swipes in Portuguese

Both sets are in English. They cannot show whether “você” works, because no key has an accent. Nobody has published Portuguese swipes, so this check draws a stroke for each of the 3,000 most common words. The strokes miss their keys by as much as the recorded ones do.

| | Words | Strokes per word | Right word first | Among three |
| --- | ---: | ---: | ---: | ---: |
| No accents | 2,307 | 1 | 87.5% | 98.4% |
| Last letter accented, such as “você” | 54 | 40 | 76.9% | 94.8% |
| Other accents, such as “coração” | 537 | 4 | 89.9% | 98.2% |
| Names, such as “Flamengo” | 102 | 20 | 90.5% | 97.9% |

No stroke came back empty.

### Tap or swipe

Neighboring keys are one key width apart, so a swipe for “as” looks like a tap that slid. The table shows how far the finger got from its first point in recorded swipes for words whose keys all lie next to the first one, in key widths.

| Share of swipes that stay below | 1% | 5% | 10% | 25% | 50% |
| --- | ---: | ---: | ---: | ---: | ---: |
| How We Swipe, 180 swipes | 0.97 | 1.07 | 1.18 | 1.50 | 1.75 |
| FUTO, 201 swipes | 0.83 | 1.02 | 1.13 | 1.35 | 1.60 |

At the start of a word the limit is 0.85 of the way to the next key. Of these swipes, 99.4% and 98.0% go further. In landscape and on an iPad keys are wider than high, so up and down the limit counts in rows. The UIKit test draws a stroke between every pair of neighboring keys on seven screens. A tap that drifts sideways by 0.45 key widths still types its letter.

In build 31 a swipe could not be cancelled. If the finger went up to the suggestions or off the side before it lifted, the keyboard still wrote a word. Since build 32 it writes nothing when the finger lifts more than half a key off the keyboard, and at least 20 points. One of the 500 recorded swipes in the repository ends that far away, a “no” 44 points above the plane.

### In another app

The UIKit tests hand strokes straight to the key plane. This check sends touches through iOS to the installed keyboard in a small test app. It swiped 40 everyday words, such as “reunião”, “amanhã” and “Flamengo”, each with its own errors. All 40 came out right.

The first run of this check lost “obrigado”. iOS had delivered the whole stroke in one slow frame, the word ends on its first key, and the keyboard only looked at the last point. It now looks at every point, and `aSlowFrameLosesNoSwipe` replays the case.

Half of the strokes had to be repeated, because the touch tool sends each one within a few milliseconds. When the Mac is busy, the simulator then drops points before any app gets them and logs `Digitizer event dropped`. That hit 16 strokes. If the lift gets lost too, iOS glues the stroke to the next one, which spoiled four more. Decoded on their own these four give the right word, and glued to the start of the stroke before they give exactly the wrong word that had appeared, such as “confuso” for “obrigado”.

The keyboard reads the text before the cursor to choose spaces, capitals and corrections. A small test keyboard typed, deleted and replaced text in a native field and in a web page, with 10, 40 and 120 ms between keys. Both apps also ran with 60 ms of extra work per change. iOS showed every edit at once, and no older text came back. Only after a cursor movement did the web page show the old place again, for 8 to 27 ms, 65 ms with the extra work and once 280 ms. A key pressed in that time looks at the old place.

The same keyboard corrected “voce” and pressed Return. In one turn iOS joined both, and neither a search field nor a chat field took it as Return. With Return one turn later, both native fields searched or sent in all 20 rounds. A search form and a chat in a web page did so before the corrected word had arrived, in all 20 rounds each. Return now takes the word as typed wherever the key names an action, such as Search, Send, Go, Next or Done.

Space also corrected “12345 voce” in fields with room for ten characters. The native field refused the change as a whole and kept “voce”. A page with `maxlength` took “você” without the space. A page that puts the old text back by script lost the word, as with earlier builds. Build 33 [changed that](#corrections-in-web-pages-build-33).

### Corrections in web pages (build 33)

Measured on December 26, 2026 with a small test keyboard and a web page in an iPhone 18 Pro simulator with iOS 27.3. The page wastes a fixed time after every change. The keyboard types “voce ” 12 times without a break and corrects each one. Build 32 deletes four letters and inserts “você ”. Build 33 deletes one and inserts “ê ”. Every run was made twice.

| Page needs | One key every | Right with build 32 | Right with build 33 |
| ---: | ---: | ---: | ---: |
| 50 ms | 90 ms | 4 and 4 of 12 | 12 and 12 |
| 50 ms | 130 ms | 12 and 12 | 12 and 12 |
| 80 ms | 90 ms | 4 and 4 | 2 and 3 |
| 80 ms | 130 ms | 2 and 5 | 12 and 12 |
| 80 ms | 200 ms | 12 and 12 | 12 and 12 |

The page logged its input events. If it was still busy with the deletions, the next typed letter arrived before the corrected text. So it seems that iOS holds text back after a deletion and sends a letter that comes alone at once. A page that answers at once was right with both builds, even with a key every 40 ms.

The keyboard itself then typed “voce tambem nao vai amanha ” four times into the same page, with a key every 90 ms and swiping and correction on. The test handed each key to the keyboard inside the extension, after the touch handling, in a debug build. Build 33 wrote all 20 words correctly in two runs with 50 ms per change. Build 32 wrote “você também vnão ai amanhã tvocêtambém vanão i amanhã …” in both. On a page that answers at once, both builds were right. Backspace after “você ” brought back “voce” in both.

At 80 ms per change and a key every 90 ms, both edits fail in the table above. The new one got 5 of 24 words right and the old one 8. Such a page probably falls behind while the word is still being typed.

The second test corrects “12345 voce” with Space in a field that holds ten characters:

| Field | Build 32 | Build 33 |
| --- | --- | --- |
| Web page, limit by script | `12345 ` | `12345 voc` |
| Web page, `maxlength` | `12345 você` | `12345 você` |
| Native text field or text view | `12345 voce` | `12345 voce` |

The page never tells the keyboard that it refused the text. Only moving the cursor shows the real one, and that would be visible and slow. Two other ways would have kept “você” in the first row, but they do harm elsewhere. A space sent 16 ms later overtakes the letter on a slow page and splits ordinary words. A space sent as marked text does too, and it puts an eleventh character into native fields with ten.

### Portuguese words

| Words missing from the lists | 0.11.0 | Build 31 |
| --- | ---: | ---: |
| 1,020 everyday words, written down before looking at any list | 194 | 0 |
| Words in 132,373 [shop reviews](https://github.com/americanas-tech/b2w-reviews01) | 4.74% | 2.18% |
| Words in 400 [Tatoeba](https://tatoeba.org) sentences that nobody had read | 3.33% | 0.90% |

Only the last row is independent. The everyday words cover food, football, family, health, work, places and slang, and they showed what was missing. The reviews added a few dozen words too. Of the 2.18% that the reviews still miss, 0.89 points only lack an accent, which Space restores. The rest is mostly misspellings, words typed together and brands.

The Portuguese list grew from 30,644 to 112,425 words, plus 744 vulgar ones that stay hidden (352 before). The English list kept its words and nearly all of their order. It hides 56 more.

### Typing

The replay is the one described [below](#build-29-and-0110-on-the-same-sentences), with 400 sentences per language that nobody had read or used for tuning. Each cell shows 0.11.0, then build 31. “First” is the dictionary the user put first.

| | Portuguese text, Portuguese first | Portuguese text, English first | English text, English first | English text, Portuguese first |
| --- | ---: | ---: | ---: | ---: |
| Letters saved | 36.7% → 37.9% | 35.6% → 37.1% | 41.2% → 41.2% | 40.6% → 40.8% |
| Correct words changed | 1 → 1 of 2,386 | 1 → 1 of 2,386 | 1 → 1 of 2,797 | 1 → 1 of 2,797 |
| Slips fixed | 67.9% → 68.3% | 67.5% → 68.1% | 74.2% → 73.9% | 74.0% → 73.7% |
| Slips with the right word only on the strip | 16.3% → 16.4% | 16.5% → 16.6% | 11.3% → 11.6% | 11.3% → 11.7% |
| Slips that became another wrong word | 183 → 171 of 5,686 | 185 → 171 of 5,686 | 190 → 181 of 4,725 | 194 → 183 of 4,725 |

Corrections are as good as before, although the longer list has more words to confuse. Slips in Portuguese words of three or four letters pay for it: 59.9% are fixed instead of 61.7%, and 34 instead of 29 of 689 become another word. The gain is in the words themselves. Three times as many can be suggested and swiped.

### Whole classes of words

Averages hide a class of words that always fails, so these checks type every word of a class.

- With the iOS dictionaries, none of the 92,869 ordinary Portuguese words became another word. Of 24,010 English ones only “thats”, “whats”, “hows”, “shes” and “theres” changed, because they lack an apostrophe.
- Without the iOS dictionaries all 139,429 entries of both lists stayed, with either language first.
- Of 19,184 names typed in lowercase with Portuguese first, 9 became another word, such as “razer” → “fazer”. With English first it was 2 of 4,432.
- Of 17,845 Portuguese words typed without their accents, Space restores 15,652 and the strip offers 2,149 more. 25 become another word, such as “meis” → “mais”. With English first the numbers are 15,337, 2,419 and 38.
- Neither the lists nor iOS know every diminutive, and “levinho” looks like a slip in “Kevinho”. A listed word therefore vouches for its diminutive. Of 317 diminutives that shoppers wrote and the lists lack, 35 change. Most of those are misspelled, such as “barulinho”. In 0.11.0 it was 106.
- The same goes for feminine forms. Of 15,827 unlisted words in the reviews, 14 change to the other gender, such as “resposto” → “resposta”.
- iOS guesses vulgar words and slurs. The lists now hide 448 more, so a guess cannot show them. They stay as typed.

### Time per key

A letter no longer waits for guesses by iOS. In the replay iOS was asked in the middle of 0.8% of the Portuguese and 1.4% of the English keys, such as “conhecimen”. One answer took 10 to 13 ms of processor time (95th percentile up to 29 ms), which is more than a frame on a 120 Hz screen. The strip now asks after a pause of 150 ms, and Space asks at once. Everything else takes 0.2 to 0.3 ms at the median and 2.5 ms at the 95th percentile on the Mac.

UIKit tests check the other changes to touch handling. A swipe redraws nothing but its trail. A second finger ends the swipe and types its word first. `CADisableMinimumFrameDurationOnPhone` allows 120 Hz in the app and the keyboard. Apple [requires the key](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays) on iPhone, but the rate of a keyboard extension can only be seen on a phone.

### Known limits

- Latency under a real finger, 120 Hz and memory on a physical iPhone remain unmeasured. iOS 26 was not tested.
- The Portuguese swipes are drawn. People in both recorded sets were asked to swipe given words, and everyday swiping is faster and sloppier.
- Phonetic misspellings such as “geito” and “serto” can still become another word. One Backspace restores them.
- Two slips in one word are only fixed when iOS guesses the word.
- A swipe goes where the cursor is when the finger lifts. If the app moves the cursor in between, the word goes to the new place.
- Some fields send on Return although the key does not say so. There the first Return still only corrects the last word, and the second one sends.
- iOS does not tell a keyboard that a web page has refused text. In a full field there, one Backspace after a swipe or a correction can delete letters in front of it. If a script sets the limit instead of `maxlength`, Space can also remove the letters that it corrects. Up to build 32 it removed the whole word.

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

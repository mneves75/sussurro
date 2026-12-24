# Keyboard decoding v2: swipe and bilingual autocorrect

Status: Phase 1 is implemented in 0.12.0 and measured on [recorded strokes](../docs/ios-benchmarks.md#0120-build-31-swipe-typing-on-recorded-strokes). Its phone criterion, Phase 0 and Phase 2 for swipes are open. Proposed on 2026-12-13 after build 17 failed on device. Owner decisions are recorded in §9. The measurements below describe the original baseline. Build 22 added a [bounded typed-word lookup](../docs/ios-architecture.md#bilingual-typing), including “irmaos” and other missing accents. Version 0.11.0 replaced that lookup with [ranked word lists for both languages](../docs/ios-architecture.md#bilingual-typing), checked on held-out sentences. The touch model and sentence context remain separate work.

Swipe failed on the iPhone after two fix rounds (builds 16 and 17), even though every simulator check passed. Those checks drew paths through key centres, which never happens with a real finger. This plan starts from real touches, measures before changing anything, and ships in two stages.

## 0. Evidence

Each line is labelled with its source. **Measured** means reproduced in this repository on 2026-12-13. **Source** means a primary document read for this plan. **Inference** marks a conclusion.

### Symptom on device

- **Reported by Marcus, build 17, iPhone 18 Pro Max (iMarcus).** The trail appears and no text is inserted. Seen in Notes, Messages, Instagram and Slack. Autocorrect also misses accents and neighbouring-key typos, corrects words it should leave alone, and mishandles contractions and informal words.

### Swipe

- **Measured on real gestures.** The [How We Swipe](https://osf.io/sj67f/) dataset (Leiva et al., MobileHCI 2021) has 1,338 users. The OSF API reports an MIT licence with copyright held by the five authors. Its 83,832 accepted English strokes were mapped key-for-key onto the iPhone 18 Pro Max portrait geometry from `SussurroKeyboardLayout`. The first 17,838 shuffled strokes whose word is in `Glide-en.txt` were replayed through the current pipeline.
  - **Mapping.** A plain key-unit mapping left touches lower than key centres by a median 0.10, 0.30 and 0.39–0.54 pitch in rows 1, 2 and 3. The calibrated mapping removes a fitted row-dependent vertical offset (4.95 pt + 7.6 pt per row). This also removes any genuine human downward bias, so it flatters the current decoder.
  - **Reading the results.** Treat each number as a range between the two mappings, not a single value.

| Variant | No result | Top 1 | Top 3 |
| --- | ---: | ---: | ---: |
| Current decoder, plain mapping | **24.0%** | 51.3% | 61.2% |
| Current decoder, calibrated | **16.2%** | 57.8% | 69.2% |
| Calibrated, without the three hard rejections | 0.7% | 62.1% | 76.7% |
| Same, plus a log-rank frequency prior | 0.7% | 69.9% | 80.2% |
| Same, plus the three nearest keys at each end | 0.7% | 70.5% | 82.0% |

  Why the calibrated 16.3% of strokes return nothing, by the labelled word's own first failing guard. The run reports 16.3% here and 16.2% in the variant table; the gap is rounding between two probe runs.

  | Reason the intended word was lost | Share of strokes |
  | --- | ---: |
  | Its first or last letter is not among the 1–2 keys nearest the stroke's start or end, so it never becomes a candidate | 6.2% |
  | A sample is more than 2 pitches from its ideal path (`squared <= 4`) | 4.9% |
  | Mean squared error ≥ 0.64 pitch² | 3.4% |
  | Length ratio outside 0.55–1.6 | 0.9% |
  | Trace length outside 1.25–80 pitches | 0.3% |
  | Lift more than 8 pt outside the key plane | 0.3% |
  | Endpoint more than 0.95 pitch from the word's key | 0.2% |

  With the plain mapping, “not a candidate” rises to 9.5%. Another 25% of strokes insert a wrong word, so the current decoder fails visibly about as often as it fails silently.

  Marcus reported only “nothing inserted”. That fits a loss before decoding as well as these guards. The device cause stays open until Phase 0.

  Reference points:
  - Gboard's English gesture word error rate is 9.2–11.9% ([Ouyang et al. 2017](https://arxiv.org/pdf/1704.03987), Table 1).
  - The SHARK2 baseline on How We Swipe has a 15% word error rate over the top 4 candidates.
- **Measured: words that can never be swiped.** In `trackGlide`, a stroke becomes a swipe only if it reaches a letter more than one row away, or more than 1.25 columns horizontally, from the start key. Because of that rule, 121 Portuguese and 172 English indexed words can never be swiped and commit as their last letter instead.
  - Portuguese examples: de, se, esse, as, oi, ok, vc, dez.
  - English examples: as, was, we, see, saw, try, look, ok.
  - Few in number, but “de”, “se” and “esse” are among the most frequent Portuguese words.
- **Measured on synthetic paths.** These used key-centre via points with Gaussian scatter, B-spline corner cutting, 60 or 120 Hz delivery and the key plane's 3 pt filter.
  - Even with zero scatter, 20% of Portuguese words returned nothing.
  - Portuguese top 1 fell from 32% to 12% as scatter rose from 0 to 0.4 pitch.
  - English top 1 fell from 52% to 20% over the same range.
- **Code.** `KeyboardGlideTests` and the UIKit `GlideTouch` swipes use key-centre polylines with at most a few points of offset. They cannot reach the 2-pitch rejection that dominates on real data. That is why builds 16 and 17 tested green and failed on the phone.
- **Code.** The key plane reads only `touch.location(in:)`. Apple documents that devices gather touches “at rates up to 240 Hz, which is normally higher than the rate that touches are delivered” ([coalescedTouches](https://developer.apple.com/documentation/uikit/uievent/coalescedtouches(for:))). Whether the lost samples matter on the iPhone 18 Pro Max is **not yet measured**.
- **Code.** The decoder uses word frequency only to break exact ties, through bucket order and 1/10,000 score quantisation. It uses no sentence context.
- **Code.** The candidate source is FrequencyWords (OpenSubtitles 2018), 30,000 words per language. The Portuguese index contains unaccented or misspelled forms that a swipe can emit, such as “amanha”, “agua”, “arvore” and “advinha”. It also contains many English names.

### Autocorrect

- **Measured against FrequencyWords `pt_br_50k`** at the pinned revision with a matching checksum.
  - The 100 most frequent accented words make up 12.9% of all Portuguese tokens.
  - The hand table in `KeyboardAutocorrectEngine.portugueseDiacritics` covers 28 of them. It covers 51 of the top 500 and 62 of the top 2,000.
  - Missing examples: é, nós, há, lá, alguém, mãe, ninguém, três, família, história, água, música, razão.
  - The key `"irmoes"` is a typo, so “irmaos” is never corrected.
- **Measured: ambiguous pairs.** The unaccented spelling is itself frequent. The ratio below is plain-spelling frequency over accented frequency:

  | Pair | Ratio |
  | --- | ---: |
  | e / é | 0.85 |
  | nos / nós | 0.86 |
  | esta / está | 0.11 |
  | faca / faça | 0.12 |
  | da / dá | 15 |
  | de / dê | 83 |
  | as / às | 7.6 |
  | tem / têm | 11 |
  | pais / país | 1.3 |

  These need sentence context, not a table entry.
- **Source.** `UITextChecker.guesses` returns “more probable guesses first” ([docs](https://developer.apple.com/documentation/uikit/uitextchecker/guesses(forwordrange:in:language:))). `rankCandidates` re-sorts all guesses by a weighted edit distance and throws that order away. It also uses no frequency and no context.
- **Code.** Context cues are hand-written for nine words (`contextualLocale`).
- **Source.** On a monolingual keyboard, “38% of falsely auto-corrected words are valid in another language” ([Gothe et al. 2021](https://arxiv.org/pdf/2101.03963)). A bilingual validity guard is mandatory.
- **Source.** In Brazilian Portuguese spelling errors, “diacritical marks play a major role” ([Gimenes et al. 2015](https://aclanthology.org/J15-1011/)).
- **Unknown.** We have not confirmed that `UITextChecker` exposes `pt_BR` inside the extension on iMarcus. Build 17's simulator found no Portuguese lexicon. Phase 0 checks it on the device.

## 1. The deeper version

What a senior keyboard engineer would add:

1. **One decoding problem for taps and swipes.** Both compute `P(word | touches, context) ∝ P(touches | word) · P(word | context)`. They should share one lexicon and one language model and differ only in the spatial model.
2. **Raw touches as input, not letters.** Keep each tap's coordinates and score candidates with a touch model ([Bi & Zhai 2013](https://research.google.com/pubs/archive/41644.pdf); [Goodman et al. 2002](https://www.microsoft.com/en-us/research/wp-content/uploads/2016/02/p194-goodman.pdf) reports a 1.67–1.87× error reduction).
3. **Measure before changing.** Build a repeatable offline harness on held-out real data, plus a typing simulator in the style of [Fowler et al. 2015](https://research.google.com/pubs/archive/43272.pdf).
4. **Count failures on the device.** Record reason-coded counters in every field. No text or paths leave the field.
5. **Use Apple's keyboard as an oracle where feasible.** Replay the same synthetic paths into Apple's keyboard and ours in the simulator. Feasibility is unproven; it depends on XCTest's private event synthesis, test target only.

## 2. Raw material

| Material | Licence | Use |
| --- | --- | --- |
| How We Swipe: 83,832 accepted strokes, 1,338 users, English | MIT | Tune on 70% of users, report on the unseen 30% |
| Marcus's opt-in Portuguese, English and mixed traces from the practice field | Owner consent | Held-out by session. Collected in Phase 0 and Phase 2 |
| FrequencyWords `pt_br`/`en` 50k | CC BY-SA 4.0, already attributed | Unigram frequencies. English contractions must be rebuilt because the list splits `don` / `'t` |
| Portuguese and English Wikipedia dumps | CC BY-SA 4.0 | Bigram counts, computed by us |
| Hunspell pt_BR (VERO) | LGPL-3 / MPL | Build-time spelling filter only. Legal check before deriving shipped data |
| Apple's keyboard in the simulator | — | Behavioural oracle, not code |

Excluded:
- brWaC: academic use only.
- FUTO code: non-commercial.
- HeliBoard and OpenBoard: GPL.
- Leipzig: licence not confirmed.
- KeyboardKit: closed source.

The OpenSubtitles raw-text licence for bigrams is not verified. Use Wikipedia until it is.

## 3. Methods

### Swipe decoder

The Stage 1 items ship first; the rest follows in Stage 2.

- **Input.** Use `coalescedTouches(for:)` samples with timestamps.
- **Tap versus swipe.**
  - Decide from travel beyond one key plus speed. FlorisBoard, Apache-2.0, uses `dist > keySize && dist/time > 0.10 dp/ms`.
  - Remove the row and column rule.
  - Re-derive the constants on our key frames.
- **Candidates.**
  - Take the nearest keys at the start and end, as SHARK2 and FlorisBoard do, with distance as a score, not a hard gate.
  - Then prune by path length.
  - Widen the endpoint candidates. Losing the intended word before scoring is the largest measured cause, 6.2–9.5% of strokes.
- **Scoring.**
  - Resample to 64–100 points.
  - Combine a location channel (absolute, pitch-normalised) and a shape channel (scale- and translation-normalised) as Gaussian log-likelihoods ([SHARK2](https://pokristensson.com/pubs/KristenssonZhaiUIST2004.pdf)).
  - Add `λ · log P(word | previous word)`.
  - Tune σ and λ on held-out data.
- **Never drop silently.**
  - A lift outside the plane is clamped, not discarded.
  - If every candidate scores poorly, insert the best one and keep alternatives in the strip. Backspace undoes it, as it does today.
- **Double letters.** Use the extra-loop variant from FlorisBoard for pairs like “pool” and “poll”. Accents fold through NFD.

### Autocorrect

The noisy-channel model shares the swipe decoder's lexicon and language model.

- **Candidates.** Draw them from three sources:
  - A SymSpell-style delete index over the bundled lexicon, edit distance 2 or less (MIT idea).
  - An accent-fold index.
  - `UITextChecker` guesses, keeping their order as a feature.
- **Score.** Sum three terms:
  - A spatial term from the real tap coordinates.
  - Edit costs. Accent edits are nearly free, and AOSP-style costs apply to omission, insertion and transposition. These are ideas only; no GPL code.
  - `λ · log P(candidate | previous word)`.
- **Decision.**
  - Auto-replace on Space only when the margin over the literal clears a tuned threshold.
  - Charge extra for correcting away from a valid word (Ouyang et al. 2017).
  - Never replace a word that is valid in the other language without strong context.
- **Accent restoration.**
  - The fold index plus bigram context replaces `portugueseDiacritics` and `contextualLocale`.
  - This covers é/e, está/esta, nós/nos, dá/da, dê/de, faça/faca, às/as, têm/tem and país/pais in one mechanism.
- **Protected words.** Keep these literal: informal Portuguese (vc, pq, tb, blz, pra, tá, né), English contractions, learned words, personal vocabulary and `UILexicon` names.

### Data and runtime

- **One binary file.** It is memory-mapped and read-only, and its budget is ≤ 15 MB for both languages. It holds:
  - Sorted UTF-8 lexicon.
  - 1-byte quantised log frequency.
  - Fold index.
  - Hashed bigram table with 1-byte log probabilities.
- **Generation.** A pinned, checksummed script like `Scripts/generate_glide_words.py` builds it.
- **Memory.** Apple publishes no extension memory limit (“The memory limits vary from model to model”). Measure resident memory in the extension with Instruments on iMarcus.
- **Latency.** Ouyang et al. give a target of about 20 ms per decode. Measure p95 with `os_signpost` on the device.

## 4. Independent proof

- How We Swipe users never seen during tuning.
- Marcus's held-out Portuguese sessions.
- A blind device list, run on the old and new builds by Marcus: 50 Portuguese, 30 English and 20 mixed phrases, plus 60 swipe words including de, se, esse, oi, as, was and we.
- Where it can be built, Apple's keyboard on identical simulator input.
- The published ranges in §0, as sanity bounds rather than targets.

## 5. Falsification

| If this happens | Then |
| --- | --- |
| Phase 0 device counters show strokes lost before decoding (target or document mismatch, cancellation, keys rebuilt mid-stroke, `glideTarget` nil) | The decoder is not the main cause. Fix the pipeline first |
| The How We Swipe gain does not carry over to Marcus's Portuguese traces | The key-unit mapping or noise assumption is wrong. Tune on Portuguese data |
| `pt_BR` is missing from `UITextChecker` on the device | Autocorrect must not depend on it. The bundled lexicon becomes mandatory, not optional |
| Resident memory or p95 latency exceeds budget on iMarcus | Shrink the bigram table or prune the lexicon before shipping |

## 6. Phases and acceptance criteria

### Phase 0: device diagnosis

Approved: direct Xcode install on iMarcus, no TestFlight.

**Status after build 18 (2026-12-13).**
- The counters, spell-checker probe and practice-field capture are in the source. They compile only with `SUSSURRO_DIAGNOSTICS`, so build 18 ships without them.
- The diagnostic build reached iMarcus. Its log goes to the app group because `idevicesyslog` cannot see the phone over Wi-Fi.
- An XCUITest smoke run stopped after four attempts without reaching the Sussurro keys.
- The guided session and the loss table are still pending. Installing build 18 replaces the diagnostic build, so reinstall it from Xcode before the session.

- **Counters.** Add reason-coded `os_log` counters for every exit after touch-down, with no text or coordinates:
  - not promoted
  - lift outside the plane
  - target changed
  - document changed
  - cancelled
  - keys rebuilt
  - each decoder guard
  - empty result
- **Spell checker.** Log `UITextChecker.availableLanguages` and the `qzxjvkq` health probe for `pt_BR` and `en_US`.
- **Trace capture.**
  - Opt-in and limited to the practice field.
  - Stored locally and leaves the phone only when Marcus exports it.
  - Update AGENTS.md: the “never publish paths” rule keeps holding everywhere else.
- **Guided session (20 minutes).** 100 prompted swipes and 60 prompted typos in Portuguese, English and mixed text.
- **Exit criterion.** A ranked table of loss reasons on the device, and the `pt_BR` availability fact.

### Phase 1: swipe quick wins (Stage 1, first TestFlight after build 18)

**Status in 0.12.0 (2026-12-24).** All changes below are in the source except the last. Phase 0 never produced its loss table, because the guided session on iMarcus has not happened. The owner asked to finish the work without it, so the recorded strokes chose the fixes. On people kept out of the tuning, with aligned rows, no swipe came back empty and 0.9% were taken for taps (limit 1%). The intended word was first in 75.9% (at least 70%) and in three in 88.0% (at least 80%). As recorded, the numbers are 2.9%, 72.2% and 84.8%. The 60-word list on iMarcus is still open.

**Changes:**
- Remove the sample-peak, mean-square and ratio rejections and keep them as score terms.
- Add the log-rank prior.
- Clamp the lift.
- Use the travel-plus-speed promotion rule.
- Read coalesced touches.
- Never return an empty result.
- Fix whatever Phase 0 ranks first.

**Tests:**
- Replace the key-centre-only fixtures with real-shaped paths: a small committed How We Swipe fixture with an MIT notice, plus seeded noisy synthetic paths.
- Add a unit test for each word that could never be swiped.

**Accept when:**
- On held-out How We Swipe users with the calibrated mapping: no result ≤ 1%, top 1 ≥ 70%, top 3 ≥ 80%. The probe already reaches 0.7%, 70.5% and 82.0%.
- Report the plain mapping alongside.
- On iMarcus: zero silent drops across the 60-word list.

### Phase 2: shared decoding core (Stage 2)

**Scope:** the lexicon and bigram binary, the SHARK2 decoder with a language model, the noisy-channel autocorrect with a touch model, and context-aware accent restoration with a bilingual guard.

**Accept when:**
- On held-out How We Swipe users, top 1 ≥ 80%.
- On Marcus's Portuguese sessions, top 1 ≥ 80%.
- Accent restoration is at least 95% correct on unambiguous top-500 accented words.
- At most 2 harmful corrections per 1,000 valid words, in Portuguese, English and mixed sentences.
- p95 decode ≤ 20 ms on iMarcus.
- Measured resident memory stays inside the extension budget.

### Phase 3: personalisation

- Local learned bigrams.
- Anchored key-target resizing ([Gunawardana et al. 2010](https://microsoft.com/en-us/research/wp-content/uploads/2016/02/paper-final.pdf) reports 6–17% fewer keystroke errors).
- Only after Phase 2 metrics are stable.

## 7. Constraints carried forward

- **Strict concurrency.** No `@unchecked Sendable`. The binary loads off the main actor, like `GlideVocabulary.readIndexes`.
- **TLA+ models.** None of the seven models mentions glide promotion today. If Phase 1 changes when a touch commits, check `KeyboardInteraction` and `KeyboardPlane` against their Swift traces with `everystate conform`.
- **Attribution.** New CC BY-SA and MIT material goes in About and THIRD_PARTY_NOTICES.md.
- **Release gates.** The `mneves-security` waiver ended with build 17. Every later build runs the full gate.

## 8. In hindsight

The first swipe build should have shipped with the real-data harness and device counters. Green tests on key-centre paths proved nothing about fingers. Taps and swipes should have shared one lexicon and language model from the start, instead of a subtitle word list for swipes and a 70-entry table for accents.

## 9. Owner decisions (2026-12-13)

- **Swipe.** Two stages: quick wins first, then the shared decoder.
- **Autocorrect.** Apple-like: replace on Space when confident, with one-Backspace undo.
- **Error classes to fix.** All four: missing accents, uncorrected neighbouring keys, unwanted corrections, and contractions or informal words.
- **Size.** Up to 15 MB more in the app.
- **Diagnosis.** A guided session on iMarcus through a direct Xcode install.
- **Trace capture.** Opt-in, local only, practice field only.

## Reproduce the measurements

- **Scripts and outputs.** The probe sources and outputs live in `/Volumes/MARCUS_S7/ARCHIVE/dev-scratch/sussurro/how-we-swipe/probe/`.
- **Dataset.**
  - `raw/swipelogs.zip` from `https://osf.io/download/x4yjn/` (69,925,564 bytes).
  - It is mapped to iPhone geometry by `probe/hws_extract.py`, which writes `strokes-ios.tsv`.
  - The Swift probes ran in `swift test -c release` and were not committed.
  - `ZZGlideTargetProbe.swift` holds the target-word attribution and the mapping calibration.
  - `ZZGlideRealProbe-calibrated.swift` holds the variant table. Set the 4.95 pt + 7.6 pt per row offset to zero for the plain mapping, whose output is in `glide-real-replay.txt`. Its guard breakdown keeps the worst guard across all candidates, not the intended word's, so use `glide-target-replay-*.txt` for attribution.

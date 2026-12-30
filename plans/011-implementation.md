# Keyboard and dictation changes

This is the implementation record for [plan 011](011-hex-keyboard-dictation.md). The [comparison](011-hex-source-review.md) and [baseline](011-hex-replay.md) describe the starting point. Sussurro uses its own controls, dictionaries, recordings and examples. Nothing here requires export of typing logs.

## What changed

| Journey | Behavior | How to check it |
| --- | --- | --- |
| Dictate into a field | Save the final transcript before requesting an insertion. A confirmed, unchanged destination can accept the result immediately. A different destination gets a single-use **Inserir aqui** action for 12 seconds. Missing identity, a selection or a protected target leaves the result in History. The keyboard leaves the clipboard alone. | Dictate a phrase, change fields during recognition, then change fields again. No second field should receive text without a fresh tap. Test search and email separately from secure input. |
| Watch local speech | A fixed strip presents recording state and a dotted meter. The full keyboard can show a settled prefix and tentative tail over disabled keys. Cancel, Stop, keyboard size and the system area stay in place. Compact and warm-host capture use levels and status only. | In a Debug build, enable the local preview in keyboard settings. Use an installed speech locale, full keyboard and an ordinary field. Cancel midway. No partial should reach the app or History. |
| Type a new word | A plausible, actually tapped word followed by Space waits in memory until the next typed word confirms the same document, surrounding text and separator. Three different sessions promote it. Undo, stale data and a rejected separator discard the observation. | Type a made-up word followed by Space. Undo the Space, or change the document. Compare the pending count against a genuinely accepted word followed by another. |
| Review learning | Open **Aprendizado** from Keyboard or Dictation. Search words and active directional rejections, restore one suggestion, forget a word, transfer a spelling deliberately, or erase learning. Switching off learning keeps review available. | Reject one correction twice. Removing that pair must leave the opposite direction and other words alone, even with the keyboard open. Check the standard dictionary and opt-in prediction separately. |
| Practice | Typing, Full Access and delivered dictation have separate evidence. A short-lived random receipt connects the practice view and keyboard. Optional calibration adjusts decoder evidence only inside practice. | Type or paste in practice. This must not earn a dictation checkmark. Dictate and confirm the field received the result. Reset calibration before comparing a second session. |
| Revise speech | Transcript detail offers a comparison before replacing a transcript. The save checks the original again. Vocabulary changes show scope, conflicts, skipped and duplicate entries before saving. | Delete the entry through another store while the comparison is open. Accept must fail without recreating it. Cancel an import and check the original spelling. |
| Dictate on Mac | Capture available Accessibility field and window identity, recheck before delivery, submit and observation. An input loss saves recoverable speech to History. The preview uses overlapping windows of at most 15 seconds. Final recognition receives the full recording. | Change fields inside one application before paste and during the submit delay. Verify no stray Return, no correction learned in the other field and no overwrite of a newer clipboard. Test input loss and rapid restart. |

## Experiments and decisions

The preview is internally gated. Its consumer gets the same validated, bounded audio slices that go to recovery, with at most 12 queued slices. No keyboard code requests a speech model download. The preview stops on overload or loss of eligibility. Slow cancellation suppresses model loads while the old analyzer is still present. Both the original and current preferences must permit Companion processing. A successful local save remains independent of preview text.

The optional calibration profile stores aggregate offsets, spread and count for a layout. Confidence starts at 20 samples, adjustments are capped at 0.15 of a key pitch, and centered points stay fixed. The profile expires after 30 days of inactivity. This experiment needs fresh participants before wider use. Normal keyboard use does not enable it.

**Practice feedback is voluntary.** In **Aprendizado → Avaliar um ditado de teste**, every received dictation starts unconfirmed. The user may mark the most recent delivery as kept or edited once. The view shows counts against total practice deliveries, and clearing or leaving drops the counters. The saved dictation still belongs to History. Other apps provide no such feedback. Calibration shows the average direction for the most recent layout only when its adjustment has enough evidence.

**When automatic delivery is unsafe.** A saved dictation stays in History. A generated reply has no History entry. With a selection or a cursor inside a word, an otherwise eligible field offers an explicit local Copy action. The action checks the same document again and expires after 12 seconds. A sensitive destination cannot receive it. Build 38 gives explicit copies a two-minute local clipboard expiry. On Mac, a same-device restart has the remaining 120 ms drain budget to finish. An unresolved route keeps the result in History, even if the input was just changing profiles. Confirmed words in a sliding Mac preview carry over only at a unique overlap of at least two words. A failed match can reset the displayed prefix. Final recognition keeps all samples.

### Recorded swipes

Each row replays the same 500 English finger paths using real key centers. There were zero out-of-vocabulary paths. Times are desktop decoder measurements. The test does not include UIKit or host acknowledgement.

| Language cost | First language | Top 1 | Top 3 | Empty | Median | p95 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Fixed | EN | 84.6% | 92.0% | 0% | 4.8 ms | 8.7 ms |
| Fixed | PT | 74.0% | 87.2% | 0% | 6.0 ms | 11.1 ms |
| Geometry experiment | EN | 84.8% | 92.0% | 0% | 5.1 ms | 9.2 ms |
| Geometry experiment | PT | 74.6% | 87.4% | 0% | 5.2 ms | 9.4 ms |

The top-1 difference fell from 10.6 to 10.2 points. The target is 5.3 or less. Keep the fixed policy. A single run on a shared Mac cannot establish a timing improvement. A consented PT-BR sample with real device coordinates, split by participant, is still required.

The separate `--timing` trial accepts optional `x,y,seconds` samples in a private replay file. It can reorder equivalent paths for single and doubled letters if a dwell or a small return loop supports the doubled letter. It never expands the three candidates. Missing, nonfinite or unordered timestamps keep the geometry result. The bundled corpus has no timestamps. It can verify fallback behavior only.

### Completion ranking

The [phrase generator](../Scripts/generate_glide_words.py) builds a read-only table of 89 pairs from two original synthetic phrase lists. It stores 1,408 UTF-8 bytes of pair data before Swift collection overhead. The separate [evaluation sentences](../Scripts/keyboard-replay/completion-holdout) never feed generation. The trials rotate execution order. Retrieval, casing, eligibility and both tap slots are counted separately. Space must agree with the baseline on every evaluated input. Intervals resample whole sentences 2,000 times per configuration.

These are opt-in comparisons in Debug builds. Production keeps the existing ordering. On matching modern dictionaries, the wider retrieval step gained 1.20 points for PT and 0.93 points for EN. Neither reached 3 points. Each cell below counts the first choice over all prefixes. Interval endpoints express the difference between expanded retrieval and baseline in percentage points. The split trial also rescued six additional joined Portuguese word pairs as tap-only suggestions. It changed no first-choice counts.

| System | Text / priority | Prefixes | Baseline | Reorder | Retrieve | Offered, baseline → retrieve | 95% interval |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| modern | EN / EN | 755 | 301 | 304 | 308 | 392 → 396 | 0.26 to 1.81 |
| modern | EN / PT | 755 | 296 | 299 | 303 | 386 → 390 | 0.26 to 1.81 |
| modern | PT / EN | 747 | 188 | 189 | 197 | 272 → 280 | 0.14 to 2.73 |
| modern | PT / PT | 747 | 197 | 198 | 206 | 287 → 295 | 0.14 to 2.73 |
| none | EN / EN | 755 | 296 | 299 | 303 | 392 → 396 | 0.26 to 1.81 |
| none | EN / PT | 755 | 292 | 295 | 299 | 386 → 390 | 0.26 to 1.81 |
| none | PT / EN | 747 | 189 | 190 | 198 | 270 → 278 | 0.14 to 2.73 |
| none | PT / PT | 747 | 198 | 199 | 207 | 285 → 293 | 0.14 to 2.73 |
| old | EN / EN | 755 | 301 | 304 | 308 | 392 → 396 | 0.26 to 1.81 |
| old | EN / PT | 755 | 296 | 299 | 303 | 386 → 390 | 0.26 to 1.81 |
| old | PT / EN | 747 | 188 | 189 | 197 | 271 → 279 | 0.14 to 2.73 |
| old | PT / PT | 747 | 197 | 198 | 206 | 286 → 294 | 0.14 to 2.73 |

For matching modern dictionaries the PT target was in the original lookup on 427 prefixes, retained its shape on 427 and survived filtering on 426. Expanding the lookup reached 518. The EN figures were 517, 517, 515 and 602. The holdout contains 48 synthetic sentences from a single development effort. The intervals do not establish generalization across writers.

### Existing typing controls

Each centered-tap run preserved all 210 correct Portuguese examples or 221 correct English examples. Under matching modern settings, 808 of 1,221 synthetic errors were fixed, 398 stayed untouched and 15 became the wrong word. The times measure a word boundary in the engine. They exclude rendering and host acknowledgement.

| System | Text / priority | Mistakes | Fixed | Untouched | Wrong | p95 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| modern | EN / EN | 582 | 417 | 159 | 6 | 5.150 ms |
| modern | EN / PT | 582 | 417 | 159 | 6 | 5.354 ms |
| modern | PT / EN | 639 | 390 | 240 | 9 | 6.355 ms |
| modern | PT / PT | 639 | 391 | 239 | 9 | 6.524 ms |
| old | EN / EN | 582 | 417 | 159 | 6 | 4.110 ms |
| old | EN / PT | 582 | 417 | 159 | 6 | 4.217 ms |
| old | PT / EN | 639 | 392 | 238 | 9 | 4.958 ms |
| old | PT / PT | 639 | 393 | 237 | 9 | 5.118 ms |

With noisy taps, PT scored 58 correct, 19 untouched and zero wrong out of 77. EN scored 79 correct, 19 untouched and two wrong out of 100. All ten centered-name controls survived. Of 17,845 Portuguese accent cases, 25 still became a different word with PT first and 38 with EN first. These are pre-existing misses. Nothing in this work expands automatic correction.

## Reproduction

Use a booted simulator, a staged model and the project commands in [the test guide](../AGENTS.md). Run expensive steps separately under the host test lock. Native and simulator gates must count actual passing cases. Run the negative artifact tests before inspecting the host bundle.

```sh
python3 Scripts/generate_glide_words.py --completion-pairs
for state in modern old none; do
  agent-test-lock -- python3 Scripts/keyboard-replay/replay.py Scripts/keyboard-replay/completion-holdout --completions --state "$state" || exit 1
done
for priority in pt en; do
  agent-test-lock -- python3 Scripts/keyboard-replay/swipes.py --first "$priority" || exit 1
  SUSSURRO_GLIDE_GEOMETRY=1 agent-test-lock -- python3 Scripts/keyboard-replay/swipes.py --first "$priority" || exit 1
done
agent-test-lock -- python3 Scripts/keyboard-replay/swipes.py --timing
python3 Scripts/test_audit_ios_app.py
node --test Scripts/site_targets.test.mjs
python3 Scripts/audit_ios_app.py "$SIMULATOR_APP"
python3 Scripts/audit_ios_app.py --app-store "$EXPORTED_APP"
```

The signed extension must contain its expected resources and match the host version. Repeat the audit on an exported app before distribution. No distribution or update of public demo videos is part of this change.

## Local verification

These pre-release checks ran against 0.13.0 (36) with Xcode 27. The project version and installed Mac application were unchanged.

| Check | Result |
| --- | --- |
| `./init.sh check` | Exit 0. Swift Testing reported 288 tests in 45 suites. Vocabulary replay, both language priorities without system spelling, Brazilian accents, interrupted speech and the overlapping preview all passed. The concurrency check and the positive and negative trace checks passed. |
| `./init.sh check-models` | Exit 0. Four live Kirinki and Cohere Core ML cases passed, including spoken corrections. The archive installation case skipped because its optional ZIP was absent. Cohere Metal had no weights at the expected location. |
| `xcodebuild test` on iPhone 18 Pro, iOS 27.3 simulator | Exit 0. The result bundle summary read `Passed 61 Failed 0`. Only the physical-device telemetry benchmark was excluded. The harness logged UIKit appearance-transition warnings while presenting synthetic controllers. |
| App and site checks | Five Python artifact checks and two Node site tests passed. The simulator host and embedded keyboard passed signature, resource, version and diagnostics checks. `INSTALL_APPS=0 ./Scripts/package_app.sh release` exited 0 and verified the local Mac bundle with strict signing checks. |

The rejected-Space test lets the simulated web page accept the letters before enforcing its length limit. A real Space touch appears in the proxy, then disappears when the page replies. The learning count stays zero. The accepted separator and next word do count. A second field change invalidates a saved-dictation offer. The suite also covered slow hosts, one-Backspace undo, current WebKit audio, a stalled recognizer and late preview callbacks.

We inspected 48 simulator images, including first and last emoji rows, letter and symbol layouts, light → dark → light in one field and nine preview fixtures at 320, 440 and 852 points. The timer starts at `0:00`. A window-backed test verifies the actual text size. At the largest size the newest line stays visible while earlier text fades at the top. These are synthetic levels and transcripts.

The site ran in Chrome at 375, 390, 768 and 1,440 points, in Portuguese and English with both themes. All 16 scenarios passed with zero layout shifts, including shifts after recent input. The checks included cancellation outside the visible frame, the displayed dependency revision (`6a63cfa`), localized film downloads and links to install the app. All 15 formal models exhausted their queues with 5,082 distinct states. The change to interrupted dictation adds 40 of those states.

The timing experiment passed its synthetic pause, loop and malformed timestamp checks. With the untimed 500-stroke English corpus and English first it preserved 84.6% top 1, 92.0% top 3 and 0% empty (p95 11.5 ms in this run). That extra run measures the fallback path only.

## Device-only acceptance

Before distribution, verify the first paste and delayed Return in native, Chromium and Electron applications using two fields in the same window. Check macOS accessibility permissions, switching focus during recognition, clipboard changes and the correction observer against real controls. Verify the exported iOS bundle separately.

In an instrumented, non-archived build, use synthetic text in a native field and a busy web view. Inspect the in-memory `KeyboardTimings` intervals and memory samples. The first drawn frame and an edit observed in the proxy are distinct. Record slow or absent acknowledgements separately. Check 30 cold and warm launches, at least 1,000 edits per configuration and 30 clips per route on both a lower-memory and a high-refresh phone. Compare with preview disabled on the same build, route and locale. Repeat on a floating iPad, with VoiceOver, maximum text size, reduced motion and reduced transparency.

Run the speech fixture benchmark on hardware with installed locales. It compares approved vocabulary in post-processing alone, as local Apple Speech hints, and with distractors. The comparison uses synthetic terms only. Keep the current post-processing for users until accuracy, late audio, memory, cancellation and latency have been measured. Test AirPods reconfiguration, built-in input and physical disconnection on a Mac. Keep the existing release drain until trailing speech is safe on those routes.

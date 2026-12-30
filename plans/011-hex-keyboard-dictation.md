# A keyboard that keeps up and shows what it heard

**Proposed 29 December 2026 for Sussurro 0.13.0 (36).** [Hex source review](011-hex-source-review.md) · [Measured results and reproducible experiment](011-hex-replay.md) · [Earlier touch plan](004-keyboard-decoding-v2.md)

Start with **a better first suggestion, a readable local dictation preview and an inspectable personal dictionary**. Keep the current key plane, bilingual lexicon, audio ownership and history pipeline. Users should see the intended word earlier, know when the microphone has actually started and be able to undo a bad assumption. See the [implementation record](011-implementation.md) for the results, defaults and remaining device checks.

| What we found | First action | Evidence that would change the decision |
| --- | --- | --- |
| On simulated typed input all 431 correct examples survived in each configuration. With modern dictionaries and matching priorities, 15 of 1,221 synthetic mistakes became the wrong word and 398 stayed unchanged. | Protect correct text first. Work on offered alternatives before increasing automatic edits. | A new automatic rule must reduce untouched errors on unseen data without increasing wrong edits in any protected group. |
| A narrow previous-word experiment moved the intended completion to first place in 50 cases and displaced it in 12. In 267 of 496 eligible cases the target was absent altogether. | Score ordinary completions, then improve retrieval in a separate trial. | Reject a gain that disappears without knowing the sentence language in advance. |
| The same English swipes scored 84.6% first with EN priority versus 74.0% with PT. Neither setting returned an empty result. | Test mixed-language ranking with matched PT and EN gestures. Keep the cancellation rules. | A gain in English that costs Portuguese accuracy fails the trial. |
| Hex can show provisional speech over the keys. Sussurro already has a fixed voice target, meter, disabled grid during capture and a host preview type. | Use the existing space for a local preview. Keep the compact and warm paths useful without a preview. | If memory, first sound or final delivery suffer, ship the meter and status improvements alone. |
| A personal correction can run both ways. A moved cursor can look like the original field. | Separate observations from choices. Save first and recheck where text would land. | Disallow new learning or automatic insertion whenever the evidence is ambiguous. |

## What the experience should feel like

**Typing.** In an ordinary Portuguese conversation, type “bom di”. The literal stays available. “dia” should be the first tappable completion, ahead of “disse”. A word offered purely because of its context cannot change what Space will do. A highlighted correction such as `freind → friend` still works both immediately and after a pause. One Backspace restores the original. “transcri” still needs a tap to become “transcrição”.

**Speaking.** Tap Ditar. The control stays under the thumb. Only real audio starts the meter. With the local preview ready, the disabled letters give way visually to text at the same keyboard height. A quiet waveform confirms the microphone hears the user. A stable prefix stays readable while the last few words change. Stop ends recording and starts final recognition. The app receives the persisted final text once. An unchanged target requires no extra tap.

**Reviewing.** Open *Teclado → Aprendizado* to see locally learned words, suggestions the keyboard has been told to stop making and a plain-language explanation of the controls. Remove one item, type again in the same field and see the effect. Turning learning off leaves review and deletion available. The personal vocabulary and explicit replacements remain separate.

## Delivery order

These are independently reviewable changes, not a schedule. Small means local UI or policy, medium crosses UI and core, large changes audio execution, persistent data or index generation. Ship each useful slice independently. Instrumentation and destination checks come first. The visual work and dictionary experiments can then proceed in parallel.

| Order | Slice | Size | Dependency | Reversible boundary |
| --- | --- | --- | --- | --- |
| A | Measure real interactions and guard the destination | M | Current build | Tests and private counters, existing History fallback |
| B | Confirm passive words and expose the controls | M | A | Reuse the existing store and generation |
| C | Build the recording surface with deterministic fixtures | M | A | Existing fixed strip without preview |
| D | Feed local provisional speech into that surface | L | C, device memory baseline | Stop only the preview consumer |
| E | Improve completion order, then candidate coverage | M | A, frozen evaluation | Disable the score, original list order survives |
| F | Improve swipe accuracy and time on the main thread | M–L | A, bilingual gesture sample | Compare one optimization at a time |
| G | Trial opt-in touch calibration and approved vocabulary reuse | L | B, E, F | Drop derived state and restore stock geometry |
| H | Extend the proven behavior to Mac, recovery and distribution | Separate changes | Relevant earlier evidence | Independent platform gates |

### A. Know when a word was actually delivered

**A1. Freeze the baseline.** Extend [the replay tools](../Scripts/keyboard-replay) and the [existing diagnostics](../ios/SussurroKeyboard/KeyboardDiagnostics.swift). Keep algorithm timings, extension timings and host acknowledgement separate. Add monotonic intervals in memory with outcome codes, no transcript, app identity, raw key, coordinates or retained context. Use only synthetic fields. Leave production diagnostics off.

| Path | Start and end to record | A failure that can look successful |
| --- | --- | --- |
| Launch | View requested → first frame → first correctly accepted key → vocabulary ready | A visible keyboard loses the first letter |
| Tap | Touch down → painted feedback, then lift → edit requested → synthetic host confirms | A fast proxy call followed by rejected or reordered text |
| Suggestions | Edit → first useful slot → settled slots, plus time on the main actor | An old answer flashes after the next key |
| Swipe | First movement → final sample → ranked choices → host confirms | A candidate exists but the gesture inserts twice or nowhere |
| Speech | Start → valid current PCM → first visible word, then Stop → final → history saved → offer or confirmed insertion | A recording reaches “ready” after the user switches fields |
| Memory | Cold, warm, both lists loaded, fast typing, emoji, local microphone, live words, final recognition, after dismissal | A fast first run followed by extension termination on reopen |

Use [MachMemoryTelemetry](../Sources/SussurroCore/IOS/KeyboardBridge.swift), available-memory samples and an Instruments trace on a lower-memory phone and a high-refresh phone. Run the same synthetic script in a native text field and a busy web view, cold and warm. Include a floating iPad. Freeze OS, build mode, language, thermal conditions and route. Alternate baseline and candidate. Report sample size, p50/p95, p99 only for large samples, peak footprint, missed frames, dropped work and restarts. Use 30 launches and 30 clips per route for exploratory comparisons, at least 1,000 edits per typing configuration. Expand samples when a result is close. An unavailable measurement stays unknown.

**A2. Protect delivery before making the result more prominent.** In [KeyboardViewController](../ios/SussurroKeyboard/KeyboardViewController.swift), `deliverPersistedTranscript` can copy on a changed field, while `deliverPendingHostTranscriptIfFresh` offers a manual paste. Both reach the same chip. [Snapshot comparison](../Sources/SussurroCore/IOS/KeyboardBridge.swift) can accept matching tails when IDs are missing. Reproduce two empty fields, a moved selection and a second switch after an offer. Check real behavior before changing policy.

- Require a confirmed, same non-nil document and matching selection and surrounding text for automatic delivery. Treat missing start evidence as uncertain. An already persisted item remains accessible in History.
- On a mismatch offer “Ditado salvo · Inserir aqui” for an eligible destination. Use a short-lived, single-use in-memory reference to the saved job. Update the field-changed message to match the action and avoid overwriting the pasteboard. Recheck access, fresh context, eligibility and selection at the tap. Invalidate on another change, timeout or dismissal. Keep Copy a deliberate action. For a host with no trustworthy identity, keep manual recovery through History.
- Exercise save failure, changed document, lost access, late warm success, duplicate notification, clipboard changed by another app and a normal successful insertion. Preserve the issued-job ledger, recovery log and safe undo. Never retry an unacknowledged edit blindly. Count *persisted*, *offered*, *requested*, *observed*, *refused* and *unknown* separately.

### B. Make learning understandable and reversible

**B1. Count a word only if it stood.** Add a failing [controller test](../ios/SussurroIOSTests/KeyboardControllerTests.swift) first. Enter a synthetic unknown via the key plane and let a full web field reject the separator. The pending counter must stay unchanged. Repeat with a real separator and the next word accepted. Then confirm the existing three-session threshold.

Stage at most one eligible candidate in memory in `commitWordBoundary`. Require actual typing, plausible taps, [field eligibility](../Sources/SussurroCore/IOS/KeyboardLearningPolicy.swift), both dictionaries checked and a known document. At the next confirmed word boundary, verify that the prior word and separator still precede the new word in [HostText](../ios/SussurroKeyboard/HostText.swift). Recheck consent and the erase generation. Destroy the staged item on correction, undo, cursor move, field change, hide, reset, ambiguous text or stale vocabulary. Do not promote the last word merely because the app closed. This intentionally learns fewer final words. Explicit Keep remains possible.

**B2. Ship a useful screen before adding new collection.** Link the same view from [Keyboard settings](../ios/SussurroIOS/KeyboardSettingsIOSView.swift) and [Dictation vocabulary](../ios/SussurroIOS/DictationSettingsIOSView.swift). Use the selected interface language, independently of the keyboard priority and speech language.

| Proposed pt-BR copy | Behavior |
| --- | --- |
| **Aprender enquanto digito** | Independent switch for passive writing and application of learned preferences. Off keeps standard corrections, immediate undo and manual vocabulary available. Explain retained data and offer deletion. New data categories start off. |
| **Palavras aprendidas** | Searchable explicit and promoted keyboard words, individual Forget and an empty state. Show pending count separately with why a word is waiting. No saved surrounding sentences. |
| **Correções recusadas** | Show active directional pairs with “Voltar a sugerir”. Explain session suppression versus decaying rejection. Never treat a rejection as evidence for the reverse edit. |
| **Vocabulário pessoal** | Explicit terms and replacement rules, destination and preview. Offer “Adicionar ao vocabulário” by deliberate tap. Explain use in speech and typing. |
| **Apagar aprendizado** | List affected categories, keep manual items, allow deletion while off. Distinguish no data, active rejections alone, expired data and failed removal. |

Use [LearnedWordsStore](../Sources/SussurroCore/IOS/LearnedWordsStore.swift) for counts, removal and clear. Keep writes serialized and check the generation inside the lock. Separate field eligibility from consent to learn so the switch cannot silently alter opted-in prediction. Require field and document checks before and after prediction. Add a bounded snapshot of active rejections and keyed removal. Prove a second instance, a suspended worker, a restored backup and a currently visible keyboard cannot resurrect a deleted item. Refresh on foreground and preference changes. Keep explicit vocabulary intact. Test an empty store and one active rejection with zero learned words. The current [confirmation](../ios/Shared/SussurroL10n.swift) can describe that case as expired.

### C. Give dictation a calm, legible surface

Build the surface first with injected waveform levels and a changing transcript, independent of the chosen recognizer. Own the hierarchy in [KeyboardViewController](../ios/SussurroKeyboard/KeyboardViewController.swift), reuse [the strip](../ios/SussurroKeyboard/SussurroStripView.swift), [voice layout and meter](../ios/SussurroKeyboard/SussurroKeyOverlays.swift) and the existing palette. Keep the frame of the voice target, keyboard height, key frames and system controls invariant. No second toolbar, card stack or new onboarding step.

| State | What the user sees | Interaction contract |
| --- | --- | --- |
| Idle | Literal and suggestions, one voice target | Preserve tap, hold, slide to style, emoji and globe |
| Starting | “Preparando…” in the strip, stationary dots, letters in place | Cancel available. No live indication until valid audio for this job. No stranded key touches. |
| Local audio | The left part of the strip carries the meter. Cancel is separate. The original voice target becomes Stop. | Preserve hold-release and tap semantics. Keep the voice target under the same finger. |
| Preview ready | A text layer above disabled letters, inset to key margins. Confirmed text in primary ink, replaceable tail in secondary ink. | No fall-through to letters. Keep system globe usable. Only explicit Stop or hold release finishes. A stray touch on the text does nothing. |
| Finishing | Freeze the last readable words, keep the target in place with progress and “Transcrevendo…”. | End preview work. No duplicate Stop, automatic submission, artificial pause or field edits from partials. |
| Saved | Return to the identical grid and show Undo, or the manual recovery action from A2 | Undo only the exact inserted range, on the same confirmed document |
| Unavailable, failed or cancelled | A concise localized reason or return to idle. Preserve the meter if only the preview failed. | Full Access hint when needed, no false listening, no stale text after retry. Cancel never delivers a late result. |

Drive the view from [KeyboardInteractionMachine](../Sources/SussurroCore/IOS/KeyboardInteractionMachine.swift). A preview is display data for the active job. It cannot start capture, accept a result, mark it saved or change the audio owner. Test the projected UI for every state and for each transition back to idle.

**Visual specification.** Try a soft band of evenly spaced dots with amplitude from real levels, quiet-speech noise floor, fast attack and slower release. Start with one cached grid mask drawn by the existing meter, capped updates and no idle display link. Compare to today's bars for legibility, power and main-thread time. Only consider a GPU variant if profiling warrants it. With Reduce Motion fix all coordinates and vary opacity. With Reduce Transparency use an opaque adaptive background. A changing waveform must never relayout text.

Use Dynamic Type, natural line wrapping, a pinned last readable line and a short fade only at overflow. Keep the settled prefix still when the tail changes. Trim the *visible* layout to the viewport without trimming recognized audio or final text. Use native buttons, aim for 44 pt targets in the available surface and keep hit regions disjoint. VoiceOver should announce recording state and completion once, expose a readable transcript on demand and never read every interim update. Test pt-BR and en-US at maximum text size, light → dark → light in the same field, fixed themes, portrait, landscape, iPad floating, split-width constraints and switches during a held gesture. Inspect attachments, not just layout assertions.

### D. Feed the preview without risking the final dictation

1. Start with **full keyboard, local capture, eligible plain field, installed on-device recognizer**, behind an internal switch. Use [the existing audio path](../ios/SussurroKeyboard/WebKitKeyboardCapture.swift). After validation, fan out the exact accepted slice at the controller's `onSamples` callback to one bounded preview consumer. Capture and recovery always take precedence. No second microphone, new network transfer, installation from the extension or preview of idle pre-roll.
2. Reuse [LivePreviewTranscript](../Sources/SussurroCore/Pipeline/LivePreviewStabilizer.swift). Append settled recognizer segments once and replace the tentative suffix. Use the stabilizer only for whole-hypothesis sources. Reject callbacks for a different job, older sequence, previous document or stopped consumer. Coalesce visual updates. Bound the pending audio by duration and memory, release on pressure or stall and leave recording intact. Measure thresholds with [existing budgets](../Sources/SussurroCore/IOS/KeyboardStabilityGuard.swift), not another app's device limit.
3. At Stop, invalidate preview callbacks, finish the current audio drain and transcribe the **complete recording** through the existing route. Preserve explicit local-only mode, consented Companion policy, English-only Kirinki, user vocabulary and formatting. Persist before insertion, keep recovery input on a save failure, and release preview resources before heavy inference. The final result may differ from the last partial. Never infer a successful save from visible words.
4. Keep the **compact bar and warm host** on level and status initially. The [host](../ios/SussurroIOS/SussurroIOSApp.swift) owns warm capture. Do not send partial text through shared defaults or extend the snapshot by accident. A separate design would need ephemeral transport, job identity, monotonic sequence, expiration, cancellation and a privacy decision. Preserve the initiating job, language, mode and warm deadline when Home stops it.

Test “Uma vez o Fla…” → “Uma vez o Flamengo” → a different punctuated final. Send a stale chunk from the prior job, then silence, delayed first audio, repeated partial, source failure, memory warning, rapid stop/start, cancellation, host disappearance, lock, changed field, denied permission and storage failure. Expect exactly one history entry and at most one insertion for a successful job. Expect zero writes of preview text to fields, history, logs or shared storage. No audio outside the existing active or opt-in warm lifecycle.

### E. Improve the first suggestion without changing Space

**E1. Reorder only.** Start at `completionSlots` in [KeyboardAutocorrectEngine](../Sources/SussurroCore/IOS/KeyboardAutocorrectEngine.swift). Score only two ordinary, already-allowed prefix completions. Keep the literal, explicit terms, replacement rules, protected spellings, hidden terms, rejected pairs, automatic corrections, undo and swipe alternatives out of this trial. Never generate a new edit from this score. Leave [next-word prediction](../Sources/SussurroCore/IOS/KeyboardNextWord.swift) opt-in and tap-only.

Build a small, deterministic, read-only table of useful adjacent word counts per language from reviewed sources. Record provenance, attribution, normalization, casing, memory cost and held-out exclusions with [the generator](../Scripts/generate_glide_words.py). Prefer a sparse row keyed by the previous complete word. Compare the existing order against an order that changes only on strong pair evidence. Resolve language using **only** the live prefix and existing bilingual evidence. Avoid cross-sentence pairs. If context is missing, contradictory, protected or stale, preserve current order. Missing or malformed data must not disable the keyboard.

**E2. Retrieve missing words.** Separately measure whether the target survived each stage of [lexicon lookup](../Sources/SussurroCore/IOS/KeyboardLexicon.swift), case normalization, filtering and the two-slot cutoff. For “obrigado pe”, can “pela” reach the eligible list? Compare a bounded extra prefix search to the same ranker with the original pool. For joined words try a two-word split only when both parts are eligible and the existing pool is poor. Require a tap. Do not convert the typo corpus into a list of automatic exceptions. Review any new terms through the normal candidate and system-checker workflow.

**E3. Validate on fresh speakers and sentences.** Freeze separate development and held-out sets by writer or source before tuning. Include conversational Brazilian Portuguese, US English, mid-sentence switching, informal abbreviations, names, missing accents, verb tense, compounds, apostrophes, paths, links, email, digits and deliberate uncommon spellings. Compare both priorities, both system dictionary states and no system checker. Count correct words changed, wrong substitutions, untouched misses, first choice, offered anywhere, letters saved and time separately. Keep the denominator of **all** prefixes as well as the eligible subset. Review every new harmful replacement. No user text or production typing logs.

### F. Make the fast path measurable

1. **Bilingual swipe.** On a fixed candidate pool, isolate the language penalty in [KeyboardGlideDecoder](../Sources/SussurroCore/IOS/KeyboardGlideDecoder.swift). Try weakening it only for strong contrary geometry or clear prior context. Keep explicit priorities meaningful. Obtain a consented PT-BR held-out gesture set with real key frames through the practice-only diagnostic build. Include “você”, “coração”, “Flamengo”, short names, repeated letters, fast lifts and off-plane cancels. Split by person. The existing English set cannot decide a Portuguese change.
2. **Touch delivery.** Replay coalesced samples at the last frame and two overlapping fingers through [the key plane](../ios/SussurroKeyboard/SussurroKeyPlaneView.swift). Sort or deduplicate only when the failing trace proves a need. Test timestamps, pauses and loops as a separate scoring experiment. Missing or out-of-order timing must yield the current geometry-only answer. One path owns at most one edit. A lift far outside yields none, just past the top row still works.
3. **Index and allocations.** Profile list construction, per-candidate spelling conversion, system checks, generation reads and redraws. If conversion or heap growth dominates, precompute normalized letter codes and prefix ranges offline. Reuse one immutable representation across completions, touch search and swipe where possible. Validate format, language, offsets, ranks and exact output equivalence, including corrupt, missing, partially loaded and recovered lists. Require a measured improvement before keeping a new format. Do not weaken the cross-process erase check to save I/O.
4. **Concurrency only if needed.** If pure lexical work blocks the main actor, use one serialized worker with a latest-pending request and immutable Sendable values. Keep UIKit, the checker, document reads and edits on the main actor. Revalidate generation, document, confirmed text, selection, language, layout, vocabulary revision and learning epoch before publishing. Cancel on hide, warning, reset and context change. Space must decide synchronously from the same rules without waiting. A visible highlighted choice must match that decision. Preserve [single-turn replacement](../ios/SussurroKeyboard/KeyboardCorrection.swift), lone Search/Send Return and immediate undo. Never introduce unchecked sendability.

### G. Personalize only where it demonstrably helps

**Touch calibration.** Start with a reversible, default-off experiment in the synthetic practice field. Bind normalized mean offsets, spread and counts to layout, size, orientation and hand mode. Use only confident accepted letters. Ignore swipes, holds, corrections, erased words and outliers. Keep no paths, ordered keys, neighboring text or timestamp history. Evaluate a minimum of 20 samples and a conservative cap of 0.15 pitch as starting hypotheses. Shrink low counts toward zero, expire inactive profiles and support reset. Compare stock versus adjusted *decoder scores* on new sessions from unseen participants. Do not physically move keys or change hit testing in this trial. Keep the feature off unless it improves noisy input without harming centered taps or accessibility.

**Speech vocabulary.** Start from deliberate “Add to vocabulary” in transcript detail. Show heard spelling, proposed spelling and affected language before saving. Keep [replacement rules and protected spans](../Sources/SussurroCore/Pipeline/ReplacementDictionary.swift) authoritative. If supported by the active engine, test approved terms as recognition hints against today's post-processing, with irrelevant near-homophones as controls. Never send new vocabulary to Companion implicitly. Consider recurring corrections only from explicit review inside Sussurro, require unambiguous repeated evidence and user acceptance, discard conflicts such as “bota” ↔ “bots”. Do not watch arbitrary text after insertion.

**Honest insights.** Show “mantido”, “editado” and “sem confirmação” only for outcomes the app can observe, with counts and denominator. One unchanged dictation says “1 de 1”, never “100% preciso”. Hide offset summaries until there are enough observations. Keep new data local, bounded and erasable. Explain the scope as “O aprendizado fica neste dispositivo”. Describe Companion and History separately.

### H. Carry the gains through the rest of Sussurro

| Priority | Change and owner | Proof required |
| --- | --- | --- |
| High | [Onboarding](../ios/SussurroIOS/OnboardingIOSView.swift) and [setup](../ios/SussurroIOS/SetupSheetIOSView.swift) already have practice fields. Distinguish ordinary typing, Full Access and a successful dictation. Offer a skippable fix/undo and speech exercise. | Pasting three words must not prove microphone readiness. Denied access leaves typing usable. Confirm both UI languages independent of speech. |
| High | [Mac delivery](../Sources/SussurroCore/Injection/TextInjector.swift) and [learning](../Sources/SussurroCore/Pipeline/DictionaryCorrectionDetector.swift) should check available window and field identity across paste, delayed submit and observation. | Two fields in one process, disappearing AX element, secure input, clipboard change and a normal paste. Never submit or learn on a changed target. Preserve verified paste and per-board restore. |
| High | [Audio capture](../Sources/SussurroCore/Audio/AudioCaptureEngine.swift) and [coordinator](../Sources/SussurroCore/Pipeline/DictationCoordinator.swift). Reproduce route loss and early release. Recover non-silent interrupted speech to History with explicit insertion. Compare adaptive tail drain to the current maximum. | Built-in mic and AirPods, silence, intentional cancellation, last word near release, interruption and rapid restart. Compare missing final words and Stop p95. Keep retirement drain and idle microphone policy. |
| Medium | Mac long previews, [model routing](../Sources/SussurroCore/Engine/EngineRoutingMachine.swift) and [iOS preview](../Sources/SussurroCore/IOS/IOSLivePreview.swift). Bound preview work with overlap. Preserve per-job language, translation, local-only and full final audio. | Long speech, slow inference, unavailable model, preference change and loss of Mac. Check seams for repetitions, stop latency, footprint and transmitted/received bytes separately. |
| Medium | [History](../Sources/SussurroCore/Storage/HistoryStore.swift), transcript detail and shared dictionary. Compare before applying re-transcription or importing explicit terms. Show conflicts, duplicate counts, skipped entries and cancel. | Missing clip, retry, stale writer, deletion, duplicate import, conflicting spelling and empty preview. The original survives until the user accepts. No automatic transfer of learned data. |
| Medium | [Packaging](../Scripts/package_app.sh), [CI](../.github/workflows/ci.yml) and [site](../Scripts/measure_web.mjs). Inspect the exported extension and its resources. Refresh keyboard demos only after the behavior is verified. | Reject a diagnostics-marked build and missing keyboard, accept a clean artifact. Verify signature, dynamic version, localized demo and download destination. Keep the website's existing resize and cancellation checks. |

Defer a new neural typing download, auto-editing earlier words, live field streaming, raw typing logs, a Metal rewrite, clipboard history, a virtual microphone and new desktop automation. Each adds cost or exposure. Reconsider only against a measured shortfall in one of the journeys above.

## Acceptance and rollback

**Proposed starting thresholds.** These are design targets, not results. Freeze them alongside the first device baseline. Compare identical hardware, release settings and fixtures, with separate outcomes for each language and form factor.

| Dimension | Proceed only when |
| --- | --- |
| Safety | Zero new protected-word changes, edits to stale targets, double commits, learning in disallowed fields or retained erased items. Exactly one saved final before an insertion request. |
| Completion quality | At least 3 percentage points more first choices on **all** held-out prefixes in each language, no increase in automatic errors and no decrease in recall. Check uncertainty by resampling whole sentences or users. Keep the existing order if gains are inconclusive. |
| Swipe | Preserve the recorded baseline under each priority. Seek to halve the 10.6-point English top-1 gap without reducing EN-first accuracy. No PT regression on real PT strokes. Report out-of-vocabulary, empty, top-1, top-3 and p95 separately. |
| Fluidity | Aim for pressed feedback by the next rendered frame, p95 pure main-thread key work under 4 ms and p95 swipe decision under 10 ms on target hardware. No lost first key. Track host time separately. Reject an optimization if equivalent output costs more peak memory without a demonstrated trade-off. |
| Dictation | For an eligible warmed local preview, aim for p95 first visible word within 1 s of speech onset. No extension restarts or extra audio loss. Keep p95 first audio and Stop-to-final within 5% of the same route without preview. Track fallback incidence and final text error rates on identical clips. |
| Accessibility | No overlapping controls, clipped actions, accidental letters, lost globe access or focus traps. Verify VoiceOver and reduced motion on hardware. |

**Run after relevant code changes.** Start with a failing consumer case. Run affected tests and the full gate serially under `agent-test-lock`. Follow [the repository checks](../AGENTS.md) and [the baseline recipes](011-hex-replay.md#reproduce-the-baseline).

- For dictionary changes add `swift test --filter keyboardVocabularyReplay`, `bundledWordsWithoutSystemSpelling`, normal replay, `--typed`, `--taps`, `--accents`, both states and both swipe priorities. Do not fit to the 500 acceptance strokes. Regenerate only for vocabulary changes and verify deterministic output.
- Stage the cached iOS model, regenerate with XcodeGen, check for project drift and run the SussurroIOS scheme on iPhone 18 Pro. Use the [CI count check](../.github/workflows/ci.yml) and confirm named tests ran, including `slowHostsNeverLoseText`, `fullWebFieldsKeepTheWord`, `swipesFlamengoAndShortWords`, `keyboardWebKitDeliversOnlyCurrentAudiblePCM` and `keyboardVoiceBarKeepsStopAndCancelApartWithoutCoveringTheMeter`. Inspect key-plane, appearance and emoji attachments at 320, 440 and 852 pt. Run a real phone separately.
- Run `./init.sh check`. Preserve all 15 formal models. For lifecycle changes update affected specs alongside their state machines, use real controller traces, require Everystate conformance and rejection of negative traces. Exercise live weights with `./init.sh check-models` for inference changes. A skipped model leaves that route open.
- Roll back the smallest failing slice. Remove preview work before sacrificing capture, restore the stock ranker before changing valid-word protections and disable new learning without losing access to deletion. Keep prior history readable. No change here authorizes a release.

**First implementation review.** Bring the two-field delivery reproduction, the rejected-separator and standing-word controls, and the baseline timing sheet. The next visible review should demonstrate the fixed recording controls and provisional text using synthetic speech, before any new model or vocabulary data ships.

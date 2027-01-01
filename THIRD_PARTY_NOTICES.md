# Third-Party Notices

Sussurro incorporates or adapts ideas, code, and model artifacts from the following third-party open-source projects:

## cohere-metal
- **Source:** https://github.com/BradleyFarquharson/cohere-metal
- **License:** MIT License
- **Usage:** Pinned SwiftPM dependency providing Metal 4 GPU kernels, word alignment heads, and optional Neural Engine encoder support for Cohere Transcribe 2.0 Nano.

## Cohere Transcribe 2.0 Nano (`CohereLabs/cohere-transcribe-2.0-nano`)
- **Source:** https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano
- **License:** Apache License 2.0
- **Usage:** Pre-trained 450M-parameter multilingual speech recognition and word-alignment model weights (14 languages + automatic language identification).

## Whisper Notes Core ML Conversion (`WhisperNotesHQ/cohere-transcribe-2-nano-coreml`)
- **Source:** https://github.com/WhisperNotesHQ/cohere-transcribe-2-nano-coreml · https://huggingface.co/whispernotes/cohere-transcribe-2-nano-coreml
- **License:** Apache License 2.0 — Copyright 2026 Whisper Notes
- **Usage:** Open Core ML conversion of `CohereLabs/cohere-transcribe-2.0-nano` (`CohereEncoder.mlpackage` with 5/15/35 s enumerated shapes, `NanoCrossKV.mlpackage`, multifunction `NanoDecoderStep.mlpackage` with `prefill` + `main`, `NanoBoundary.mlpackage`, sparse BF16 `NanoCTC.bf16`, `cohere_v2.json`, `ctc_vocab.json`, `mel_filters.bin`, `tokenizer.json`). Sussurro's Swift `CohereCoreMLActor`, `CohereCoreMLAlignment`, and `CohereCoreMLFrontend` implement the corresponding Swift 6.4 strict-concurrency Core ML host runtime, sparse BF16 CTC Viterbi alignment, and ordered boundary DP refinement.

## Kirinki-110M, Kirinki-Edit-14M & OfflineITN (`FeanorLabs/Kirinki-110M`)
- **Source:** https://huggingface.co/FeanorLabs/Kirinki-110M (pinned revision `88389c943868e346a8588d456ee0163779a4be43`) · https://auri.ai/
- **Licenses:**
  - `Kirinki-110M` ASR Core ML weights (`Preprocessor.mlmodelc`, `Decoder.mlmodelc`, `JointDecision.mlmodelc`, `parakeet_vocab.json`): **Creative Commons Attribution 4.0 International (CC BY 4.0)** — Feanor Labs, derived from `nvidia/parakeet-tdt_ctc-110m`.
  - `Kirinki-Edit-14M` disfluency/self-correction tagger (`KirinkiEdit.mlmodelc`, `kirinki_edit_vocab.txt`, `kirinki_edit_config.json`) and `OfflineITNFormatter` (Swift port of `offline_itn.py`): **Apache License 2.0** — Feanor Labs, derived from `google/electra-small-discriminator`.
- **Usage:** Optional strictly English-only (`en`) Core ML dictation engine (`KirinkiCoreMLActor`, `KirinkiEditActor`, `OfflineITNFormatter`, `KirinkiCoreMLInstaller`). Distributed as a separately downloaded SHA-256-verified archive (`77,756,697 B`, `4e2fbc0dd3acbc2b71c68f467099b5b3ab5d5f74ab2acbb04663eacf9e818ea1`), never committed to the repository. Non-English dictation always routes to Cohere.

## Hex (`anomalyco/hex`)
- **Source:** https://github.com/anomalyco/hex
- **License:** MIT License — Copyright (c) 2026 Christopher Langton
- **Usage:** Reference architecture and adapted iOS custom-keyboard patterns (App Group IPC framing, `WKWebView` `getUserMedia` capture transport, `LoadGuard` Jetsam kill-counter, Core ML `int8` Neural Engine Cohere Nano runtime structure, and App Store compliance patterns), rewritten in Sussurro to uphold Swift 6.4 strict concurrency without `@unchecked Sendable`.
- **FullKeyboard UI architecture:** The iOS 26/27 keyboard extension in `ios/SussurroKeyboard/` follows Hex's FullKeyboard architecture, reimplemented with Swift 6 strict concurrency. Adapted patterns include the transparent `UIInputView`, CoreGraphics multi-touch key plane, rollover typing, key magnifier, slide diacritics, spacebar trackpad, backspace repeat and word swipe, and three suggestion slots with autocorrect highlighting and long-press learning. Sussurro presents recording controls inline in the same strip.
- **Liquid Glass palette calibration & `KeyboardMetrics`:** Keycap/pressed/callout colors (`SussurroKeyboardPalette`) and the Apple-calibrated key geometry (key corner radius, side insets, gaps, row gaps, key heights, strip height for iPhone portrait/landscape and iPad docked/floating) in `SussurroKeyboardLayout.swift` are adapted from Hex.
- **`LearnedWordsStore`:** Bounded learned-words dictionary and multi-session auto-learning model.
- **Spatial touch decoding & negative-learning concepts:** Gaussian tap-cost noisy-channel beam parameters and layer pruning in `TouchAutocorrectDecoder.swift` are informed by Hex's MIT `TypingDecoder.swift`, rewritten in Swift 6 over Sussurro's own bundled word lists with Sussurro's acceptance gates. Two-tier rejection decay is modelled on Apple's `TextInputCore` rejections behavior observed during analysis, implemented cleanly in `LearnedWordsStore.swift`. No Hex model binaries or weights are included.
- **`ContainingAppOpener`:** Opening the containing app from the keyboard extension via the responder chain and `openURL:options:completionHandler:` (`ios/SussurroKeyboard/ContainingAppOpener.swift`), adapted from Hex's `HEXKeyboard/ContainingAppOpener.swift`.

- **Keyboard capture.** The distinction between page startup and the first audio buffer follows [Hex’s capture watch](https://github.com/anomalyco/hex/blob/dev/ios/HEXShared/KeyboardCaptureWatch.swift). The Swift state machine and watchdog are implemented locally.

## Other design references
[FluidVoice’s readiness gate](https://github.com/altic-dev/FluidVoice/blob/main/Sources/Fluid/Services/AudioCaptureReadinessGate.swift) informed the use of per-attempt identifiers. No FluidVoice source is included.

## Keyboard Live (`Zapotichnyi06/Keyboard-Live`)
- **Source:** https://github.com/Zapotichnyi06/Keyboard-Live
- **License:** Apache License 2.0
- **Usage:** Design reference for document-snapshot stale-result protection: `KeyboardDocumentSnapshot` captures the active `UITextDocumentProxy` identity and surrounding text before asynchronous dictation, and `matchesForInsertion(_:)` prevents inserting a late transcript into a different field or moved cursor (the transcript is still persisted to history and offered via copy/paste instead). Reimplemented in Sussurro's Swift 6 code.

<a id="glide-word-indexes"></a>

## Keyboard word lists

[Lexicon-pt_br.txt](ios/SussurroKeyboard/Lexicon-pt_br.txt) and [Lexicon-en.txt](ios/SussurroKeyboard/Lexicon-en.txt) serve suggestions, corrections and swipe typing. Both are licensed under [Creative Commons Attribution-ShareAlike 4.0 International](https://creativecommons.org/licenses/by-sa/4.0/) and excluded from the repository's MIT license. They are adapted from:

- [FrequencyWords by Hermit Dave](https://github.com/hermitdave/FrequencyWords/tree/525f9b560de45753a5ea01069454e72e9aa541c6/content/2018), based on [OpenSubtitles 2018](https://opus.nlpl.eu/OpenSubtitles/corpus/version/OpenSubtitles). CC BY-SA 4.0. Both languages.
- [wordfreq by Robyn Speer](https://github.com/rspeer/wordfreq/tree/912caf64b657478d1dff1138efdc078947d54bb1), whose [notice](https://github.com/rspeer/wordfreq/blob/912caf64b657478d1dff1138efdc078947d54bb1/NOTICE.md) lists its own sources. CC BY-SA 4.0. Both languages.
- The Portuguese and English word counts of [Hex](https://github.com/anomalyco/hex/tree/2baf27306a740465bf9f664111dd1347b7c515d4/ios/HEXKeyboard/TypingModel) (`pt.hextm`, `pt.valid`, `pt.capitals`, `en.hextm` and `en.valid`). The [Hex model builder](https://github.com/anomalyco/hex/blob/2baf27306a740465bf9f664111dd1347b7c515d4/ios/scripts/build-typing-model.py) uses the following sources.
  - English word counts from 1980–2019 in [Google Books Ngram Viewer v3](https://storage.googleapis.com/books/ngrams/books/datasetsv3.html), Google and the Google Books Ngram contributors, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).
  - English spellings from [SCOWL 2020.12.07](https://wordlist.aspell.net/), sizes through 70, by Kevin Atkinson and contributors. See the [copyright and permission notices](ios/SussurroIOS/SCOWL.txt) included with the app.
  - Portuguese sources below and English news from the Leipzig Corpora Collection (2023–2025, one million sentences per year) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
  - The Portuguese downloads of the [Leipzig Corpora Collection](https://wortschatz.uni-leipzig.de/en/download), © Universität Leipzig / Sächsische Akademie der Wissenschaften / InfAI. D. Goldhahn, T. Eckart and U. Quasthoff, “Building Large Monolingual Dictionaries at the Leipzig Corpora Collection: From 100 to 200 Languages”, LREC 2012.
  - ParlaIbero-BR and ParlaIbero-PT, version 2, by Rodrigo Rodrigues-Silveira, University of Salamanca, Harvard Dataverse ([Brazil](https://doi.org/10.7910/DVN/VTXNW3), [Portugal](https://doi.org/10.7910/DVN/VRPUFU)).

**Changes.** [generate_glide_words.py](Scripts/generate_glide_words.py) pins and verifies every source. It mixes Portuguese and English frequencies separately, omits the counts, updates spellings to the 2009 reform, leaves out misspellings and fragments, groups words by first letter and approximate frequency, and marks reviewed spellings, vulgar words and [words unknown to iOS](Scripts/Unknown-pt_br.txt). It adds the project's independently written [Brazilian Portuguese](Scripts/Everyday-pt_br.txt) and [US English](Scripts/Everyday-en.txt) terms, a list of [words reviewed by hand](Scripts/Reviewed-pt_br.txt), and the names and abbreviations in the script. iOS supplies pt_BR and en_US spelling independently.

## Recorded swipes

[swipes.tsv](Scripts/keyboard-replay/swipes.tsv) holds 500 strokes from the [How We Swipe](https://osf.io/sj67f/) dataset (MobileHCI 2021), moved onto the keys of an iPhone 18 Pro Max. It only serves tests and is not part of the apps. The weights in `KeyboardGlideDecoder` were fitted on other strokes from the same dataset and checked against [swipe.futo.org](https://huggingface.co/datasets/futo-org/swipe.futo.org), which is not included. Both datasets use the MIT license:

> Copyright (c) 2021 L. A. Leiva, S. Kim, W. Cui, X. Bi, A. Oulasvirta
>
> Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

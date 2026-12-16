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

## Hex (`anomalyco/hex`)
- **Source:** https://github.com/anomalyco/hex
- **License:** MIT License — Copyright (c) 2026 Christopher Langton
- **Usage:** Reference architecture and adapted iOS custom-keyboard patterns (App Group IPC framing, `WKWebView` `getUserMedia` capture transport, `LoadGuard` Jetsam kill-counter, Core ML `int8` Neural Engine Cohere Nano runtime structure, and App Store compliance patterns), rewritten in Sussurro to uphold Swift 6.4 strict concurrency without `@unchecked Sendable`.
- **FullKeyboard UI architecture:** The iOS 26/27 keyboard extension in `ios/SussurroKeyboard/` follows Hex's FullKeyboard architecture, reimplemented with Swift 6 strict concurrency. Adapted patterns include the transparent `UIInputView`, CoreGraphics multi-touch key plane, rollover typing, key magnifier, slide diacritics, spacebar trackpad, backspace repeat and word swipe, and three suggestion slots with autocorrect highlighting and long-press learning. Sussurro presents recording controls inline in the same strip.
- **Liquid Glass palette calibration & `KeyboardMetrics`:** Keycap/pressed/callout colors (`SussurroKeyboardPalette`) and the Apple-calibrated key geometry (key corner radius, side insets, gaps, row gaps, key heights, strip height for iPhone portrait/landscape and iPad docked/floating) in `SussurroKeyboardLayout.swift` are adapted from Hex.
- **`LearnedWordsStore`:** Bounded learned-words dictionary and multi-session auto-learning model.
- **`ContainingAppOpener`:** Opening the containing app from the keyboard extension via the responder chain and `openURL:options:completionHandler:` (`ios/SussurroKeyboard/ContainingAppOpener.swift`), adapted from Hex's `HEXKeyboard/ContainingAppOpener.swift`.

- **Keyboard capture.** The distinction between page startup and the first audio buffer follows [Hex’s capture watch](https://github.com/anomalyco/hex/blob/dev/ios/HEXShared/KeyboardCaptureWatch.swift). The Swift state machine and watchdog are implemented locally.

## Other design references
[FluidVoice’s readiness gate](https://github.com/altic-dev/FluidVoice/blob/main/Sources/Fluid/Services/AudioCaptureReadinessGate.swift) informed the use of per-attempt identifiers. No FluidVoice source is included.

## Keyboard Live (`Zapotichnyi06/Keyboard-Live`)
- **Source:** https://github.com/Zapotichnyi06/Keyboard-Live
- **License:** Apache License 2.0
- **Usage:** Design reference for document-snapshot stale-result protection: `KeyboardDocumentSnapshot` captures the active `UITextDocumentProxy` identity and surrounding text before asynchronous dictation, and `matchesForInsertion(_:)` prevents inserting a late transcript into a different field or moved cursor (the transcript is still persisted to history and offered via copy/paste instead). Reimplemented in Sussurro's Swift 6 code.

## Glide word indexes

The keyboard includes separate adaptations of [FrequencyWords by Hermit Dave](https://github.com/hermitdave/FrequencyWords/tree/525f9b560de45753a5ea01069454e72e9aa541c6/content/2018), based on [OpenSubtitles 2018](https://opus.nlpl.eu/OpenSubtitles/corpus/version/OpenSubtitles). The original content and the adapted data files [Glide-pt_br.txt](ios/SussurroKeyboard/Glide-pt_br.txt) and [Glide-en.txt](ios/SussurroKeyboard/Glide-en.txt) are licensed under [Creative Commons Attribution-ShareAlike 4.0 International](https://creativecommons.org/licenses/by-sa/4.0/). These files are excluded from the repository's MIT license.

[generate_glide_words.py](Scripts/generate_glide_words.py) pins and verifies the two sources. It normalizes case and accents for indexing, selects up to 30,000 distinct alphabetic words per language, omits counts and groups by first and last key in frequency order. Swipe typing and typed-word correction share these same files. The datasets cover Brazilian Portuguese and general English. iOS supplies pt_BR and en_US spelling independently.

# Third-Party Notices

Sussurro incorporates or adapts ideas, code, and model artifacts from the following third-party open-source projects:

## cohere-metal
- **Source:** https://github.com/BradleyFarquharson/cohere-metal
- **License:** MIT License
- **Usage:** Local SwiftPM dependency providing Metal 4 GPU kernels, word alignment heads, and optional Neural Engine encoder support for Cohere Transcribe 2.0 Nano.

## Cohere Transcribe 2.0 Nano (`CohereLabs/cohere-transcribe-2.0-nano`)
- **Source:** https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano
- **License:** Apache License 2.0
- **Usage:** Pre-trained 450M-parameter multilingual speech recognition and word-alignment model weights (14 languages + automatic language identification).

## Hex (`anomalyco/hex`)
- **Source:** https://github.com/anomalyco/hex
- **License:** MIT License — Copyright (c) 2026 Christopher Langton
- **Usage:** Reference architecture and adapted iOS custom-keyboard patterns (App Group IPC framing, `WKWebView` `getUserMedia` capture transport, `LoadGuard` Jetsam kill-counter, Core ML `int8` Neural Engine Cohere Nano runtime structure, and App Store compliance patterns), rewritten in Sussurro to uphold Swift 6.4 strict concurrency without `@unchecked Sendable`.

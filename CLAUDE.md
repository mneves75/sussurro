@AGENTS.md

For keyboard prompts, hit testing and saved spellings, follow [the keyboard checks](AGENTS.md#keyboard-prompts-and-vocabulary).

For version checks and signed keyboard audits see [build and release verification](AGENTS.md#build-and-release-verification). For App Store submissions, follow the build audience and review notes checks in [AGENTS.md](AGENTS.md#interface-and-release-checks).

Use the [shared localization, save feedback and undo checks](AGENTS.md#interface-and-release-checks) for both apps. See [inline keyboard dictation](docs/ios-architecture.md#inline-keyboard-dictation) for the controls and capture indicators, and [target topology](docs/ios-architecture.md#1-target-topology) for the app and extensions.

Follow the [bilingual typing and swipe checks](docs/ios-architecture.md#bilingual-typing) when changing the key plane, suggestion strip or dictionary data. For suggestions and corrections, follow the [dictionary replay](AGENTS.md#keyboard-dictionary) in a simulator with each language first, including the loading and recovery checks. For swipes, decode the [recorded strokes](docs/ios-benchmarks.md#swipes-and-typing-in-build-31).

Replay [emoji, strip and delayed vocabulary checks](docs/ios-benchmarks.md#082-build-23-keyboard-regression-checks) in UIKit. Check [contextual correction and undo](docs/ios-benchmarks.md#053-contextual-autocorrection) separately from tap-only next-word predictions.

Keep all fifteen TLA+ models and Swift traces aligned. Check that consuming a pairing code during inference leaves the original request’s authorization unchanged. Test light → dark → light with the same keyboard open. Compare both the keys and the suggestion strip. Check [keyboard rendering and latency](docs/ios-benchmarks.md) after changing typography, touch handling or vocabulary indexing. See [verification results and limits](progress.md).

Check [host work ownership and recovery](docs/ios-architecture.md#host-work-ownership) and [the slow-network replay](docs/web-benchmarks.md) before publishing a release. Keep the session deadline, per-job delivery and full final audio independent of preview routing. Follow [the English correction and launch checks](docs/ios-benchmarks.md#0100-build-29-spoken-numbers-first-dictation-and-reply-size) after editing Kirinki.

Follow the [Companion and recovery checks](AGENTS.md#companion-and-recovery-checks) for networking, consent, import and recovery changes. See the [pairing lifetime and port defaults](SECURITY.md#companion--local-openai-api-hardening).

# Sussurro 0.4.1 (7)

[PR #5](https://github.com/mneves75/sussurro/pull/5) incorporates 0.4.0 build 6 (`63d87b0`). [tests.json](tests.json) records the measurements. Local runs use Swift 6.4.4 and Xcode 27.3.

## Keyboard

The reported “Ouvindo…” state could appear before any audio arrived. A simulated failure in `createMediaStreamSource` left the microphone track running. The corrected page releases failed starts and ignores callbacks from a previous attempt. No matching crash or memory termination report was found for the reported time. The cause of the blank keyboard remains unconfirmed.

| Local phase | Event | Result |
| --- | --- | --- |
| Idle | Start | Wait for audio from this session |
| Starting | Empty, invalid or silent input | Keep waiting |
| Starting | Finite nonzero PCM | Show the live meter |
| Starting | Stop | Return to idle without transcribing |
| Listening | Valid PCM, including silence | Refresh the meter and deadline |
| Starting or listening | 4.5 seconds without progress | End capture and process any saved samples |
| Listening | Stop | Drain the final buffer |
| Draining | Completion or 350 ms fallback | Finish once |
| Active | Cancel or teardown | Release the page's track and ignore late callbacks |

The warm host publishes a job ID and peak level every 150 ms when samples arrive. The keyboard cancels after five seconds without updates. Timing, session identity and rendering are checked separately from the four-state model. See [the architecture guide](docs/ios-architecture.md#inline-keyboard-dictation).

## Reproduction and evidence

- Run `swift test` with Everystate on PATH and the exported weights available. All 153 tests passed, including real Metal inference. Three subsequent runs with `--skip-build` took 2.048, 1.829 and 1.806 seconds of test time. The initial 149-test run took 2.412 seconds. The builds used different cache states.
- Run `for s in Specs/*.tla; do everystate -workers auto "$s" || exit 1; done`. Six finite models cover 1,399 distinct states. All six Swift traces conformed. A trace labelled Finish directly from listening used to pass. It now fails. A deliberately failing checker on PATH previously went unused. All six tests now reject it.
- Stage the bundled model and run the iOS scheme as described in [README](README.md#requirements--setup). Ten tests passed on the iPhone 18 Pro simulator. The generated project matched after accounting for the checkout directory name. The signed Mac package passed strict verification with its CohereMetal resource bundle.
- The test-pruning review replaced `webKitEvaluateAsyncFunctionWithPrimitiveSuffixAvoidsUnsupportedResultError`, which exercised WebKit alone, with `keyboardWebKitDeliversOnlyCurrentAudiblePCM`. The real page and handler received synthetic 48 kHz input, ignored an old session and startup silence, and produced two 1,024-sample chunks at 16 kHz. Forcing the meter to zero failed the loudness assertion. Restoring it passed.
- All 20 history limits failed the equal-time ordering check before the fix. Four unchanged vocabulary snapshots now transfer 3,995 encoded bytes instead of 7,990 across both directions. This excludes protocol overhead, changed records and other traffic.
- The hosted workflow checks the pinned model package, all six models and 148 tests. [Build 5](https://github.com/mneves75/sussurro/actions/runs/48920739135) took 113 seconds. [The first run with the pinned checker](https://github.com/mneves75/sussurro/actions/runs/48924724751) took 130 seconds with an empty cache. Check the final PR run for the warm-cache result.
- The bilingual site passed keyboard focus, tab selection, distinct button names, copy success and denied clipboard checks at 375 and 1,280 px. UI SDK keyboard and naming guidance was applied without adding a remote script to the static site.

## Coverage limits

`cccc 1.10.3` parsed 96 Swift files under Sources and ios without errors. Manual review focused on capture, UI lifecycle, audio conversion, storage, sync and test execution. Production Swift shrank by 117 lines. No 100× speedup, 50% application-wide traffic reduction or 50% code reduction was demonstrated.

The six models cover the named flows only. Pool ownership, WAL completion, inference and installation, clipboard restoration, sync retries and real process termination remain outside the complete model set. Historical bugs have partial property coverage. A physical run must still verify microphone routing, warm-host IPC, keyboard memory pressure and interruptions. No store submission, device install or Cloudflare deployment was performed.

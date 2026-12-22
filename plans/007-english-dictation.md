# Protect English dictation and verify the release

Review baseline `eecf1e0`, Swift 6.4 and Xcode 27. Keep Kirinki optional and English-only. Leave the model weights, microphone policy, pairing protocol and stored user data unchanged.

| Priority | Where to look | Impact | Effort and risk |
| --- | --- | --- | --- |
| High | `SpokenCorrectionGuard.review` and `OfflineITNFormatter.format` | An edit can discard an operand, transfer a sign or turn a pronoun into a price. | Medium. Preserving uncertain speech leaves more filler words. |
| Medium | `KirinkiCoreMLActor.warmUp` | A failed first prediction can leave the engine reporting success on retry. | Small. Invalidate preparation when models change. |
| Medium | `IOSCaptureHandoffTests.HandoffRun.wait` and the iOS CI job | A separate clock ledger can conceal a bad expiry. A hung simulator can monopolize a runner. | Small. Observe the real ledger and bound the job. |

1. Replay signed, compound and chained corrections with proposed deletions and require all operands in ambiguous cases. Check both orders of price ranges and a genuine correction. Run `swift test --filter 'SpokenNumberTests|KirinkiAndFormalTests'` and `./init.sh check-models`. Report missing weights separately.
2. Require both predictions to finish before caching successful preparation. Check the first encoder pass separately from total transcription latency. Preserve retries on a failed prediction and avoid opening an audio session.
3. Take expiry events from the same filtered jobs as recording and claiming. Run `./init.sh check` with Everystate on PATH, including the negative trace. Let Xcode manage simulator startup and require a nonempty passing UIKit suite. Check the displayed revision in both languages with `PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working`.

Reject a release that changes a spoken amount in these examples. Keep the response compression measurement separate from total network traffic. A browser library would add a download to the static page without fixing the stale dependency text.

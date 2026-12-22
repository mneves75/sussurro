# Keep the local API separate through a restart

P1 · Medium effort · Medium risk · High confidence · Reviewed at `8df20d3`, 2026-12-22. Independent of plans 007 and 008.

At `4658085`, `Sources/SussurroCore/Companion/CompanionServer.swift` stored its listener after waiting for readiness. A stop during that wait could miss the listener. Already accepted connections could use a different routing mode after restart.

## Implementation and replay

1. Register the pending listener before the first suspension. Reject completions and requests from a replaced listener. Cancel accepted connections on stop. Only a ready encrypted listener may issue a pairing code.
2. In `Sources/SussurroCore/Pipeline/DictationCoordinator.swift`, publish ports and pairing codes only for current settings. Changing the local API must preserve a copied Companion code.
3. Run `./init.sh check` with Everystate on PATH. In `Tests/SussurroCoreTests/CompanionAndSyncTests.swift`, pause the engine after receipt, restart as the local API, then release inference. The pending client must fail and no code may be issued. A slow transcription on an unchanged listener must succeed even when inference exceeds the entire receive window.

Keep the API on loopback. A connection failure before transmission cannot prove that the server waited for an authorized body. Stop if the test cannot distinguish transport failure from an intentional wait.

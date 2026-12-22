# Stop requests when the user cancels

P1 · Medium effort · Medium risk · High confidence · Reviewed at `8df20d3`, 2026-12-22. Independent of plans 007 and 009.

At `4658085`, `Sources/SussurroCore/Companion/CompanionClient.swift` checked the client configuration and deadline while waiting for a reply. Cancelling the Swift task could leave its connection active. Selecting local processing during pairing could also leave an outstanding handshake because both routing records were already nil.

## Implementation and replay

1. Scope the cancellation handler to the current connection. Check cancellation before sending and before using a second address. Keep the configuration check for unpairing. Preserve TLS 1.3 and certificate validation for every address.
2. In the session controller invalidate the pairing operation and synchronize the client when Local Only is selected mid-pairing. Preserve the routing choice when switching back. Keep the keyboard's Keychain access read-only. Only the host should remove a recognized obsolete credential, on the same actor that saves it.
3. Run `swift test --filter CompanionAndSyncTests`, then `./init.sh check`. Use the silent server in `Tests/SussurroCoreTests/CompanionAndSyncTests.swift`. Wait for a byte of TLS or request data before cancelling. The operation must return cancellation before the normal deadline. Reconfiguring must still return `notConfigured`, and a silent server must produce `replyTimeout` without another attempt.

Stop on a second send, a stale save or an accepted wrong certificate. Use synthetic pairings and never log credentials.

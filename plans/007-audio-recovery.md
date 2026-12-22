# Keep recoverable audio until its clip exists

P1 · Medium effort · Medium risk · High confidence · Reviewed at `8df20d3`, 2026-12-22. Independent of plans 008 and 009.

At `4658085`, `Sources/SussurroCore/Engine/AudioFileDecoder.swift` added 256 samples before checking the two-hour limit. In `ios/SussurroIOS/SussurroIOSApp.swift`, the app treated that error as permanent and removed the shared copy. Saving the text also allowed cleanup before the clip was committed.

## Implementation and replay

1. Compare the input duration with the limit without adding buffer space. Keep the decoded sample count check for each block. Only a known size above the byte cap should throw `fileTooLarge`. In `Tests/SussurroCoreTests/SecurityHardeningTests.swift`, the same WAV must pass at 1,600 samples and fail at 1,599.
2. Keep the existing order of `historyStore.prepend` and keyboard delivery. Wait for `historyStore.commitClip` when processing a recovery source. If the same ID already has text and lacks a clip, encode the missing clip without repeating recognition. Live keyboard delivery must stay asynchronous.
3. Run `./init.sh check` and `./init.sh check-models` with the installed weights. Check which model tests actually ran. In a clean simulator, run `xcodebuild test -project ios/SussurroIOS.xcodeproj -scheme SussurroIOS -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:'SussurroIOSTests/SussurroIOSTests/sharedInboxDropsOnlyFilesOverTheLimit()'`. The synthetic directory must retain empty and unreadable entries, drop the oversized copy and show the localized limit.

If audio persistence fails, leave the recovery source in place. Do not move file encoding back onto the live keyboard path or scan an existing user's inbox in a test.

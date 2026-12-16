# Keep the first word and the suggestion strip current

Follow-up to build 22, scoped to UIKit typing on iOS 26 or later. No changes to audio, gesture ranking, personal vocabulary, model weights or prediction eligibility.

1. In the serialized suite in `ios/SussurroIOSTests/KeyboardControllerTests.swift`, use the isolated TypingController and synthetic proxy. Reopen it during a confirmation, enter emojis with a synthetic Paste chip, and check that neither masks the next suggestion. Exercise compact, landscape and portrait grid frames and the last scroll position. Stage the cached model with `./Scripts/stage_ios_bundled_model.sh`. Run the iOS command below and confirm the new failing checks before editing product code.
2. In `ios/SussurroKeyboard/SussurroStripView.swift` end timed messages with their timer. In `KeyboardViewController.swift` hide Paste during emoji display and share the empty-field check with the action. Refresh a current prefix when the asynchronous indexes arrive, even with swipe disabled. Use the existing main-actor cancellation and field guards. Never retain field text to wait for a load.
3. In `Sources/SussurroCore/IOS/KeyboardAutocorrectEngine.swift` keep the noun in “minha saúde” and the verb in “Espero que a saude”. Check both language priorities with the checker unavailable. Keep the standalone noun default and one-Backspace undo. Run `swift test --filter KeyboardAutocorrectAndDictionaryTests` and the iOS command. Stop if a protected token changes or a test is skipped unexpectedly.
4. Document the simulator command and make the CI keyboard suite independent of speech weights. The release build must still contain the real bundled model.

```sh
xcodebuild test -project ios/SussurroIOS.xcodeproj -scheme SussurroIOS -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:SussurroIOSTests/KeyboardControllerTests
```

Expect a nonempty passing suite and whole rows in the attachments. Real-device typing remains a separate check.

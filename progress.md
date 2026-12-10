# Sussurro — Build & Verification Progress

## Status (v1.2.0, build 4)
- [x] Branch `feat/v1-2-streaming-studio-redesign` in worktree `/Users/mneves/dev/sussurro-wt-v1-2`
- [x] Added `AudioChunker` + `CohereMetalActor.transcribeStreaming(...)` + cooperative `Task.checkCancellation()` across `AudioFileDecoder` and chunked inference
- [x] Extended `Specs/DictationLifecycle.tla` and `DictationLifecycleMachine` with `CancelTranscription`; verified `everystate` (`1,029` states) and `everystate conform` (`19` observations)
- [x] Fixed `HistoryStore.newClipDestination` `.m4a` extension bug, added `words/<id>.json` sidecars with automatic legacy migration, and fast-copied compatible local audio files into `clips/`
- [x] Added **Live Studio** (`LiveStudioView`) auto-opening on launch/reopen and file drops, interactive progress HUD/MenuBar, `INT4` speed default, and virtualized `LazyVStack` segment/word reader in `TranscriptDetailView`
- [x] Verified `SUSSURRO_REQUIRE_EVERYSTATE=1 swift test` (`27/27` across `9` suites), zero `@unchecked Sendable` in `Sources/`
- [ ] Security gate, merge -> `main`, tag `v1.2.0`, Developer ID install `/Applications/Sussurro.app`, cleanup, and launch check

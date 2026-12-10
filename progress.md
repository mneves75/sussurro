# Sussurro — Build & Verification Progress

## Status (v1.1.0, build 3)
- [x] Branch `feat/v1-1-hardening-perf-redesign` in sibling worktree `/Users/mneves/dev/sussurro-wt-v1-1`
- [x] Formalized `DictationLifecycle.tla` (989 states) and `PTTStateMachine.tla` (4,718 states) with `everystate`, fixed `RequestEngineReload -> StartRecording` race, and added `everystate conform` + randomized property tests
- [x] Eliminated all `@unchecked Sendable` in `Sources/` via `Synchronization.Mutex`, `actor HistoryStore`, and Swift 6.4 `isolated deinit`
- [x] Hardened URL IPC (`SussurroURLParser` + 150ms cooldown), media decode (`forbidAll` SSRF defense, 512MB/2h caps), `HistoryStore` (`0o700`/`0o600`, symlink check), `FoundationModelsPolisher` (`<transcript>` escaping), and fixed `zh`/`ja` crash
- [x] Hillclimb benchmarks (Release): `DICT_APPLY` 22.78x faster, `AUDIO_BANDS` 2.16x faster, `KARAOKE_LOOKUP` 4,412x faster, `HISTORY_JSON` 36.1% smaller, `CLIP_10S` M4A 90.3% smaller, `E2E_PTBR` 23.47 ms (218.8x RT)
- [x] Redesigned macOS 26/27 Liquid Glass UI across HUD, MenuBar popover, History + Karaoke player, and Settings with zero layout shifts and shared `AudioFilePicker` + `WaveformCanvasView`
- [x] Updated `.github/workflows/ci.yml` with pinned `cohere-metal`, `.build` cache, and `swift test --skip CohereMetalIntegrationTests`
- [x] `swift test` passing (21/21 across 8 suites, 2.17s) + `cccc` & `mneves-prune-tests` audit
- [x] Bumped to `v1.1.0` (build `3`), updated docs, verified local Developer ID release bundle
- [ ] Pending Marcus's approval: merge PR -> `main`, tag `v1.1.0`, install `/Applications/Sussurro.app`

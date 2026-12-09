# Sussurro — Build & Verification Progress

## Status
- [x] Repository initialized at `/Users/mneves/dev/sussurro` (`main`)
- [x] Verified SwiftPM local linkage with `../cohere-metal`
- [x] Implemented `SussurroCore` headless library (15 files, Swift 6.4 strict concurrency)
- [x] Implemented `SussurroApp` Liquid Glass UI (MenuBarExtra, non-activating HUD `NSPanel`, History + Karaoke player, 6-tab Settings, AppIntents)
- [x] Generated `Icon.icns`, hardened runtime entitlements, `package_app.sh`, and Developer ID signature (`Developer ID Application: Marcus Neves (Q96FUTC5G8)`)
- [x] Complexity analysis (`cccc`) + pruned Swift Testing suite (10/10 passing across 6 suites, including live `pt-BR` 8-bit `CohereMetal` inference)
- [x] Independent code & security review (`research` subagent) + all High/Medium fixes applied & re-tested
- [x] Bumped to `v1.0.0` (build `2`), installed `/Applications/Sussurro.app`, verified `codesign --strict` & `spctl` (`source=Developer ID`), verified live `LSUIElement` process & `sussurro://` window creation (`CGWindowListCopyWindowInfo`)
- [x] Updated docs (`README.md`, `CHANGELOG.md`, `AGENTS.md`, `CLAUDE.md`, `LICENSE`, `SECURITY.md`, `.github/*`)
- [ ] Push `main` + tag `v1.0.0` to private GitHub repository `mneves75/sussurro`
- [ ] Publish Feynman report (`htmlgate`) & notify via OpenBot

## Architecture Notes
- Swift 6.4 / SwiftPM (`swift-tools-version: 6.2`), `macOS("26.0")` minimum deployment target.
- In-process `CohereMetal.Engine` isolated inside `actor CohereMetalActor: TranscriptionEngine`.
- Default profile: `pt` (`pt-BR`), `.clean` mode, 8-bit decoder (`int4: []`), Metal GPU encoder.
- Zero-vanishing-text pipeline: persist-before-paste, `IsSecureEventInputEnabled()` guard, multi-type `NSPasteboard` snapshot + transient UTIs + `changeCount`-guarded restore, `.privateState` `CGEvent` `⌘V` tagged with `syntheticEventUserData`.

# Plan 006: dependencies, CI, wire bytes and release 0.9.1

Status: done in 0.9.1 (build 25). Results are in `progress.md` and `docs/web-benchmarks.md`.

Base: `origin/main` at `0370a0b` (0.9.0, build 24). Branch: `t3/deps-perf-ui-overhaul`.
Host: Mac mini, Xcode 27.2, Swift 6.4.2, no code-signing identities and no App Store Connect key.

## Baselines measured on this host at 0370a0b

| Metric | Value | How |
| --- | --- | --- |
| `./init.sh check` (`--build-system native`) | fails: FoundationModels macro plugin not found | `./init.sh check` |
| Swift Build clean build with tests | 22 s | `swift build --build-tests` |
| Swift Build rebuild after touching every source | 10.4 s | same, after `touch` |
| Swift Build no-op rebuild | 1.0 s | same |
| Fast suite | 205/205 in 32 suites, 1.24 s test time, 3.6 s wall | `swift test --skip IntegrationTests` |
| Slowest test | `binaryCompanionPayloadSRB2CutsWireBytesOverFiftyPercentVsSRB1` 1.24 s | test log |
| CI `swift-core` job | 2m34s (test step 2m16s) | run 50524356136 |
| CI `ios-keyboard` job | 8m10s (xcodebuild step 7m43s) | run 50524356136 |
| Demo videos | 19.07 + 19.07 + 9.02 + 9.03 MB, H.264 1080p60 2.35 Mbps + AAC 222 kbps | `ffprobe` |
| `og-card.png` | 281,111 B | `ls -l` |

## Triage of the request

| Item | Decision | Reason |
| --- | --- | --- |
| Force-update dependencies | Do | `cohere-metal` is 5 commits behind (`3ff826a` → `6a63cfa`). Everystate 0.4.13, `actions/checkout` v7.0.1 and `actions/cache` v6.1.0 are already latest. |
| Native build system | Do | Deprecated by SwiftPM and fails on Xcode 27.2. Swift Build passes the suite. |
| Faster CI | Do | Target `ios-keyboard`: restore source times, enable Xcode compilation caching, skip native jobs on docs-only changes. Measure on the runner. |
| 50% fewer wire bytes | Do | Page load is ~46 KB with `preload="none"`. Video on play dominates. Re-encode the four demos and the OG card, keep SSIM ≥ 0.97. |
| Layout shifts | Re-verify | 0.9.0 recorded 0 shifts in 16 scenarios. Replay with `Scripts/measure_web.mjs` and fix only what it finds. |
| TLA+ / everystate | Re-verify | 14 specs and 1,442 trace observations exist. Rerun the checker and conformance. New machine only if a clear implicit one appears. |
| TLA-ts for TypeScript | N/A | No TypeScript in the project. |
| Electron skills, Cloudflare staging | N/A | Swift app plus GitHub Pages. |
| 100× faster, delete half the code | Report deltas | `progress.md` already records these as unmet. Remove only code proven dead. Legacy `SRB1` stays: shipped iOS clients may still send it. |
| Property tests for bugs | For bugs fixed in this round | Earlier rounds converted the historical set. |
| Prune tests | Do last | `cccc` plus `mneves-prune-tests`, evidence per removal. |
| aiforui polish skills, `~/dev/Skills` | Not installed on this host | Use `modern-web-guidance` and the existing replay instead. |
| App Store / TestFlight | Blocked | No signing identity and no `asc` credentials on this host. Report as needs-Marcus. |

## Order

1. Swift Build in `init.sh`, CI and docs. Draft PR for runner timings.
2. `cohere-metal` 6a63cfa in its own commit. Real Metal weights are absent here, so report real-weight Metal inference as unverified.
3. CI `ios-keyboard` speedups, measured on the runner.
4. Web replay, then video and image re-encode with SSIM and byte deltas.
5. Swift hill-climb on the slowest test and the fuzzy matcher, each with a before/after number.
6. Everystate and conformance rerun.
7. Code review, test prune, security gate, cross-model review.
8. Version 0.9.1 (25), docs, merge, tag. Store upload reported as blocked.

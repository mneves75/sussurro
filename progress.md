# Sussurro 0.4.1

- Base 5f6a675. Swift 6.4.4, Xcode 27.3. All 149 Swift tests passed. Clean build plus tests took 24.038 s. Tests alone took 2.412 s.
- The screenshot text “Ouvindo…” selects the WebKit path. WebKit reported startup before PCM and cancelled its only watchdog. A synthetic failure in createMediaStreamSource left a live track (0 stops, expected 1). No matching keyboard crash or Jetsam report was listed on the paired phone at 23:27. The blank view alone does not identify a crash cause.
- cccc scanned Sources and ios. Focus areas include keyboard capture, audio conversion, state transitions, persistence, IPC and Companion payloads. Use synthetic audio for regression checks.
- The WebKit page now releases tracks on setup failure. A synthetic page run passed release, PCM, stale-callback and track-end checks. Seven malformed rates previously returned invalid data. The regression and the audio-stream trace passed. The iOS simulator passed 8 tests after staging the cached model.

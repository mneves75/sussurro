# Landing page measurements

## 0.8.0 replay against 0.7.0 (2026-12-14)

Chrome 159.0.8154.59 loaded the only public page, `docs/index.html`, from a local HTTP server. Each run used a fresh profile, disabled caching, 240 ms latency, 80,000 B/s down and 40,000 B/s up. Both languages and both color schemes ran at each width. The cold load ended before any interaction.

| Measurement | 0.7.0 (`ce8cdc3`) | 0.8.0 |
| --- | ---: | ---: |
| Median initial response bytes including HTTP headers | 36,236 B | 35,904 B |
| Median encoded bodies, gzip level 6 and AVIF | 35,468 B | 35,136 B |
| Median bidirectional HTTP bytes at 375 and 1440 px | 39,033 B | 38,701 B |
| Median largest contentful paint at those widths | 836 ms | 830 ms |
| Median load event at those widths | 886 ms | 865 ms |
| Initial requests | 4 | 4 |
| Lines in HTML, CSS and JavaScript | 1,692 | 1,669 |
| Gap between the save notice and dictation indicator at 390 px, pt-BR | 597 px | 32 px |
| Shifts during the 768 px language switch, four runs | 4 | 0 |
| Full MP4, downloaded on demand | 11,386,088 B | 5,472,579 B |

Cold responses shrank by 0.92%. The full video shrank by 51.9%. The player requests it only after Play. The replay checks that playback advances and both caption tracks exist. The MP4 row counts file bytes separately from the browser's partial requests.

On an eight-profile concurrent run, first contentful paint stayed at 830 ms and median time to first byte changed from 244 to 246 ms. The median slowest observed event rose from 292 to 408 ms. These synthetic maxima include controlled key holds and browser scheduling. They are not a field INP estimate. No long task was reported. A second comparison ran one Portuguese light profile at a time in alternating order. Both builds produced a 40 ms maximum at 375 px. At 1440 px both produced a median of 420 ms. The longest event was pointerout after selecting Reader Segments, with zero measured handler time. For a complete response to every recorded request, including both keyboard images and the entire film once, the HTTP budget fell from 11,449,162 to 5,535,318 bytes. The interactive test pauses the film early, so it does not measure a completed download.

The page keeps native buttons, a single tab stop in the tab list, selected-state announcements, arrow/Home/End navigation and inactive panels outside the accessibility tree. The [UI SDK behavior guide](https://ui-sdk.dev/web.md), [Chrome guidance](https://developer.chrome.com/docs/modern-web-guidance) and [Vercel guidelines](https://vercel.com/design/guidelines) informed these checks. The demo remains self-contained with no third-party script, runtime UI package or external font request.

At 768 px, switching languages moved the tab buttons horizontally by up to 12 px. Each event scored 0.000511 with recent input, so ordinary CLS excluded all four. Equal grid columns keep the tab positions stable. At narrow widths, Dictation now sets the frame height and longer panels scroll inside it. Simply hiding inactive panels moved the next section twice during a simulated tab switch, so that approach was discarded.

| Baseline language switch at 768 px | Light | Dark | Affected tab movement | Final |
| --- | ---: | ---: | --- | --- |
| English to Portuguese | 8,815 ms | 8,814 ms | Files −11.88 px, Reader +11.45 px, Keyboard +7.06 px | 0 events |
| Portuguese to English | 8,829 ms | 8,828 ms | Files +11.88 px, Reader −11.45 px, Keyboard −7.06 px | 0 events |

Times above are milliseconds from navigation when the shift occurred. The script records rectangles and recent input for every event. The film and keyboard images already reserve intrinsic dimensions. The reader uses tabular numerals. No skeleton or remote font was needed.

The final 16 runs at 375, 390, 768 and 1440 px recorded **zero layout shifts**, including those immediately after interaction. They covered the theme and language controls, ten input ownership cases per run, cancellation and restart, all Reader modes, playback and seeking, keyboard navigation, denied clipboard access and video startup. The script checks accessible control names in Chrome's accessibility tree. A separate 320 px run in both languages and themes with invalid stored preferences and motion enabled also passed.

Run from the repository root with Node 26 and Chrome. Set `CHROME` to override the macOS executable path.

```sh
PROBE=1 node Scripts/measure_web.mjs ce8cdc3
PROBE=1 node Scripts/measure_web.mjs working
WIDTHS=390,768 PROBE=1 node Scripts/measure_web.mjs ce8cdc3 .scratch/attempts/tablet-before
WIDTHS=390,768 PROBE=1 node Scripts/measure_web.mjs working .scratch/attempts/tablet-after
```

The third command intentionally exits nonzero on the old tablet shifts. Each run saves screenshots and JSON under its output directory, by default `.scratch/attempts/<revision>`. Match each shift's timestamp with the preceding action. Entries include the score, recent-input flag, source nodes and before/after rectangles. The script removes its own temporary Chrome profiles.

## 0.6.0 (2026-12-14) — Potato 2 Wire & CLS Pass

On 2026-12-14 across all 8 throttled Chrome slow-3G cache-disabled scenarios (`{375, 1440} × {pt-BR, en-US} × {light, dark}`, `240 ms` RTT, `80,000 B/s` down, `40,000 B/s` up) plus viewport sweep `320..1440 px`:

| Measurement | Baseline (`bdd5a00` Desktop / Mobile) | After `0.6.0` | Delta |
| --- | ---: | ---: | ---: |
| Cold-load HTTP wire response bytes (`requests`) | `126,307 B` (`9`) / `73,713 B` (`7`) | **`36,232 B` (`4`)** | **`-71.3%` / `-50.8%`** |
| Encoded response body bytes (gzip + AVIF) | `124,784 B` / `72,621 B` | **`35,464 B`** | **`-71.6%` / `-51.2%`** |
| Layout shifts (`shifts`, `recentShifts`, `shiftSum`) | Desktop `0` / Mobile Reader up to `974→905→764` height jumps | **`0` / `0` / `0.000000`** | **`0` CLS across all 8** |
| Reader `.frame-body` locked height (Segments / Words / Text) | Unstable on mobile | **`663 px` desktop, `1,238 px` mobile pt-BR, `1,157 px` mobile en-US** | **0 px variance** |
| CSS + Total Web LOC (`index.html`, `styles.css`, `app.js`) | `2,051` CSS / `3,304` total | **`586` CSS / `1,692` total** | **`-71.4%` CSS / `-48.8%` total** |

Key changes verified in the 8-run Playwright/CDP harness:
- Replaced PNG/WebP/JPEG/external SVG chrome with inline wave SVG mark + favicon, single `6,540 B` cold hero `keyboard.avif`, and deferred `#panel-ios` previews (`keyboard-verb.avif` + `keyboard-noun.avif` loaded on tab activation with `<noscript>` fallbacks).
- Eliminated the inline `<head>` script via `@media (scripting: enabled)` + `@media not (scripting: enabled)` in `@layer motion`, removing CSP script risk while stacking `.panel.is-inactive` in a single CSS grid cell (`visibility: hidden`, pre-marked in HTML).
- Modernized `docs/styles.css` into `@layer reset, tokens, base, components, layout, motion;` using `light-dark()`, logical properties, `content-visibility: auto`, tabular numbers, and mobile Reader height reservation (`min-block-size: 590px` / `560px`).
- Preserved pointer/keyboard input ownership FSM (`Escape`, `blur`, `pointercancel`, `lostpointercapture`), `inert` inactive panels, and live `aria-valuetext` on `#scrubber`.

## Historical 0.5.1 (2026-12-12)

On 2026-12-12 the single public HTML page transferred **55.7% fewer response body bytes** on a cold load than revision `7c47639`. Chrome recorded zero layout shifts in the four final runs, including shifts immediately after input.

| Measurement | Before | After |
| --- | ---: | ---: |
| Initial response bodies, gzip for text and SVG | 127,130 B | 56,304 B |
| Poster at 1440 × 810 | 86,215 B JPEG | 20,010 B AVIF |
| Each 64 px icon request | 5,394 B PNG | 2,934 B lossless WebP |
| Complete on-demand MP4 | 24,935,493 B | 11,386,088 B |
| Reader clock mutations during playback, pause and seek | 95–96 | 2 |

The 45-second video keeps H.264, stereo AAC and both caption tracks. The 54.3% smaller file trades 1080p60 for 720p30. Chrome started playback on both viewport sizes. No MP4 request occurred before pressing Play. The table counts encoded response bodies, including the separate favicon request observed with cache disabled. It excludes request headers, transport overhead and native app traffic. The MP4 row measures file size separately from cold load.

## What moved

| Trigger | Before | Fix |
| --- | --- | --- |
| English startup and either language switch | Hero and product section shifted by a score of 0.018324 on mobile or 0.018248 on desktop. Portuguese startup was stable. | Reserve space for the longer translation in the intro, navigation and buttons. Keep arrows in their own grid column. |
| Cancel and restart | Each click shifted mobile transcript content by 0.009491 in Portuguese or 0.003435 in English. Desktop status moved by 0.000043 or 0.000027. | Size the status for its longest label and give controls their own content-sized row. Keep pending chunks in the layout. |
| Dictation | An intermediate desktop run caught a 0.000016 caret shift. | Reserve the pending text and hide its caret until completion. |
| Reader mode | The frame shrank up to 246 px on mobile and 58 px on desktop, including changes outside the visible viewport. | Reserve the eight timestamped rows. The frame stayed at 1,237 px in mobile Portuguese, 1,139 px in mobile English and 662 px on desktop throughout the mode changes. |

The reader updates its clock only when the displayed second changes. The simulated highlights follow the slider's 100 ms steps. This does not change native transcription timestamps. System fonts, tabular numbers and explicit media dimensions were already present. The page keeps its native controls and local assets. The [UI SDK guidance](https://ui-sdk.dev/web.md) informed the keyboard and naming checks. No SDK script or CDN dependency was added.

## Repeat the checks

1. Serve `docs/` locally with gzip for HTML, CSS, JS and SVG and byte ranges for MP4. Use a fresh Chrome profile for each combination of pt-BR and en-US with 375 × 812 touch/dark and 1440 × 900 desktop/light. The measured browser was Chrome 159.0.8154.59 driven by Playwright. Disable caching and set 240 ms latency, 80,000 B/s down and 40,000 B/s up.
2. Record the Performance panel from navigation. Include layout shifts with recent input and inspect affected nodes. After load, before playback, sum the responses with the following console expression.

   ```js
   ["navigation", "resource"].flatMap(type => performance.getEntriesByType(type))
     .reduce((bytes, entry) => bytes + entry.encodedBodySize, 0)
   ```

3. Change theme, switch language and back, hold Space on the dictation button for 400 ms, release, open File, cancel and restart. In Reader select Words, play for about 1.5 seconds, pause, switch to Segments, seek to zero and select Text. Compare `document.querySelector(".frame-body").offsetHeight` between modes. Observe `#time-now` with a child-list MutationObserver during playback and seeking.
4. Open Keyboard, return with Home, deny clipboard access and verify that Copy selects the command for manual copying. Start the film and confirm that playback advances. An invalid stored language should fall back to the browser locale.
5. With reduced motion, use Left, Right, End and Home on the tabs. Check that focus follows selection and a single tab panel is exposed. Confirm slider bounds of 00:00 and 00:48 and check button names. Both languages passed. No horizontal page overflow was found at widths of 320, 375, 390, 430, 640, 768, 960, 961, 1024, 1280 and 1440 px.

These are local lab results. They do not cover Safari, Firefox, the live CDN or every possible viewport. See [Chrome's modern web guidance](https://developer.chrome.com/docs/modern-web-guidance) and [Vercel's interface guidelines](https://vercel.com/design/guidelines).

# Landing page measurements

## 0.14.1 (build 39)

The reader’s 12 px timestamp text used the main accent on a tinted stage. The light theme had about 4.2 to 1 contrast. The darker ink now clears 4.5 to 1 on the stage and its hover tint. The dark theme keeps the existing accent. Recheck the reader in both themes, including an inactive timestamp and the current word.

## 0.14.0 (build 38)

The release link and both sets of instructions now point to Keyboard → Learning. The [web checks](../Scripts/measure_web.mjs) exercise both themes, localized film links, the install destination and cancellation after scrolling. See [release verification](../progress.md).

## 0.13.0 (build 35) release label

On December 28, 2026, `PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working` passed all 16 scenarios in pt-BR and en-US, light and dark, on an M5 Pro Mac with zero layout shifts, including zero after recent input (`shiftSum=0`, `recentShifts=0`). Both films loaded on request in every scenario (`filmRequests: 2`). Median wire response was 46,815 B (46,046 B encoded body) and median LCP 1,060 ms (1,004–1,408 ms). Only the version label, release link anchor and meta descriptions changed on the page.

## 0.12.3 (build 34) release label

On December 27, 2026, the working tree passed all 16 Chrome scenarios in both languages and themes at 375, 390, 768 and 1440 px. Both films loaded on request. Layout shifts and shifts after recent input were zero.

## 0.12.2 (build 33) release label

On December 26, 2026, `PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working` passed all 16 scenarios on an M4 Mac mini with zero layout shifts, including zero after recent input. Both films loaded on request in every scenario. The median initial response was 46,821 B, 4 B less than build 32. Median largest contentful paint was 1,502 ms (1,084–2,088), while a secret scan ran on the same Mac. Only the version and the release label changed on the page.

## 0.12.1 (build 32) release label

On December 25, 2026, `PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working` passed all 16 scenarios on an M4 Mac mini with zero layout shifts, including zero after recent input. Both films loaded on request in every scenario. The median initial response was 46,825 B, 4 B more than build 31. Median largest contentful paint was 1,222 ms (1,072–1,492). Only the version changed on the page.

## 0.12.0 (build 31) release label and keyboard copy

On December 24, 2026, the Mac was busy with other builds, and 16 browsers at once did not start in time. The replay therefore ran one width after the other: `PROBE=1 WIDTHS=375 node Scripts/measure_web.mjs working`, then 390, 768 and 1440. Chrome still missed its 12 s start limit in some scenarios, and two browsers hung at a screenshot until they were stopped. Those scenarios ran again, the last two with one browser at a time. All 16 passed with zero layout shifts, including zero after recent input. Both films loaded on request in every scenario. The median initial response was 46,821 B, 9 B more than build 30. Only text changed. The time to the largest contentful paint is left out, because the other builds slowed it down.

The new release label stays on one line at 320, 375 and 390 px in both languages, and the page does not scroll sideways. This was measured separately in Chrome.

## 0.11.0 (build 30) release label and keyboard copy

On December 23, 2026, `PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working` passed all 16 scenarios with zero layout shifts, including zero after recent input. Both films loaded on request in every scenario. The median initial response was 46,812 B, 46 B more than build 29, because the keyboard paragraph is one sentence longer. Median largest contentful paint was 1,150 ms (1,000–1,308). Only text changed on the page, so the difference from build 29 is noise between runs.

The new release label stays on one line at 320, 375 and 390 px in both languages, and the page does not scroll sideways. This was measured separately in Chrome.

## 0.10.0 (build 29) bilingual release link

On December 22, 2026, `PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working` tested both locales and themes at four widths. The first translation wrapped the release link onto a second line in Portuguese. Shortening both labels kept the link on one line. All 16 scenarios passed with zero layout shifts, including zero shifts after recent input. Both films loaded on request in every scenario. After adding a content security policy, setting the referrer policy and correcting the dependency revision in both languages, the replay measured 46,682 B and 1,414 ms for median initial responses and largest contentful paint.

A delayed visibility update could let the timer announce a paste after scrolling away. The demo now uses the last observer entry and checks its position again when the timer fires. The harness compares both installation instructions with the locked Swift revision. The final build 29 replay measured 46,766 B and 1,506 ms with no shifts in all 16 scenarios. These are single runs on a shared host. The new check and policy have a small byte cost.

## 0.9.1 (build 25) AV1 films and JPEG social card

On December 21, 2026, `PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working` replayed all 16 throttled, cache-disabled Chrome scenarios across both locales and both themes. Chrome reported smooth AV1 decoding, so the page chose the `.av1.mp4` films. The base revision `0370a0b` and this build ran back to back on the same Mac mini.

| Per scenario | 0.9.0 (`0370a0b`) | 0.9.1 (build 25) | Delta |
| --- | ---: | ---: | ---: |
| Bytes fetched after input (both films, en-US) | 28,134,115 B | 11,545,330 B | −59.0% |
| Initial HTTP wire response bytes | 46,047 B | 46,539 B | +492 B (+1.1%) |
| Median largest contentful paint (back to back) | 1,472 ms | 1,300 ms | run-to-run noise |
| Layout shift events across 16 runs | 0 | 0 | 0 |
| Events flagged as recent input | 0 | 0 | 0 |

| Film | Before | AV1 (VMAF) | H.264 fallback (VMAF) |
| --- | ---: | ---: | ---: |
| `festa-pt-BR` | 19,069,003 B | 7,974,498 B (96.08) | 14,838,680 B (96.27) |
| `festa-en-US` | 19,071,689 B | 7,898,333 B (96.04) | 14,764,928 B (96.28) |
| `voo-pt-BR` | 9,032,076 B | 3,610,708 B (96.94) | 7,663,584 B (97.53) |
| `voo-en-US` | 9,021,898 B | 3,606,469 B (96.94) | 7,623,574 B (97.55) |
| Total | 56,194,666 B | 23,090,008 B (−58.9%) | 44,890,766 B (−20.1%) |

VMAF compares each new file with the previous 1080p60 film. `og-card` moved from a 281,111 B PNG to a 65,747 B progressive JPEG. In a served copy with a corrupted AV1 file, Chrome switched to H.264 and was playing 3.9 s in with the error panel hidden. With both files corrupted the panel appeared (`MEDIA_ERR_SRC_NOT_SUPPORTED`). The ownership probe's settle never ran more than 50 ms late. Safari and Firefox were not replayed.

## 0.9.0 (build 24) preload, containment & asset cleanup

On December 19, 2026, `PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working` replayed all 16 throttled cache-disabled Chrome scenarios (`240 ms` RTT, `80,000 B/s` down, `40,000 B/s` up) across both locales and both themes before and after adding `<link rel="preload" as="image" href="./assets/filmes/festa.avif" fetchpriority="high" type="image/avif">`, `contain-intrinsic-block-size: auto 34rem`, `contain: layout style paint` on `.app-frame`, `@media (forced-colors: active)` borders, and the `--progress` CSS custom property. Four unreferenced legacy assets (`docs/assets/sussurro.mp4`, `en.vtt`, `pt.vtt`, `keyboard.avif`, 5,481,100 B total) were removed from the repository.

| Median per scenario (16 runs) | 0.8.2 (`0a14453`) | 0.9.0 (build 24) | Delta |
| --- | ---: | ---: | ---: |
| Initial requests | 4 | 4 | 0 |
| Initial HTTP wire response bytes | 46,009 B | 46,047 B | +38 B |
| Largest contentful paint (range) | 1,282.0 ms (1,016–1,400) | 1,014.0 ms (992–1,336) | −268.0 ms (−20.9%) |
| First contentful paint (range) | 1,236.0 ms (976–1,344) | 876.0 ms (824–1,320) | −360.0 ms (−29.1%) |
| Load event | 1,239.8 ms | 1,004.8 ms | −235.0 ms (−19.0%) |
| TTFB | 247.3 ms | 242.7 ms | −4.6 ms |
| Slowest observed interaction event | 148.0 ms | 192.0 ms | +44.0 ms |
| Layout shift events across 16 runs | 0 | 0 | 0 |
| Events flagged as recent input | 0 | 0 | 0 |
| Console/page errors | 0 | 0 | 0 |

All 16 scenarios passed with zero layout shifts and zero recent-input shifts. One run observed a 159 ms long task (`maxLongTask=159`, baseline `0`) during concurrent browser scheduling; these are single-machine lab measurements, not field CWV/INP guarantees.

## 0.8.2 release link

The December 16 replay of the build 23 page repeated all 16 Chrome scenarios below. Both the overall and recent-input shift counts remained zero. Median encoded bodies, responses and total HTTP bytes were 45,240 B, 46,009 B and 48,805 B respectively.

## 0.8.1 keyboard copy

On December 16, 2026, `PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working` exercised both locales and both themes in Chrome. All 16 scenarios completed with zero layout shifts, including zero with recent input. Median initial transfer was 45,240 B of encoded bodies, 46,009 B for responses and 48,805 B including request headers. This checks the documentation site. The [keyboard tests](ios-benchmarks.md) use UIKit.

## 0.8.0 with the two localized demos

The site changed during the release. This final comparison uses the superseding 0.7.0 page at `3e1cdfa` as the baseline for the same four videos. The older single-film comparison below remains separate. Chrome ran the one public HTML page at 375, 390, 768 and 1440 px with both languages and themes. Each profile used a fresh cache-disabled browser, 240 ms of latency, 80,000 B/s down and 40,000 B/s up.

| Median per scenario unless stated | 3e1cdfa | 0.8.0 |
| --- | ---: | ---: |
| Initial requests | 4 | 4 |
| Encoded response bodies | 45,484 B | 45,196 B |
| Initial HTTP responses | 46,253 B | 45,965 B |
| Initial requests and responses | 49,063 B | 48,761 B |
| Largest contentful paint | 1,364 ms | 1,256 ms |
| First contentful paint | 1,296 ms | 1,234 ms |
| Empty gap in Portuguese dictation at 390 px | 597 px | 32 px |
| Layout shift events across 16 runs | 30 | 0 |
| Events flagged as recent input | 26 | 0 |

Cold response traffic fell 0.62%. The largest contentful paint changed by 108 ms in this pass. Encoding work overlapped part of the baseline, so use these timings as observations. The controlled measurements below also show slower cases. Both demos advanced past 0.2 seconds with the correct 59 or 36 second duration and loaded nonempty captions in the selected language. No MP4 loaded before interaction. The player is paused early during the replay. If every requested response were transferred in full, the median HTTP budget including both films in one language would fall from 63,043,181 to 28,193,380 bytes (55.28%).

A second 16-run pass again recorded zero shifts. Median LCP was 1,052 ms. The median from initiating a click to observing at least 0.2 seconds of playback was 6.48 s for Surprise party and 5.36 s for Flight change. This includes scrolling, polling and buffering. The largest single observed event reached 1,976 ms during concurrent testing. These are lab measurements under throttling, with no field responsiveness guarantee.

### All observed movement

Each cell lists the time in milliseconds from navigation for each event, rounded to the nearest millisecond. R indicates Chrome reported recent input. Several early events have this flag even though they preceded the scripted interactions. The final column covers both themes. The replay writes timestamps, input flags, scores and source rectangles to its per-scenario JSON.

| Width | Language | Baseline light | Baseline dark | Final events |
| ---: | --- | --- | --- | ---: |
| 375 | pt-BR | 1518 R | 1221 R | 0 |
| 375 | en-US | 1314 R | 1309 R | 0 |
| 390 | pt-BR | 1286 R, 9766 R, 10501 R | 1295 R, 9972 R, 10124 R | 0 |
| 390 | en-US | 1009 R, 9674 R, 9827 R | 1283 R, 10052 R, 10218 R | 0 |
| 768 | pt-BR | 9955 R | 9670 R | 0 |
| 768 | en-US | 1006 R, 9545 R | 1312 R, 9984 R | 0 |
| 1440 | pt-BR | 1009, 9671 R | 1402, 10154 R | 0 |
| 1440 | en-US | 1292, 10032 R | 1750, 10452 R | 0 |

- The late film picker changed the centered desktop video's position by 23.5 px and pushed content out of view on phones. Both choices now participate in layout before the script enables them. Without scripting the fallback links remain available.
- The release link changed width as the English copy arrived. The link and arrow now share stable grid columns. At 768 px, equal tab widths keep the controls still across language changes.
- The demo cursor moved up to 35 px when the example changed language. The insertion mark now follows the text as an inline border. It no longer occupies a separate layout box. Long inactive panels no longer determine the height of the dictation demo.
- The images already reserve their dimensions and the timers use tabular numerals. The test exercises theme and language changes, touch and keyboard ownership, the file flow, the reader, clipboard denial, seeking, film selection and caption loading.

### Video transfer

| Demo | Language | Original bytes | New bytes | Mean sampled VMAF |
| --- | --- | ---: | ---: | ---: |
| Surprise party | en-US | 42,570,903 | 19,071,689 | 95.40 |
| Surprise party | pt-BR | 42,849,620 | 19,069,003 | 95.40 |
| Flight change | en-US | 20,152,195 | 9,021,898 | 95.12 |
| Flight change | pt-BR | 20,287,741 | 9,032,076 | 95.02 |

The four localized files total 56,194,666 bytes, down from 125,860,459 (55.35%). Two-pass H.264 at 2,350 and 1,740 kbit/s respectively preserves 1920 × 1080, 60 fps, all frames and fast start. FFmpeg compared every fifth frame. The AAC and embedded subtitle packet hashes matched, as did extracted timed cues. The external VTT files are unchanged. Video re-encoding is lossy.

Run with Node 26 and Chrome. The baseline command intentionally fails on recorded shifts.

~~~sh
PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs 3e1cdfa
PROBE=1 WIDTHS=375,390,768,1440 node Scripts/measure_web.mjs working
~~~

## Earlier single-film comparison against ce8cdc3 (2026-12-14)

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

The 16 single-film runs at 375, 390, 768 and 1440 px recorded **zero layout shifts**, including those immediately after interaction. They covered the theme and language controls, ten input ownership cases per run, cancellation and restart, all Reader modes, playback and seeking, keyboard navigation, denied clipboard access and video startup. The script checks accessible control names in Chrome's accessibility tree. A separate 320 px run in both languages and themes with invalid stored preferences and motion enabled also passed.

Run from the repository root with Node 26 and Chrome. Set `CHROME` to override the macOS executable path.

```sh
PROBE=1 node Scripts/measure_web.mjs ce8cdc3
PROBE=1 node Scripts/measure_web.mjs ae6d108
WIDTHS=390,768 PROBE=1 node Scripts/measure_web.mjs ce8cdc3 .scratch/attempts/tablet-before
WIDTHS=390,768 PROBE=1 node Scripts/measure_web.mjs ae6d108 .scratch/attempts/tablet-after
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

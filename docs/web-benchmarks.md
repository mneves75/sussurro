# Landing page measurements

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

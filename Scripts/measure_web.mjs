import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { mkdir, mkdtemp, rm, readFile, stat, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { extname, resolve } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { gzipSync } from "node:zlib";
import { checkFilmTarget, checkInstallTargets } from "./site_targets.mjs";

const revision = process.argv[2] || "working";
const out = resolve(process.argv[3] || ".scratch/attempts/" + revision.replace(/[^a-z0-9.-]/gi, "_"));
const chrome = process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const mime = {
  ".html": "text/html", ".css": "text/css", ".js": "text/javascript",
  ".svg": "image/svg+xml", ".avif": "image/avif", ".webp": "image/webp",
  ".jpg": "image/jpeg", ".png": "image/png", ".mp4": "video/mp4", ".vtt": "text/vtt",
};
const files = new Map();
const requests = [];
const server = createServer(async (req, res) => {
  const [, scenario, ...parts] = new URL(req.url, "http://localhost").pathname.split("/");
  const path = parts.join("/") || "index.html";
  const type = mime[extname(path)];
  if (!type || !/^(?:assets\/(?:filmes\/)?)?[\w.-]+$/.test(path)) {
    res.writeHead(404).end();
    return;
  }
  try {
    if (!files.has(path)) files.set(path, revision === "working" ? await readFile("docs/" + path) :
      execFileSync("git", ["show", revision + ":docs/" + path], { maxBuffer: 64 * 1024 * 1024 }));
    const file = files.get(path);
    const gzip = /^(text\/|image\/svg)/.test(type) && req.headers["accept-encoding"]?.includes("gzip");
    const range = req.headers.range?.match(/^bytes=(\d+)-(\d*)$/);
    let body = gzip ? gzipSync(file, { level: 6 }) : file;
    const headers = { "Content-Type": type, "Accept-Ranges": "bytes" };
    if (gzip) headers["Content-Encoding"] = "gzip";
    if (range) {
      const start = Number(range[1]);
      const end = range[2] ? Math.min(Number(range[2]), body.length - 1) : body.length - 1;
      headers["Content-Range"] = "bytes " + start + "-" + end + "/" + body.length;
      body = body.subarray(start, end + 1);
    }
    headers["Content-Length"] = body.length;
    const requestBytes = Buffer.byteLength(
      [req.method + " " + req.url + " HTTP/" + req.httpVersion,
        ...Array.from({ length: req.rawHeaders.length / 2 }, (_, i) =>
          req.rawHeaders[2 * i] + ": " + req.rawHeaders[2 * i + 1]), "", ""].join("\r\n"),
    );
    res.writeHead(range ? 206 : 200, headers);
    requests.push({ scenario, path, range: req.headers.range, requestBytes, bodyBytes: body.length,
      responseHeaderBytes: Buffer.byteLength(res._header) });
    res.end(body);
  } catch (error) {
    res.writeHead(404).end();
    console.error(path, error.message);
  }
});

await mkdir(out, { recursive: true });
await new Promise(ok => server.listen(0, "127.0.0.1", ok));
const origin = "http://127.0.0.1:" + server.address().port;

async function waitFor(check, timeout = 12000) {
  const deadline = Date.now() + timeout;
  do {
    const result = await check();
    if (result) return result;
    await sleep(100);
  } while (Date.now() < deadline);
  throw new Error("Timed out after " + timeout + " ms");
}

async function measure({ width, height, mobile, lang, theme }) {
  const name = [width, lang, theme].join("-");
  const profile = await mkdtemp(resolve(out, "chrome-"));
  const child = spawn(chrome, [
    "--headless", "--disable-gpu", "--disable-background-networking", "--disable-component-update",
    "--no-first-run", "--remote-debugging-port=0", "--user-data-dir=" + profile, "about:blank",
  ], { stdio: "ignore" });
  const exit = new Promise(ok => { child.once("exit", ok); child.once("error", ok); });
  let ws;
  try {
    const port = await waitFor(() => readFile(profile + "/DevToolsActivePort", "utf8").then(v => v.split("\n")[0], () => false));
    const tabs = await (await fetch("http://127.0.0.1:" + port + "/json/list")).json();
    const tab = tabs.find(t => t.type === "page");
    ws = new WebSocket(tab.webSocketDebuggerUrl);
    await new Promise((ok, fail) => { ws.addEventListener("open", ok); ws.addEventListener("error", fail); });
    let id = 0;
    const pending = new Map();
    const errors = [];
    const wire = [];
    ws.onmessage = ({ data }) => {
      const msg = JSON.parse(data);
      if (msg.id) {
        const { resolve, reject } = pending.get(msg.id);
        pending.delete(msg.id);
        if (msg.error) reject(new Error(msg.error.message));
        else resolve(msg.result);
      } else if (msg.method === "Runtime.exceptionThrown") {
        errors.push(msg.params.exceptionDetails.exception?.description || msg.params.exceptionDetails.text);
      } else if (msg.method === "Network.loadingFinished") wire.push(msg.params);
    };
    const send = (method, params = {}) => new Promise((resolve, reject) => {
      pending.set(++id, { resolve, reject });
      ws.send(JSON.stringify({ id, method, params }));
    });
    const evaluate = async expression => {
      const { result, exceptionDetails } = await send("Runtime.evaluate", { expression, returnByValue: true });
      if (exceptionDetails) throw new Error(exceptionDetails.exception?.description || exceptionDetails.text);
      return result.value;
    };
    ws.onclose = () => pending.forEach(({ reject }) => reject(new Error("Chrome disconnected")));
    await send("Page.enable");
    await send("Runtime.enable");
    await send("Network.enable");
    await send("Network.setCacheDisabled", { cacheDisabled: true });
    await send("Network.emulateNetworkConditions", {
      offline: false, latency: 240, downloadThroughput: 80000, uploadThroughput: 40000, connectionType: "cellular3g",
    });
    await send("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: mobile ? 2 : 1, mobile });
    await send("Emulation.setTouchEmulationEnabled", { enabled: mobile });
    await send("Emulation.setEmulatedMedia", {
      features: [{ name: "prefers-color-scheme", value: theme }, { name: "prefers-reduced-motion", value: "reduce" }],
    });
    await send("Page.addScriptToEvaluateOnNewDocument", { source: "(" + function (language) {
      localStorage.setItem("sussurro-lang", language);
      window.shifts = [];
      window.timings = { lcp: 0, longestTask: 0, slowestEvent: 0 };
      for (const [type, key] of [["largest-contentful-paint", "lcp"], ["longtask", "longestTask"], ["event", "slowestEvent"]]) {
        new PerformanceObserver(list => {
          for (const entry of list.getEntries()) {
            timings[key] = Math.max(timings[key], key === "lcp" ? entry.startTime : entry.duration);
          }
        }).observe({ type, buffered: true, durationThreshold: 16 });
      }
      window.actions = [{ name: "initial navigation", at: 0 }];
      new PerformanceObserver(list => shifts.push(...list.getEntries().map(entry => ({
        time: entry.startTime, value: entry.value, recent: entry.hadRecentInput,
        sources: entry.sources.map(({ node, previousRect, currentRect }) => ({
          node: node?.nodeName, id: node?.id, class: node?.getAttribute?.("class"),
          from: previousRect.toJSON(), to: currentRect.toJSON(),
        })),
      })))).observe({ type: "layout-shift", buffered: true });
    } + ")(" + JSON.stringify(lang) + ")" });
    const pageURL = origin + "/" + name + "/";
    await send("Page.navigate", { url: pageURL });
    await waitFor(() => evaluate('document.readyState === "complete" && document.querySelector(".watch:not([hidden])") !== null'));
    await sleep(900);
    const load = await evaluate(`(() => {
      const nav = performance.getEntriesByType("navigation")[0];
      return { ttfb: nav.responseStart, fcp: performance.getEntriesByName("first-contentful-paint")[0]?.startTime,
        load: nav.loadEventEnd, lcp: timings.lcp };
    })()`);
    assert.ok(load.fcp > 0 && load.lcp > 0);
    const localRequests = () => requests.filter(row => row.scenario === name);
    const initial = localRequests();
    const initialWire = wire.reduce((total, row) => total + row.encodedDataLength, 0);
    assert.equal(await evaluate("document.documentElement.lang"), lang);
    if (revision === "working") {
      const { pins } = JSON.parse(await readFile("Package.resolved", "utf8"));
      const pin = pins.find(pin => pin.identity === "cohere-metal");
      assert.equal(await evaluate(`document.querySelector('[data-i18n="inst.s1Text"] > code').textContent`), pin.state.revision.slice(0, 7));
      const version = (await readFile("version.env", "utf8")).match(/^MARKETING_VERSION=(.+)$/m)[1];
      assert.equal(await evaluate('document.querySelector(".release-link strong").textContent'), version);
      checkInstallTargets(await evaluate(`({
        install: document.querySelector('[data-i18n="hero.ctaInstall"]').closest("a").href,
        source: document.querySelector('[data-i18n="hero.ctaGithub"]').closest("a").href,
        clone: document.querySelector("#install #cmd-clone").textContent.trim(),
        banner: document.querySelector('meta[name="apple-itunes-app"]').content,
      })`), pageURL);
      assert.equal(await evaluate(`document.querySelector('[data-i18n="rel.tap"]').textContent`), lang === "pt-BR" ? "Com um toque" : "Tap a suggestion");
      assert.match(await evaluate(`document.querySelector('[data-i18n="inst.keyboard"]').textContent`), lang === "pt-BR" ? /Ajustes/ : /Settings/);
      assert.equal(await evaluate("document.querySelectorAll('.reqs > div > dt + dd:not(:empty)').length"), 4);
      assert.match(await evaluate(`document.querySelector('[data-i18n="inst.reqToolsVal"]').textContent`), /Xcode 27.*XcodeGen/);
    }
    assert.ok(initial.every(row => !row.path.endsWith(".mp4")), "video moved to cold load");
    assert.equal(await evaluate("document.documentElement.scrollWidth"), width);
    const mark = label => evaluate("actions.push({ name: " + JSON.stringify(label) + ", at: performance.now() })");
    const screenshot = async label => {
      const { data } = await send("Page.captureScreenshot", { format: "png" });
      await writeFile(resolve(out, name + "-" + label + ".png"), Buffer.from(data, "base64"));
    };
    await screenshot("hero");
    assert.ok(await evaluate('PerformanceObserver.supportedEntryTypes.includes("layout-shift")'));
    const gap = await evaluate('document.querySelector("#hud").getBoundingClientRect().top - document.querySelector(matchMedia("(max-width: 1020px)").matches ? "#safe-badge" : ".doc-window").getBoundingClientRect().bottom');
    const controls = async () => {
      const { nodes } = await send("Accessibility.getFullAXTree");
      const visible = nodes.filter(n => ["tab", "button", "slider", "link"].includes(n.role.value));
      assert.deepEqual(visible.filter(n => !n.name?.value), []);
      assert.equal(visible.filter(n => n.role.value === "tab").length, 4);
    };
    await controls();

    async function click(selector, label) {
      await mark(label);
      const { x, y } = await evaluate("(" + function (selector) {
        const el = document.querySelector(selector);
        el.scrollIntoView({ block: "center", behavior: "instant" });
        const r = el.getBoundingClientRect();
        return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
      } + ")(" + JSON.stringify(selector) + ")");
      if (mobile) {
        await send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x, y }] });
        await send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
      } else {
        await send("Input.dispatchMouseEvent", { type: "mousePressed", x, y, button: "left", clickCount: 1 });
        await send("Input.dispatchMouseEvent", { type: "mouseReleased", x, y, button: "left", clickCount: 1 });
      }
      await sleep(100);
    }
    async function key(key, code = key, duration = 0) {
      await mark(key);
      const virtualKey = { " ": 32, End: 35, Home: 36, ArrowLeft: 37, ArrowRight: 39 }[key];
      const params = { key, code, windowsVirtualKeyCode: virtualKey, nativeVirtualKeyCode: virtualKey };
      await send("Input.dispatchKeyEvent", { type: "keyDown", ...params });
      if (duration) await sleep(duration);
      await send("Input.dispatchKeyEvent", { type: "keyUp", ...params });
      await sleep(100);
    }

    if (process.env.PROBE) {
      await evaluate(`(() => {
        const button = document.querySelector("#hold-btn");
        button.scrollIntoView({ block: "center", behavior: "instant" });
        button.setPointerCapture = () => {};
        window.pointer = (type, pointerId) => button.dispatchEvent(new PointerEvent(type,
          { pointerId, button: 0, pointerType: "touch", bubbles: true }));
        window.press = (type, key) => button.dispatchEvent(new KeyboardEvent(type,
          { key, code: key === " " ? "Space" : key, bubbles: true }));
      })()`);
      await sleep(150);
      const state = () => evaluate('document.querySelector("#hud").dataset.state');
      const cases = [
        ["pointer cancellation", 'pointer("pointerdown", 1); pointer("pointercancel", 1)', "listening"],
        ["lost capture", 'pointer("pointerdown", 1); pointer("lostpointercapture", 1)', "listening"],
        ["competing pointer release", 'pointer("pointerdown", 1); pointer("pointerdown", 2); pointer("pointerup", 2)', "recording"],
        ["keyboard release during pointer hold", 'pointer("pointerdown", 1); press("keyup", " ")', "recording"],
        ["wrong keyboard release", 'press("keydown", " "); press("keyup", "Enter")', "recording"],
        ["tab switch during settling", 'pointer("pointerdown", 1); pointer("pointerup", 1); document.querySelector("#tab-file").click()', "listening"],
        ["blur during settling", 'pointer("pointerdown", 1); pointer("pointerup", 1); window.dispatchEvent(new Event("blur"))', "listening"],
        ["hidden while settling", 'pointer("pointerdown", 1); pointer("pointerup", 1); Object.defineProperty(document, "hidden", { value: true, configurable: true }); document.dispatchEvent(new Event("visibilitychange")); delete document.hidden', "listening"],
        ["outside frame while settling", 'pointer("pointerdown", 1); pointer("pointerup", 1); scrollTo({ top: 0, behavior: "instant" })', "listening"],
        ["successful release", 'pointer("pointerdown", 1); pointer("pointerup", 1)', "done"],
      ];
      const probe = [];
      for (const [caseName, events, expected] of cases) {
        await mark(caseName);
        await evaluate('document.querySelector("#tab-live").click(); document.querySelector("#hold-btn").scrollIntoView({ block: "center", behavior: "instant" })');
        await sleep(120);
        await evaluate(events);
        await sleep(525);
        // Sixteen concurrent browsers can delay the 450 ms settle timer by a few hundred ms; a settle
        // that needs more than 500 ms beyond the first sample is a regression, not load.
        let actual = await state(), lateMs = 0;
        while (actual !== expected && lateMs < 500) {
          await sleep(50);
          lateMs += 50;
          actual = await state();
        }
        probe.push({ caseName, expected, actual, lateMs });
        await evaluate('window.dispatchEvent(new Event("blur"))');
      }
      await writeFile(resolve(out, name + "-ownership.json"), JSON.stringify(probe, null, 2));
      assert.deepEqual(probe.filter(result => result.actual !== result.expected), []);
    }

    await click("#theme-toggle", "switch theme");
    assert.equal(await evaluate('getComputedStyle(document.documentElement).colorScheme'), theme === "dark" ? "light" : "dark");
    const alternate = lang === "pt-BR" ? "en-US" : "pt-BR";
    await click('[data-lang="' + alternate + '"]', "switch language");
    assert.equal(await evaluate("document.documentElement.lang"), alternate);
    await click('[data-lang="' + lang + '"]', "restore language");
    await evaluate('document.querySelector("#hold-btn").focus()');
    await screenshot("live");
    await key(" ", "Space", 400);
    assert.notEqual(await evaluate('document.querySelector("#hud").dataset.state'), "listening");
    await click("#tab-file", "open File");
    await click("#stream-btn", "cancel File");
    assert.equal(await evaluate('document.querySelector("#stream-status").dataset.state'), "cancelled");
    await click("#stream-btn", "restart File");
    assert.equal(await evaluate('document.querySelector("#stream-status").dataset.state'), "running");
    await click("#tab-reader", "open Reader");
    const frame = () => evaluate('document.querySelector(".frame-body").offsetHeight');
    const frames = { segments: await frame() };
    await controls();
    await click('.mode-switch [data-mode="words"]', "Reader Words");
    frames.words = await frame();
    await evaluate('window.clockChanges = 0; new MutationObserver(list => clockChanges += list.length)' +
      '.observe(document.querySelector("#time-now"), { childList: true });');
    await click("#play-btn", "play Reader");
    await sleep(1500);
    await click("#play-btn", "pause Reader");
    await click('.mode-switch [data-mode="segments"]', "Reader Segments");
    await evaluate('document.querySelector("#scrubber").focus()');
    await key("End");
    assert.equal(await evaluate('document.querySelector("#time-now").textContent'), "00:48");
    await key("Home");
    assert.equal(await evaluate('document.querySelector("#time-now").textContent'), "00:00");
    await click('.mode-switch [data-mode="text"]', "Reader Text");
    frames.text = await frame();
    await screenshot("reader");
    await click("#tab-ios", "open Keyboard");
    assert.equal(await evaluate('document.querySelector("#tab-ios").ariaSelected'), "true");
    await waitFor(() => evaluate('Array.from(document.querySelectorAll("#panel-ios img")).every(img => img.complete && img.naturalWidth > 0)'));
    await sleep(125);
    await screenshot("keyboard");
    await key("ArrowLeft");
    assert.equal(await evaluate("document.activeElement.id"), "tab-reader");
    await key("ArrowRight");
    await key("End");
    await key("Home");
    assert.equal(await evaluate("document.activeElement.id"), "tab-live");
    assert.equal(await evaluate('document.querySelectorAll("[role=tabpanel]:not([hidden], [inert])").length'), 1);
    await evaluate('Object.defineProperty(navigator, "clipboard", { value: { writeText: () => Promise.reject(new Error("denied")) } })');
    await click('.copy-btn[data-copy="cmd-clone"]', "copy with denied clipboard");
    assert.match(await evaluate("getSelection().toString()"), /^git clone/);
    const localized = await evaluate('document.querySelectorAll("[data-film]").length');
    if (revision === "working") assert.equal(localized, 2);
    const films = {};
    async function playFilm(id, seconds) {
      if (localized) {
        const selected = await evaluate('document.querySelector("[data-film][aria-pressed=true]").dataset.film');
        assert.equal(selected, id);
        const stem = "./assets/filmes/sussurro-" + id + "-" + lang;
        // The page upgrades to AV1 when Chrome reports smooth decoding; either file is the same film.
        assert.match(await evaluate('document.querySelector("video").getAttribute("src")'),
          new RegExp("^" + stem.replace(/[.]/g, "\\.") + "(?:\\.av1)?\\.mp4$"));
        assert.equal(await evaluate('document.querySelector("track").getAttribute("src")'), stem + ".vtt");
        assert.equal(await evaluate('document.querySelector("track").srclang'), lang);
        if (revision === "working") {
          checkFilmTarget(await evaluate('document.querySelector(".film-error a").href'), pageURL, id, lang);
          // AV1 playback can succeed even if the linked H.264 download is missing.
          const fallback = await stat(resolve("docs", stem + ".mp4"));
          assert.ok(fallback.isFile() && fallback.size > 0, stem);
        }
      }
      const start = await evaluate("performance.now()");
      await click(".watch", "start " + id);
      await waitFor(() => evaluate('document.querySelector("video").currentTime > 0.2'), 40000);
      const reached200ms = await evaluate("performance.now()") - start;
      await mark("pause " + id);
      await evaluate('document.querySelector("video").pause()');
      const duration = await evaluate('document.querySelector("video").duration');
      assert.equal(duration, seconds);
      films[id] = { duration, reached200ms };
      if (localized) {
        await evaluate('document.querySelector("track").track.mode = "hidden"');
        await waitFor(() => evaluate('document.querySelector("track").track.cues?.length > 0'));
      } else {
        assert.equal(await evaluate('document.querySelector("video").textTracks.length'), 2);
      }
    }
    if (localized) {
      await playFilm("festa", 59);
      await click('[data-film="voo"]', "switch to flight");
      await playFilm("voo", 36);
      await click('[data-film="festa"]', "return to party");
    } else {
      await playFilm("film", 45);
    }
    assert.equal(await evaluate("document.documentElement.scrollWidth"), width);
    if (revision === "working") {
      for (const section of ["release", "install"]) {
        await evaluate(`document.getElementById("${section}").scrollIntoView({behavior: "instant"})`);
        await screenshot(section);
      }
    }
    await sleep(400);
    const page = await evaluate('({ actions, shifts, clockChanges,' +
      'resources: ["navigation", "resource"].flatMap(type => performance.getEntriesByType(type)' +
      '.map(({ name, transferSize, encodedBodySize }) => ({ name, transferSize, encodedBodySize }))) })');
    const timings = { ...await evaluate("timings"), ...load };
    const report = { scenario: name, timings, gap, initial, initialWire, frames, films, errors, ...page,
      afterInputRequests: localRequests().slice(initial.length) };
    await writeFile(resolve(out, name + ".json"), JSON.stringify(report, null, 2));
    assert.equal(new Set(Object.values(frames)).size, 1, JSON.stringify(frames));
    assert.deepEqual(errors, []);
    if (page.shifts.length) process.exitCode = 1;
    return {
      scenario: name, timings, gap, requests: initial.length, wireResponse: initialWire,
      encodedBody: initial.reduce((n, r) => n + r.bodyBytes, 0),
      httpBytes: initial.reduce((n, r) => n + r.bodyBytes + r.responseHeaderBytes + r.requestBytes, 0),
      shifts: page.shifts.length, recentShifts: page.shifts.filter(s => s.recent).length,
      shiftSum: page.shifts.reduce((sum, s) => sum + s.value, 0), clockChanges: page.clockChanges, frames,
      filmRequests: report.afterInputRequests.filter(r => r.path.endsWith(".mp4")).length,
    };
  } finally {
    ws?.close();
    child.kill();
    await exit;
    await rm(profile, { recursive: true, force: true, maxRetries: 3 });
  }
}

try {
  const viewports = (process.env.WIDTHS || "375,1440").split(",").map(Number);
  const scenarios = viewports.flatMap(width =>
    ["pt-BR", "en-US"].flatMap(lang =>
      ["light", "dark"].map(theme => ({ width, height: width <= 768 ? 812 : 900, mobile: width <= 768, lang, theme }))));
  const results = await Promise.allSettled(scenarios.map(measure));
  for (const result of results) {
    if (result.status === "fulfilled") console.log(JSON.stringify(result.value));
    else {
      process.exitCode = 1;
      console.error(result.reason);
    }
  }
} finally {
  server.closeAllConnections();
  server.close();
}

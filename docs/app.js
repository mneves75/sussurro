"use strict";

(() => {
  const root = document.documentElement;
  const EN = {
    "meta.title": "Sussurro · Offline dictation and transcription for macOS and iOS",
    "meta.desc": "Open-source native apps for macOS 26+ (Apple Silicon) and iOS/iPadOS 26+. Dictate into any app, use Sussurro Keyboard on iPhone/iPad, and transcribe files 100% offline with Cohere Transcribe 2.0 Nano via BradleyFarquharson/cohere-metal.",
    "ui.skip": "Skip to content",
    "ui.navLabel": "Main",
    "ui.langLabel": "Language",
    "nav.product": "Demo",
    "nav.release": "iPhone & iPad",
    "nav.architecture": "Architecture",
    "nav.triggers": "Shortcuts",
    "nav.install": "Install",
    "hero.release": "Undo dictionary removals",
    "hero.title": "Your voice.<br><span>Your text.</span>",
    "hero.lead": "Dictate or transcribe offline in 14 languages. On iPhone and iPad, type in English and Portuguese on the same keyboard.",
    "hero.ctaInstall": "How to install",
    "hero.ctaGithub": "View on GitHub",
    "hero.watch": "Watch the film",
    "hero.films": "Choose a video",
    "hero.festa": "Surprise party",
    "hero.voo": "Flight change",
    "hero.fallback": "Playback unavailable. Open the MP4 video.",
    "product.title": "Try Sussurro",
    "product.intro": "See dictation and the iPhone keyboard in action without installing anything or using your mic.",
    "demo.tablist": "Sussurro demo",
    "demo.tabLive": "Dictation",
    "demo.tabFile": "Files",
    "demo.tabReader": "Reader",
    "demo.tabIOS": "Keyboard",
    "demo.caption": "Sussurro Keyboard 0.6.0 (19) captured in the iPhone simulator. Numbers in the file panel are simulated.",
    "ios.verbAlt": "Light keyboard showing “Quero que você faça” with an option to restore “faca”.",
    "ios.verb": "After “<span lang='pt-BR'>você</span>”, the keyboard changes “<span lang='pt-BR'>faca</span>” to the verb “<span lang='pt-BR'>faça</span>”.",
    "ios.nounAlt": "Dark keyboard showing “Preciso de uma faca” and next-word suggestions.",
    "ios.noun": "After “<span lang='pt-BR'>uma</span>”, the keyboard keeps the noun “<span lang='pt-BR'>faca</span>”.",
    "ios.note": "Type “<span lang='pt-BR'>Quero que voce faca</span>” and press Space. Tap Backspace once to undo the last correction. This works with either Portuguese or English as your primary language.",
    "live.docTitle": "Notes",
    "live.docP1": "Thursday meeting agenda",
    "live.docP2": "Review the prototype with the design team and lock the scope for the next release.",
    "live.dictated": "Remember to send everyone the summary by Friday afternoon.",
    "live.badge": "Text saved before pasting",
    "live.badgeMetric": "~23.5 ms · 218.8× RT",
    "live.note": "On Mac, hold <kbd>Right ⌥</kbd> or press <kbd>⌥ Space</kbd> and speak. If the app blocks pasting, recover the text from History.",
    "live.hold": "Hold to dictate",
    "file.int4": "INT4 Fast",
    "file.int8": "INT8 Max",
    "file.name": "weekly-meeting.m4a",
    "file.statProgress": "Progress",
    "file.statAudio": "Audio processed",
    "file.statSpeed": "Speed",
    "file.statEta": "Remaining",
    "file.liveTitle": "Live Transcript",
    "file.c1": "Morning, everyone. First of all, thanks for joining a bit early today.",
    "file.c2": "First up is the launch: the test build went out last night and we haven't had any serious reports so far.",
    "file.c3": "Support got three questions about microphone permissions, and we're already rewording the welcome screen.",
    "file.c4": "On the content side, Julia is reviewing the video captions through Wednesday.",
    "file.c5": "On budget, the proposal is to keep last quarter's number and revisit it in February.",
    "file.c6": "Any objections? If not, we'll go ahead and note the decision in the minutes.",
    "file.c7": "Last item: customer research kicks off on Monday, with eight interviews booked.",
    "file.c8": "That's it for today. Thanks, everyone, and have a good week.",
    "file.note": "Drop in <code>.wav</code>, <code>.m4a</code>, <code>.mp3</code>, <code>.flac</code>, <code>.aiff</code>, <code>.mp4</code> or <code>.mov</code> files. Recordings over 30 s are split at quiet pauses, and the text streams in chunk by chunk, with progress, speed, ETA and cancel.",
    "reader.name": "product-sync.m4a",
    "reader.modeLabel": "Reading mode",
    "reader.modeSegments": "Segments",
    "reader.modeText": "Text",
    "reader.modeWords": "Words",
    "reader.scrub": "Playback position",
    "reader.s1": "Morning. Let's start with a quick review of the week.",
    "reader.s2": "The new prototype was ready on Friday and it's already with the design team.",
    "reader.s3": "We still need to fix the contrast in dark mode before user testing.",
    "reader.s4": "If you can, please leave your comments in the doc by Wednesday.",
    "reader.s5": "On Thursday we'll decide what makes it into the next release.",
    "reader.s6": "Any questions before we move on to this month's numbers?",
    "reader.s7": "Alright, let's keep going. Thanks, everyone.",
    "reader.export": "Export",
    "reader.note": "Every segment is timestamped. Click one to jump there, follow along word by word with 10 ms timestamps, and export to <code>.txt</code>, <code>.srt</code>, <code>.vtt</code> or <code>.json</code>.",
    "rel.title": "From iPhone to Mac",
    "rel.kbdTitle": "You choose the final word",
    "rel.kbdText": "The keyboard considers the sentence and where you tapped. Press Space to accept the highlighted correction or tap Backspace once to undo it.",
    "rel.space": "Press Space",
    "rel.kept": "Unchanged",
    "rel.tap": "Tap a suggestion",
    "rel.kbdDetail": "Corrections stay on your device. Undo the same change repeatedly and the keyboard learns to avoid it. To erase this history, open Dictation and tap <strong>Clear learned</strong>.",
    "rel.srbTitle": "Let your Mac transcribe",
    "rel.srbText": "With your permission, your iPhone or iPad sends audio to your Mac over an encrypted connection. After updating, copy a fresh code from your Mac and confirm the pairing.",
    "rel.barJson": "JSON with Float32",
    "rel.barJsonVal": "856,851 bytes",
    "rel.barSrb1": "SRB1 (Int16 + LZFSE)",
    "rel.barSrb1Val": "98,967 bytes",
    "rel.barSrb": "SRB2 (LPC + Rice + Pitch LTP)",
    "rel.barSrbVal": "44,165 bytes",
    "rel.srbDetail": "Measured on 10 s at 16 kHz lossless at Int16 resolution: <strong class=\"num\">94.85%</strong> smaller than JSON (<strong class=\"num\">55.4%</strong> smaller than SRB1). Real speech will vary.",
    "arch.title": "Inside Sussurro",
    "arch.p1Metric": "23.47 ms",
    "arch.p1Label": "end to end on pt-BR, 218.8× real time",
    "arch.p1Title": "In-process Metal inference",
    "arch.p1Text": "<a href=\"https://github.com/BradleyFarquharson/cohere-metal\" target=\"_blank\" rel=\"noopener noreferrer\"><code>cohere-metal</code></a> links straight into the app, isolated inside <code>actor CohereMetalActor</code>. The 871 MB of weights are memory-mapped once, and <code>keepWarm()</code> keeps the GPU warm only while you're recording.",
    "arch.p1Detail": "Release build benchmark. INT4 decoder by default on Mac, with one-click switching to INT8 or Neural Engine (ANE); on iPhone 18 Pro Max (A20 Pro GPU), bundled Q8/Q4 hits 31.5 ms (164.9× RT) at 238.2 MB peak memory.",
    "arch.p2MetricA": "15 specs",
    "arch.p2LabelA": "formal TLA+ state machines",
    "arch.p2MetricB": "5,042",
    "arch.p2LabelB": "distinct states checked with Everystate",
    "arch.p2Title": "Formally verified state machines",
    "arch.p2Text": "Everystate 0.4.13 checks fifteen TLA+ models in <code>Specs/</code>, including engine routing (2,360), keyboard capture ownership (5), and model install lifecycle (30). <code>everystate conform</code> checks real Swift traces in <code>swift test</code>.",
    "arch.p2Detail": "Swift 6.4 strict concurrency, with zero <code>@unchecked Sendable</code> across <code>Sources/</code> and <code>ios/</code>.",
    "arch.p3Label": "permissions and data-at-rest protection",
    "arch.p3Title": "Privacy and security",
    "arch.p3Text": "Speech recognition is 100% offline. History lives in an <code>actor</code>, with <code>0o700</code> folders, <code>0o600</code> files (iOS protected until first unlock) and symlink rejection. Pasting resolves <code>⌘V</code> per layout and verifies delivery, the local API blocks CSRF/DNS rebinding, and Companion pairs with one-time tokens, <code>SRB2</code>, and size-capped LZFSE.",
    "arch.p3Detail": "Apple Intelligence polish is opt-in, per-app, runs on device, and isolates text inside <code>&lt;transcript&gt;</code> and <code>&lt;context&gt;</code> tags.",
    "arch.p4Metric": "−90.3%",
    "arch.p4Label": "clip size compared to 16-bit WAV",
    "arch.p4Title": "Audio and battery care",
    "arch.p4Text": "<code>AVAudioEngine</code> only opens while recording or testing the mic (or during bounded iOS <code>WarmSession</code> windows with guaranteed teardown), handles <code>Float32</code>, <code>Float64</code>, <code>Int16</code> and <code>Int32</code> hardware, filters dead devices (<code>isDeviceAlive</code>), and saves clips as 32 kbps AAC <code>.m4a</code>.",
    "arch.p4Detail": "Level metering on <code>Accelerate</code> (vDSP). Zero idle CPU after delivery and no warm GPU while idle.",
    "trig.title": "Shortcuts and permissions",
    "trig.colTrigger": "Trigger",
    "trig.colAction": "Action",
    "trig.colPerm": "Permission",
    "trig.r1": "Hold <kbd>Right ⌥</kbd>",
    "trig.r1Action": "Push-to-talk. Cancels itself if you chord it with another key.",
    "trig.permAx": "Accessibility",
    "trig.r2": "Double-tap <kbd>Right ⌥</kbd>",
    "trig.r2Action": "Hands-free mode. Tap again to stop.",
    "trig.r3Action": "Toggles dictation with a global Carbon hotkey.",
    "trig.permNone": "None",
    "trig.r4Action": "URL automation, for example <code>open -g sussurro://toggle</code>.",
    "trig.r5Action": "Opens Sussurro's windows directly.",
    "trig.r6Action": "Pastes the last transcript again. Off by default in Settings.",
    "trig.permOptIn": "Opt-in + Accessibility",
    "trig.r7Action": "OpenAI-compatible local API (<code>json</code>, <code>verbose_json</code>, <code>text</code>, <code>srt</code>, <code>vtt</code>), hardened against CSRF and DNS rebinding.",
    "trig.permLoopbackOptIn": "Opt-in (Loopback Only)",
    "trig.r8": "Sussurro Keyboard (iOS / iPadOS)",
    "trig.r8Action": "Inline offline dictation in any app, Share Extension for audio files, Control Center Widgets, and Mac Companion.",
    "trig.permIOS": "Microphone + Full Access",
    "trig.note": "<kbd>Right ⌥</kbd> is the default; Fn/Globe, <kbd>Right ⌘</kbd> and <kbd>Right ⌃</kbd> work too. In the Shortcuts app, Sussurro provides the <code>Toggle Dictation</code>, <code>Paste Last Transcript</code> and <code>Transcribe Audio File</code> App Intents.",
    "inst.title": "How to install",
    "inst.lead": "The iPhone and iPad release of version 1.0 depends on Apple’s approval. Once published, look for <strong>Sussurro</strong> on the App Store. To build from source on a Mac, follow the steps here.",
    "inst.keyboard": "After installation, open <strong>Settings › General › Keyboard › Keyboards › Add New Keyboard</strong> and choose Sussurro. Hold the globe key to switch keyboards. To dictate from the keyboard, enable Full Access and allow microphone access.",
    "inst.reqSystem": "System",
    "inst.reqSystemVal": "macOS 26+ (Apple Silicon) · iOS &amp; iPadOS 26+",
    "inst.reqTools": "To build",
    "inst.reqToolsVal": "Xcode 27 or later and XcodeGen for iOS",
    "inst.reqModel": "Model",
    "inst.reqModelVal": "Cohere Transcribe 2.0 Nano, with 871 MB on Mac and 463 MB bundled in the iOS app",
    "inst.reqLicense": "License",
    "inst.reqLicenseVal": "MIT. Model weights under Apache 2.0, from Cohere Labs.",
    "inst.s1Title": "Clone Sussurro",
    "inst.s1Text": "SwiftPM fetches <a href=\"https://github.com/BradleyFarquharson/cohere-metal\" target=\"_blank\" rel=\"noopener noreferrer\"><code>cohere-metal</code></a> (pinned to commit <code>6a63cfa</code>) automatically during build.",
    "inst.s2Title": "Export the model once",
    "inst.s2Text": "Python is only used here to write weights to <code>~/.cache/cohere-metal/nano</code>. The app doesn't depend on it at runtime.",
    "inst.s3Title": "Build, sign and install on Mac",
    "inst.s3Text": "Release builds are signed with Developer ID and Hardened Runtime. First set <code>APP_IDENTITY</code> in <code>version.env</code> to your own signing identity. To run the tests, use <code>swift test</code>.",
    "inst.s4Title": "Build for iPhone and iPad",
    "inst.s4Text": "Stage the 463 MB bundled weights in <code>ios/BundledModel/</code> and generate the Xcode project including Host App, Keyboard, Share, and Widgets.",
    "footer.license": "Sussurro · MIT License",
    "footer.cohereMetal": "Powered by BradleyFarquharson/cohere-metal",
    "footer.cohereModel": "Model: Cohere Transcribe 2.0 Nano",
  };

  const UI = {
    "pt-BR": {
      themeToDark: "Mudar para o tema escuro", themeToLight: "Mudar para o tema claro", themeSystem: "Voltar ao tema do sistema",
      copy: "Copiar", copied: "Copiado", copyFail: "Use ⌘C", copiedAnnounce: "Comandos copiados",
      statusRunning: "Transcrevendo…", statusDone: "Concluído", statusCancelled: "Cancelado",
      cancel: "Cancelar", restart: "Recomeçar", play: "Reproduzir", pause: "Pausar",
      hudPasted: "✓ Colado · 23,5 ms",
      announcePasted: "Texto salvo no histórico e colado",
    },
    "en-US": {
      themeToDark: "Switch to dark theme", themeToLight: "Switch to light theme", themeSystem: "Use system theme",
      copy: "Copy", copied: "Copied", copyFail: "Press ⌘C", copiedAnnounce: "Commands copied",
      statusRunning: "Transcribing…", statusDone: "Done", statusCancelled: "Cancelled",
      cancel: "Cancel", restart: "Restart", play: "Play", pause: "Pause",
      hudPasted: "✓ Pasted · 23.5 ms",
      announcePasted: "Text saved to history and pasted",
    },
  };

  const LANG_KEY = "sussurro-lang";
  const THEME_KEY = "color-scheme";
  const descMeta = document.querySelector('meta[name="description"]');
  const liveRegion = document.getElementById("live-region");
  const labels = [...document.querySelectorAll("[data-i18n-attr]")].map(el => {
    const [attr, key] = el.dataset.i18nAttr.split(":");
    return { el, attr, key };
  });

  const PT = { "meta.title": document.title, "meta.desc": descMeta.content };
  document.querySelectorAll("[data-i18n]").forEach((el) => { PT[el.dataset.i18n] ??= el.innerHTML; });
  for (const { el, attr, key } of labels) PT[key] ??= el.getAttribute(attr);

  const DICT = { "pt-BR": PT, "en-US": EN };
  let lang = "pt-BR";
  const t = (k) => DICT[lang][k] ?? PT[k];
  const ui = (k) => UI[lang][k];
  const announce = (msg) => { liveRegion.textContent = ""; requestAnimationFrame(() => (liveRegion.textContent = msg)); };

  const params = new URLSearchParams(location.search);
  function detectLang() {
    const requested = params.get("lang");
    if (Object.hasOwn(DICT, requested)) return requested;
    try {
      const saved = localStorage.getItem(LANG_KEY);
      if (saved && Object.hasOwn(DICT, saved)) return saved;
    } catch {}
    return (navigator.language || "").toLowerCase().startsWith("pt") ? "pt-BR" : "en-US";
  }

  function applyLang(next, persist) {
    lang = Object.hasOwn(DICT, next) ? next : "pt-BR";
    root.lang = lang;
    document.title = t("meta.title");
    descMeta.content = t("meta.desc");
    document.querySelectorAll("[data-i18n]").forEach((el) => {
      const val = t(el.dataset.i18n);
      if (el.innerHTML !== val) el.innerHTML = val;
    });
    for (const { el, attr, key } of labels) el.setAttribute(attr, t(key));
    document.querySelectorAll("[data-lang]").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.lang === lang)));
    if (persist) { try { localStorage.setItem(LANG_KEY, lang); } catch {} }
    if (film.lang !== lang) selectFilm(selectedFilm);
    reader.rebuildWords();
    refreshDynamic();
  }

  const schemeMeta = document.querySelector('meta[name="color-scheme"]');
  const prefersDark = window.matchMedia("(prefers-color-scheme: dark)");
  const themeBtn = document.getElementById("theme-toggle");
  const override = () => (schemeMeta.content === "light" || schemeMeta.content === "dark" ? schemeMeta.content : null);
  const systemScheme = () => (prefersDark.matches ? "dark" : "light");
  const renderedScheme = () => override() ?? systemScheme();

  function readStoredScheme() {
    try {
      const v = localStorage.getItem(THEME_KEY);
      return v === "light" || v === "dark" ? v : null;
    } catch { return null; }
  }
  function updateThemeLabel() {
    const cur = override();
    const label = (cur && cur !== systemScheme()) ? ui("themeSystem") : (renderedScheme() === "dark" ? ui("themeToLight") : ui("themeToDark"));
    themeBtn.setAttribute("aria-label", label);
    themeBtn.title = label;
  }
  function setScheme(value) { schemeMeta.content = value ?? "light dark"; updateThemeLabel(); }

  setScheme(readStoredScheme());
  themeBtn.addEventListener("click", () => {
    const cur = override();
    if (cur && cur !== systemScheme()) {
      try { localStorage.removeItem(THEME_KEY); } catch {}
      setScheme(null);
      return;
    }
    const next = renderedScheme() === "dark" ? "light" : "dark";
    try { localStorage.setItem(THEME_KEY, next); } catch {}
    setScheme(next);
  });
  prefersDark.addEventListener("change", updateThemeLabel);
  window.addEventListener("storage", (e) => {
    if (e.key === THEME_KEY || e.key === null) setScheme(readStoredScheme());
    if (e.key === LANG_KEY && e.newValue && Object.hasOwn(DICT, e.newValue)) applyLang(e.newValue, false);
  });

  const frame = document.getElementById("app-frame");
  const tabs = [...document.querySelectorAll('.frame-tabs [role="tab"]')];
  const panels = tabs.map((tab) => document.getElementById(tab.getAttribute("aria-controls")));
  let activePanel = panels[0].id;
  let frameVisible = false;
  const demoLive = () => frameVisible && !document.hidden;

  function activateTab(index, focus) {
    tabs.forEach((tab, i) => {
      const selected = i === index;
      tab.setAttribute("aria-selected", String(selected));
      tab.tabIndex = selected ? 0 : -1;
      panels[i].classList.toggle("is-inactive", !selected);
      panels[i].inert = !selected;
      panels[i].tabIndex = selected ? 0 : -1;
      if (selected) {
        panels[i].querySelectorAll("img[data-src]").forEach((img) => {
          img.src = img.dataset.src;
          img.removeAttribute("data-src");
        });
      }
    });
    activePanel = panels[index].id;
    if (focus) tabs[index].focus();
    syncDemos();
  }

  tabs.forEach((tab, i) => {
    tab.addEventListener("click", () => activateTab(i, false));
    tab.addEventListener("keydown", (event) => {
      const last = tabs.length - 1;
      const target = { ArrowRight: i === last ? 0 : i + 1, ArrowLeft: i === 0 ? last : i - 1, Home: 0, End: last }[event.key];
      if (target === undefined) return;
      event.preventDefault();
      activateTab(target, true);
    });
  });

  const live = (() => {
    const hud = document.getElementById("hud");
    const hudText = document.getElementById("hud-text");
    const holdBtn = document.getElementById("hold-btn");
    const dictated = document.getElementById("dictated");
    let textKey = null;
    let startedAt = 0;
    let ticker = 0;
    let settle = 0;
    let owner = null;

    const clock = (ms) => { const s = Math.floor(ms / 1000); return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`; };
    function setState(state, key) { hud.dataset.state = state; textKey = key; render(); }
    function render() {
      if (textKey) hudText.textContent = ui(textKey);
      else if (hud.dataset.state === "recording") hudText.textContent = clock(performance.now() - startedAt);
    }

    function start(source) {
      if (owner !== null || hud.dataset.state === "transcribing") return false;
      owner = source;
      clearTimeout(settle);
      holdBtn.setAttribute("aria-pressed", "true");
      dictated.classList.add("is-pending");
      dictated.classList.remove("is-fresh");
      startedAt = performance.now();
      setState("recording", null);
      ticker = setInterval(render, 200);
      return true;
    }

    function releaseOwner() {
      const previous = owner;
      owner = null;
      clearInterval(ticker);
      holdBtn.setAttribute("aria-pressed", "false");
      if (typeof previous === "number" && holdBtn.hasPointerCapture(previous)) {
        holdBtn.releasePointerCapture(previous);
      }
    }

    function stop() {
      if (owner === null && hud.dataset.state !== "transcribing") return;
      releaseOwner();
      clearTimeout(settle);
      dictated.classList.remove("is-pending");
      setState("listening", "statusCancelled");
    }

    function finish(source) {
      if (owner !== source) return;
      releaseOwner();
      setState("transcribing", "statusRunning");
      settle = setTimeout(() => {
        // Scrolling can move the frame offscreen before the observer delivers its next batch.
        const rect = frame.getBoundingClientRect();
        if (document.hidden || activePanel !== "panel-live" || rect.bottom <= 0 || rect.top >= innerHeight) return stop();
        dictated.classList.remove("is-pending");
        dictated.classList.add("is-fresh");
        setState("done", "hudPasted");
        announce(ui("announcePasted"));
        settle = setTimeout(() => dictated.classList.remove("is-fresh"), 1800);
      }, 450);
    }

    holdBtn.setAttribute("aria-pressed", "false");
    holdBtn.addEventListener("pointerdown", (e) => { if (e.button === 0 && start(e.pointerId)) holdBtn.setPointerCapture(e.pointerId); });
    holdBtn.addEventListener("pointerup", (e) => finish(e.pointerId));
    for (const type of ["pointercancel", "lostpointercapture"]) {
      holdBtn.addEventListener(type, (e) => { if (owner === e.pointerId) stop(); });
    }
    holdBtn.addEventListener("contextmenu", (e) => e.preventDefault());
    holdBtn.addEventListener("keydown", (e) => {
      if (e.key === "Escape") { stop(); return; }
      if (e.key !== " " && e.key !== "Enter") return;
      e.preventDefault();
      if (!e.repeat) start(e.key);
    });
    holdBtn.addEventListener("keyup", (e) => {
      if (e.key !== " " && e.key !== "Enter") return;
      e.preventDefault();
      finish(e.key);
    });
    holdBtn.addEventListener("blur", () => { if (owner === " " || owner === "Enter") stop(); });

    document.addEventListener("keydown", (e) => {
      if (e.key === "Escape") { stop(); reader.pause(); return; }
      if (owner === "AltRight" && e.code !== "AltRight") { stop(); return; }
      if (e.code === "AltRight" && !e.repeat && activePanel === "panel-live" && demoLive()) start("AltRight");
    });
    document.addEventListener("keyup", (e) => { if (e.code === "AltRight") finish(e.code); });
    window.addEventListener("blur", stop);

    return { render, stop };
  })();

  const stream = (() => {
    const TOTAL_SECONDS = 95 * 60 + 12;
    const DEMO_SECONDS = 48;
    const TICK_MS = 250;
    const status = document.getElementById("stream-status");
    const btn = document.getElementById("stream-btn");
    const fill = document.getElementById("progress-fill");
    const pct = document.getElementById("stat-pct");
    const audio = document.getElementById("stat-audio");
    const speed = document.getElementById("stat-speed");
    const eta = document.getElementById("stat-eta");
    const chunks = [...document.querySelectorAll("#chunks > span")];
    let progress = 0;
    let state = "running";
    let timer = 0;

    const clock = (total) => {
      const s = Math.max(0, Math.round(total));
      const h = Math.floor(s / 3600);
      const m = Math.floor((s % 3600) / 60);
      const sec = String(s % 60).padStart(2, "0");
      return h ? `${h}:${String(m).padStart(2, "0")}:${sec}` : `${m}:${sec}`;
    };

    function render() {
      fill.style.setProperty("--progress", String(progress));
      pct.textContent = `${Math.floor(progress * 100)}%`;
      audio.textContent = clock(progress * TOTAL_SECONDS);
      eta.textContent = state === "done" ? "0:00" : `~${clock((1 - progress) * DEMO_SECONDS)}`;
      status.dataset.state = state;
      status.textContent = ui({ running: "statusRunning", done: "statusDone", cancelled: "statusCancelled" }[state]);
      btn.textContent = ui(state === "running" ? "cancel" : "restart");
      const visible = state === "done" ? chunks.length : progress === 0 ? 0 : Math.min(chunks.length, Math.ceil(progress * chunks.length));
      chunks.forEach((c, i) => {
        c.classList.toggle("is-pending", i >= visible);
        c.classList.toggle("is-new", state === "running" && i === visible - 1);
      });
    }

    function pause() { clearInterval(timer); timer = 0; }
    function tick() {
      progress = Math.min(1, progress + TICK_MS / 1000 / DEMO_SECONDS);
      if (progress >= 1) { state = "done"; pause(); }
      render();
    }
    function sync() {
      const run = state === "running" && activePanel === "panel-file" && demoLive();
      if (run && !timer) timer = setInterval(tick, TICK_MS);
      if (!run) pause();
    }

    btn.addEventListener("click", () => {
      if (state === "running") { state = "cancelled"; pause(); }
      else { state = "running"; progress = 0; }
      render(); sync();
    });
    speed.textContent = `${Math.round(TOTAL_SECONDS / DEMO_SECONDS)}× RT`;
    return { render, sync };
  })();

  const reader = (() => {
    const DURATION = 48;
    const list = document.getElementById("segments");
    const segments = [...list.querySelectorAll(".segment")];
    const scrubber = document.getElementById("scrubber");
    const timeNow = document.getElementById("time-now");
    const playBtn = document.getElementById("play-btn");
    const modeButtons = [...document.querySelectorAll(".mode-switch [data-mode]")];
    const starts = segments.map((s) => Number(s.dataset.start));
    let words = [];
    let position = 0;
    let playing = false;
    let lastFrame = 0;
    let raf = 0;

    function rebuildWords() {
      words = [];
      segments.forEach((seg, i) => {
        const textEl = seg.querySelector(".seg-text");
        const tokens = textEl.textContent.trim().split(/\s+/);
        const segStart = starts[i];
        const segEnd = (starts[i + 1] ?? DURATION) - 0.4;
        const step = (segEnd - segStart) / tokens.length;
        textEl.textContent = "";
        tokens.forEach((tok, j) => {
          const span = document.createElement("span");
          span.className = "w";
          span.textContent = tok;
          if (j) textEl.append(" ");
          textEl.append(span);
          words.push({ el: span, start: segStart + j * step, end: segStart + (j + 1) * step });
        });
      });
      render();
    }

    function render() {
      const time = `${String(Math.floor(position / 60)).padStart(2, "0")}:${String(Math.floor(position % 60)).padStart(2, "0")}`;
      if (timeNow.textContent !== time) timeNow.textContent = time;
      scrubber.value = String(Math.round(position * 10));
      scrubber.setAttribute("aria-valuetext", time);
      let active = 0;
      starts.forEach((s, i) => { if (position >= s) active = i; });
      segments.forEach((seg, i) => seg.classList.toggle("is-active", i === active));
      const started = position > 0 || playing;
      for (const w of words) {
        w.el.classList.toggle("is-spoken", started && w.start <= position);
        w.el.classList.toggle("is-current", started && position >= w.start && position < w.end);
      }
    }

    function frameStep(now) {
      const prevTick = Math.floor(position * 10);
      position = Math.min(DURATION, position + (now - lastFrame) / 1000);
      lastFrame = now;
      if (position >= DURATION) { setPlaying(false); return; }
      if (Math.floor(position * 10) !== prevTick) render();
      raf = requestAnimationFrame(frameStep);
    }

    function setPlaying(next) {
      playing = next;
      cancelAnimationFrame(raf);
      if (playing) {
        if (position >= DURATION) position = 0;
        lastFrame = performance.now();
        raf = requestAnimationFrame(frameStep);
      }
      playBtn.dataset.playing = String(playing);
      playBtn.setAttribute("aria-label", ui(playing ? "pause" : "play"));
      render();
    }

    playBtn.addEventListener("click", () => setPlaying(!playing));
    scrubber.addEventListener("input", () => { position = Number(scrubber.value) / 10; render(); });
    segments.forEach((seg, i) => seg.querySelector(".seg-time").addEventListener("click", () => {
      position = starts[i];
      if (playing) lastFrame = performance.now();
      render();
    }));
    modeButtons.forEach((btn) => btn.addEventListener("click", () => {
      list.dataset.mode = btn.dataset.mode;
      modeButtons.forEach((b) => b.setAttribute("aria-pressed", String(b === btn)));
    }));

    return { rebuildWords, refresh: () => playBtn.setAttribute("aria-label", ui(playing ? "pause" : "play")), pause: () => playing && setPlaying(false) };
  })();

  const copyButtons = [...document.querySelectorAll(".copy-btn")];
  function renderCopyButton(btn) {
    const state = btn.dataset.copied;
    const label = ui(state === "true" ? "copied" : state === "false" ? "copyFail" : "copy");
    btn.textContent = label;
    btn.setAttribute("aria-label", label + " · " + btn.closest(".step").querySelector("h3").textContent);
  }
  copyButtons.forEach((btn) => {
    let reset = 0;
    btn.addEventListener("click", async () => {
      const source = document.getElementById(btn.dataset.copy);
      clearTimeout(reset);
      try {
        await navigator.clipboard.writeText(source.textContent);
        btn.dataset.copied = "true";
        announce(ui("copiedAnnounce"));
      } catch {
        const range = document.createRange();
        range.selectNodeContents(source);
        const sel = window.getSelection();
        sel.removeAllRanges();
        sel.addRange(range);
        btn.dataset.copied = "false";
        announce(ui("copyFail"));
      }
      renderCopyButton(btn);
      reset = setTimeout(() => { delete btn.dataset.copied; renderCopyButton(btn); }, 1800);
    });
  });

  function refreshDynamic() {
    updateThemeLabel();
    live.render();
    stream.render();
    reader.refresh();
    copyButtons.forEach(renderCopyButton);
  }
  function syncDemos() {
    stream.sync();
    if (activePanel !== "panel-reader" || !demoLive()) reader.pause();
    if (activePanel !== "panel-live" || !demoLive()) live.stop();
  }

  document.querySelectorAll("[data-lang]").forEach((b) => b.addEventListener("click", () => applyLang(b.dataset.lang, true)));
  if ("IntersectionObserver" in window) {
    new IntersectionObserver((entries) => { frameVisible = entries.at(-1).isIntersecting; syncDemos(); }, { threshold: 0.25 }).observe(frame);
  } else {
    frameVisible = true;
  }
  document.addEventListener("visibilitychange", syncDemos);

  const film = document.getElementById("film");
  const watch = document.querySelector(".watch");
  const picker = document.querySelector(".film-picker");
  const choices = [...picker.querySelectorAll("[data-film]")];
  const failure = document.querySelector(".film-error");
  let selectedFilm = choices.find(b => b.dataset.film === params.get("film")) ?? choices[0];
  // AV1 cuts the bytes on play by 59%; H.264 stays the default until the browser says it decodes AV1 smoothly.
  let filmExt = ".mp4";
  navigator.mediaCapabilities?.decodingInfo({ type: "file", video: {
    contentType: 'video/mp4; codecs="av01.0.09M.10"', width: 1920, height: 1080, bitrate: 1100000, framerate: 60,
  } }).then(info => {
    if (!info.supported || !info.smooth || film.readyState > 0 || !film.paused) return;
    filmExt = ".av1.mp4";
    selectFilm(selectedFilm);
  }, () => {});

  function playbackError() {
    watch.hidden = true;
    film.controls = true;
    failure.hidden = false;
  }

  function selectFilm(button) {
    selectedFilm = button;
    film.lang = lang;
    const id = button.dataset.film;
    const base = "./assets/filmes/sussurro-" + id + "-" + lang;
    for (const choice of choices) choice.setAttribute("aria-pressed", String(choice === button));
    film.setAttribute("aria-label", button.textContent.trim());
    const track = film.querySelector("track");
    if (film.getAttribute("src") !== base + filmExt) {
      film.pause();
      film.poster = "./assets/filmes/" + (id === "festa" ? "festa" : "voo-" + lang) + ".avif";
      track.srclang = lang;
      track.label = lang === "pt-BR" ? "Português" : "English";
      track.src = base + ".vtt";
      film.src = base + filmExt;
    }
    failure.querySelector("a").href = base + ".mp4";
    watch.querySelector(".num").textContent = button.querySelector(".num").textContent;
    if (!film.canPlayType("video/mp4") || film.error) return playbackError();
    failure.hidden = true;
    film.controls = false;
    watch.hidden = false;
  }

  picker.hidden = false;
  for (const choice of choices) choice.addEventListener("click", () => {
    if (choice !== selectedFilm) selectFilm(choice);
  });
  film.addEventListener("error", () => {
    if (filmExt === ".mp4") return playbackError();
    // H.264 carries the same cut, so a failed AV1 file resumes where the viewer was, playing only if it was.
    // A media error leaves `paused` as the viewer set it; selectFilm pauses, so read it first.
    const resumeAt = film.currentTime, playing = !film.paused;
    filmExt = ".mp4";
    selectFilm(selectedFilm);
    const fallback = film.getAttribute("src");
    film.addEventListener("loadedmetadata", () => {
      if (film.getAttribute("src") === fallback) film.currentTime = resumeAt;
    }, { once: true });
    if (playing) watch.click();
  });
  watch.addEventListener("click", () => {
    watch.hidden = true;
    film.controls = true;
    film.focus({ preventScroll: true });
    const src = film.getAttribute("src");
    // A rejection for a file the AV1 fallback already replaced is not a playback failure.
    film.play().catch(err => { if (err.name !== "AbortError" && film.getAttribute("src") === src) playbackError(); });
  });

  activateTab(0, false);
  applyLang(detectLang(), false);
})();

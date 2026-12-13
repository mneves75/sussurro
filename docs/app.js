"use strict";

(() => {
  const root = document.documentElement;
  root.classList.add("js");

  /* ------------------------------------------------------------------ */
  /* i18n: pt-BR is the source text in index.html; en-US lives here.     */
  /* ------------------------------------------------------------------ */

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
    "hero.title": "Your voice.<br><span>Your text.</span>",
    "hero.lead": "Dictate in any app or transcribe audio files. Sussurro works offline on Mac, iPhone and iPad in 14 languages.",
    "hero.ctaInstall": "How to install",
    "hero.ctaGithub": "View on GitHub",
    "hero.watch": "Watch the film",
    "hero.video": "Sussurro in 45 seconds, in Portuguese",
    "hero.fallback": "Playback unavailable. Open the MP4 video.",
    "product.title": "Try Sussurro",
    "product.intro": "Explore the demo without installing anything or turning on your microphone.",
    "demo.tablist": "Sussurro demo",
    "demo.tabLive": "Dictation",
    "demo.tabFile": "Files",
    "demo.tabReader": "Reader",
    "demo.tabIOS": "Keyboard",
    "demo.caption": "Interactive interface demo. Numbers in the file panel are simulated.",
    "ios.sampleLine": "Inline dictation inside any iPhone app with the bundled Nano model and optional Companion delegation.",
    "ios.kbdStatus": "Ready · 238 MB",
    "ios.dictateCTA": "Dictate",
    "ios.spaceKey": "space",
    "ios.returnKey": "return",
    "ios.badgeGpu": "A20 Pro GPU · Bundled Q8/Q4 (463 MB)",
    "ios.badgeSpeed": "31.5 ms · 164.9× RT",
    "ios.badgeComp": "Mac Companion SRB1",
    "ios.badgeWire": "−88.45% bytes · LZFSE",
    "ios.note": "Native iOS &amp; iPadOS 26+ app bundling offline Cohere Nano Q8/Q4 weights (<code>463 MB</code>), custom Sussurro Keyboard with anti-Jetsam <code>LoadGuard</code>, <code>Share Extension</code>, <code>Widgets</code>, and compact <code>SRB1</code> binary offloading to Mac Companion over local Wi-Fi.",
    "live.docTitle": "Notes",
    "live.docP1": "Thursday meeting agenda",
    "live.docP2": "Review the prototype with the design team and lock the scope for the next release.",
    "live.dictated": "Remember to send everyone the summary by Friday afternoon.",
    "live.badge": "Zero-Vanishing-Text: saved before paste",
    "live.badgeMetric": "~23.5 ms · 218.8× RT",
    "live.note": "Hold <kbd>Right ⌥</kbd> (or press <kbd>⌥ Space</kbd>) and speak. When you let go, the text is saved to history before it's pasted into the focused app, so nothing is lost if the paste fails.",
    "live.hold": "Hold to dictate",
    "file.int4": "INT4 Fast",
    "file.int8": "INT8 Max",
    "file.name": "weekly-meeting.m4a",
    "file.statusRunning": "Transcribing…",
    "file.statProgress": "Progress",
    "file.statAudio": "Audio processed",
    "file.statSpeed": "Speed",
    "file.statEta": "Remaining",
    "file.cancel": "Cancel",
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
    "reader.play": "Play",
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
    "rel.kbdTitle": "Swipe, type or dictate",
    "rel.kbdText": "Swipe through letters to write a word on iPhone or iPad. The keyboard checks Brazilian Portuguese and US English by default. Tap an alternative or press Backspace once to undo a swipe.",
    "rel.kbdDetail": "Swipe typing runs on device. Dictation requires Microphone and Full Access.",
    "rel.srbTitle": "Let your Mac transcribe",
    "rel.srbText": "Optionally, Mac Companion receives audio from your iPhone over the local network and sends back the text. Sussurro compresses audio before sending it to Macs that support SRB1.",
    "rel.barJson": "JSON with Float32",
    "rel.barJsonVal": "856,851 bytes",
    "rel.barSrb": "SRB1 (Int16 + LZFSE)",
    "rel.barSrbVal": "98,965 bytes",
    "rel.srbDetail": "Measured on a 10 s, 16 kHz synthetic speech-like test signal: <strong class=\"num\">88.45%</strong> fewer bytes on the wire. Real speech will vary.",
    "arch.title": "Inside Sussurro",
    "arch.p1Metric": "23.47 ms",
    "arch.p1Label": "end to end on pt-BR, 218.8× real time",
    "arch.p1Title": "In-process Metal inference",
    "arch.p1Text": "<a href=\"https://github.com/BradleyFarquharson/cohere-metal\" target=\"_blank\" rel=\"noopener noreferrer\"><code>cohere-metal</code></a> links straight into the app, isolated inside <code>actor CohereMetalActor</code>. The 871 MB of weights are memory-mapped once, and <code>keepWarm()</code> keeps the GPU warm only while you're recording.",
    "arch.p1Detail": "Release build benchmark. INT4 decoder by default on Mac, with one-click switching to INT8 or Neural Engine (ANE); on iPhone 18 Pro Max (A20 Pro GPU), bundled Q8/Q4 hits 31.5 ms (164.9× RT) at 238.2 MB peak memory.",
    "arch.p2MetricA": "6 specs",
    "arch.p2LabelA": "formal TLA+ state machines",
    "arch.p2MetricB": "1,399",
    "arch.p2LabelB": "distinct states checked with Everystate",
    "arch.p2Title": "Formally verified state machines",
    "arch.p2Text": "Everystate checks six TLA+ models in <code>Specs/</code>. They cover dictation (190 states), push-to-talk (1,007), iOS handoff (147), keyboard gestures (46), keyboard audio (4) and the warm microphone (5). <code>everystate conform</code> verifies real Swift traces inside <code>swift test</code>.",
    "arch.p2Detail": "Swift 6.4 strict concurrency, with zero <code>@unchecked Sendable</code> across <code>Sources/</code> and <code>ios/</code>.",
    "arch.p3Label": "permissions on history files",
    "arch.p3Title": "Privacy and security",
    "arch.p3Text": "Speech recognition is 100% offline. History lives in an <code>actor</code>, with <code>0o700</code> folders, <code>0o600</code> files (including <code>words/</code> and <code>clips/</code>) and symlink rejection. Pasting resolves <code>⌘V</code> per layout (<code>UCKeyTranslate</code>) and verifies delivery, while the local OpenAI API (<code>127.0.0.1</code>) blocks CSRF/DNS rebinding and iOS Mac Companion ships compact <code>SRB1</code> LZFSE binary audio (<code>−88.45%</code> wire bytes) with one-time pairing.",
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
    "inst.lead": "Sussurro ships as source code. One script installs on Mac, and XcodeGen generates the signed iOS &amp; iPadOS project.",
    "inst.reqSystem": "System",
    "inst.reqSystemVal": "macOS 26+ (Apple Silicon) · iOS &amp; iPadOS 26+",
    "inst.reqTools": "Tools",
    "inst.reqToolsVal": "Xcode 27 or later (+ xcodegen for iOS)",
    "inst.reqModel": "Model",
    "inst.reqModelVal": "Downloads Cohere Transcribe 2.0 Nano: 871 MB on Mac and 463 MB bundled Q8/Q4 on iOS",
    "inst.reqLicense": "License",
    "inst.reqLicenseVal": "MIT. Model weights under Apache 2.0, from Cohere Labs.",
    "inst.s1Title": "Clone Sussurro",
    "inst.s1Text": "SwiftPM fetches <a href=\"https://github.com/BradleyFarquharson/cohere-metal\" target=\"_blank\" rel=\"noopener noreferrer\"><code>cohere-metal</code></a> (pinned to commit <code>e7611be</code>) automatically during build.",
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
      themeToDark: "Mudar para o tema escuro",
      themeToLight: "Mudar para o tema claro",
      themeSystem: "Voltar ao tema do sistema",
      copy: "Copiar",
      copied: "Copiado",
      copyFail: "Use ⌘C",
      copiedAnnounce: "Comandos copiados",
      statusRunning: "Transcrevendo…",
      statusDone: "Concluído",
      statusCancelled: "Cancelado",
      cancel: "Cancelar",
      restart: "Recomeçar",
      play: "Reproduzir",
      pause: "Pausar",
      hudTranscribing: "Transcrevendo…",
      hudPasted: "✓ Colado · 23,5 ms",
      hudCancelled: "Cancelado",
      announcePasted: "Texto salvo no histórico e colado",
    },
    "en-US": {
      themeToDark: "Switch to dark theme",
      themeToLight: "Switch to light theme",
      themeSystem: "Use system theme",
      copy: "Copy",
      copied: "Copied",
      copyFail: "Press ⌘C",
      copiedAnnounce: "Commands copied",
      statusRunning: "Transcribing…",
      statusDone: "Done",
      statusCancelled: "Cancelled",
      cancel: "Cancel",
      restart: "Restart",
      play: "Play",
      pause: "Pause",
      hudTranscribing: "Transcribing…",
      hudPasted: "✓ Pasted · 23.5 ms",
      hudCancelled: "Cancelled",
      announcePasted: "Text saved to history and pasted",
    },
  };

  const LANG_KEY = "sussurro-lang";
  const descMeta = document.querySelector('meta[name="description"]');
  const liveRegion = document.getElementById("live-region");

  const attrPairs = (el) =>
    el.dataset.i18nAttr.split(";").map((pair) => pair.split(":").map((s) => s.trim()));

  // Capture pt-BR originals from the markup so the Portuguese copy has one source.
  const PT = { "meta.title": document.title, "meta.desc": descMeta.content };
  document.querySelectorAll("[data-i18n]").forEach((el) => {
    PT[el.dataset.i18n] ??= el.innerHTML;
  });
  document.querySelectorAll("[data-i18n-attr]").forEach((el) => {
    for (const [attr, key] of attrPairs(el)) PT[key] ??= el.getAttribute(attr);
  });

  const DICT = { "pt-BR": PT, "en-US": EN };
  let lang = "pt-BR";
  const t = (key) => DICT[lang][key] ?? PT[key];
  const ui = (key) => UI[lang][key];

  const announce = (msg) => {
    liveRegion.textContent = "";
    requestAnimationFrame(() => (liveRegion.textContent = msg));
  };

  function detectLang() {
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
      const value = t(el.dataset.i18n);
      if (el.innerHTML !== value) el.innerHTML = value;
    });
    document.querySelectorAll("[data-i18n-attr]").forEach((el) => {
      for (const [attr, key] of attrPairs(el)) el.setAttribute(attr, t(key));
    });
    document.querySelectorAll("[data-lang]").forEach((btn) => {
      btn.setAttribute("aria-pressed", String(btn.dataset.lang === lang));
    });
    if (persist) {
      try {
        localStorage.setItem(LANG_KEY, lang);
      } catch {}
    }
    reader.rebuildWords();
    refreshDynamic();
  }

  /* ------------------------------------------------------------------ */
  /* Theme: system default vs. explicit override of the rendered scheme. */
  /* ------------------------------------------------------------------ */

  const THEME_KEY = "color-scheme";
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
    } catch {
      return null;
    }
  }

  function setScheme(value) {
    schemeMeta.content = value ?? "light dark";
    updateThemeLabel();
  }

  function updateThemeLabel() {
    const current = override();
    let label;
    if (current && current !== systemScheme()) label = ui("themeSystem");
    else label = renderedScheme() === "dark" ? ui("themeToLight") : ui("themeToDark");
    themeBtn.setAttribute("aria-label", label);
    themeBtn.title = label;
  }

  themeBtn.addEventListener("click", () => {
    const current = override();
    if (current && current !== systemScheme()) {
      // Back to system default: drop the stored override.
      try {
        localStorage.removeItem(THEME_KEY);
      } catch {}
      setScheme(null);
      return;
    }
    const next = renderedScheme() === "dark" ? "light" : "dark";
    try {
      localStorage.setItem(THEME_KEY, next);
    } catch {}
    setScheme(next);
  });

  // The OS preference changing never clears a stored override; it only refreshes the label.
  prefersDark.addEventListener("change", updateThemeLabel);

  window.addEventListener("storage", (event) => {
    if (event.key === THEME_KEY || event.key === null) setScheme(readStoredScheme());
    if (event.key === LANG_KEY && event.newValue && Object.hasOwn(DICT, event.newValue)) applyLang(event.newValue, false);
  });

  /* ------------------------------------------------------------------ */
  /* Demo frame: tabs + visibility gating.                                */
  /* ------------------------------------------------------------------ */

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
    });
    activePanel = panels[index].id;
    if (focus) tabs[index].focus();
    syncDemos();
  }

  tabs.forEach((tab, i) => {
    tab.addEventListener("click", () => activateTab(i, false));
    tab.addEventListener("keydown", (event) => {
      const last = tabs.length - 1;
      const target = {
        ArrowRight: i === last ? 0 : i + 1,
        ArrowLeft: i === 0 ? last : i - 1,
        Home: 0,
        End: last,
      }[event.key];
      if (target === undefined) return;
      event.preventDefault();
      activateTab(target, true);
    });
  });

  /* ------------------------------------------------------------------ */
  /* Live dictation: hold-to-talk with Zero-Vanishing-Text reveal.        */
  /* ------------------------------------------------------------------ */

  const live = (() => {
    const hud = document.getElementById("hud");
    const hudText = document.getElementById("hud-text");
    const holdBtn = document.getElementById("hold-btn");
    const dictated = document.getElementById("dictated");
    let textKey = null; // null = show elapsed timer
    let startedAt = 0;
    let ticker = 0;
    let settle = 0;
    let owner = null;

    const clock = (ms) => {
      const s = Math.floor(ms / 1000);
      return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
    };

    function setState(state, key) {
      hud.dataset.state = state;
      textKey = key;
      render();
    }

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
      setState("listening", "hudCancelled");
    }

    function finish(source) {
      if (owner !== source) return;
      releaseOwner();
      setState("transcribing", "hudTranscribing");
      settle = setTimeout(() => {
        dictated.classList.remove("is-pending");
        dictated.classList.add("is-fresh");
        setState("done", "hudPasted");
        announce(ui("announcePasted"));
        settle = setTimeout(() => dictated.classList.remove("is-fresh"), 1800);
      }, 450);
    }

    holdBtn.hidden = false;
    holdBtn.setAttribute("aria-pressed", "false");

    holdBtn.addEventListener("pointerdown", (event) => {
      if (event.button === 0 && start(event.pointerId)) holdBtn.setPointerCapture(event.pointerId);
    });
    holdBtn.addEventListener("pointerup", (event) => finish(event.pointerId));
    for (const type of ["pointercancel", "lostpointercapture"]) {
      holdBtn.addEventListener(type, (event) => {
        if (owner === event.pointerId) stop();
      });
    }
    holdBtn.addEventListener("contextmenu", (event) => event.preventDefault());
    holdBtn.addEventListener("keydown", (event) => {
      if (event.key !== " " && event.key !== "Enter") return;
      event.preventDefault();
      if (!event.repeat) start(event.key);
    });
    holdBtn.addEventListener("keyup", (event) => {
      if (event.key !== " " && event.key !== "Enter") return;
      event.preventDefault();
      finish(event.key);
    });
    holdBtn.addEventListener("blur", () => {
      if (owner === " " || owner === "Enter") stop();
    });

    // Real Right Option push-to-talk while the panel is on screen; chording cancels, like the app.
    document.addEventListener("keydown", (event) => {
      if (owner === "AltRight" && event.code !== "AltRight") {
        stop();
        return;
      }
      if (event.code === "AltRight" && !event.repeat && activePanel === "panel-live" && demoLive()) {
        start("AltRight");
      }
    });
    document.addEventListener("keyup", (event) => {
      if (event.code === "AltRight") finish(event.code);
    });
    window.addEventListener("blur", stop);

    return { render, stop };
  })();

  /* ------------------------------------------------------------------ */
  /* File streaming: simulated chunk-by-chunk progress.                   */
  /* ------------------------------------------------------------------ */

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
      fill.style.transform = `scaleX(${progress})`;
      pct.textContent = `${Math.floor(progress * 100)}%`;
      audio.textContent = clock(progress * TOTAL_SECONDS);
      eta.textContent = state === "done" ? "0:00" : `~${clock((1 - progress) * DEMO_SECONDS)}`;
      status.dataset.state = state;
      status.textContent = ui(
        { running: "statusRunning", done: "statusDone", cancelled: "statusCancelled" }[state],
      );
      btn.textContent = ui(state === "running" ? "cancel" : "restart");

      const visible = state === "done" ? chunks.length : progress === 0 ? 0 : Math.min(chunks.length, Math.ceil(progress * chunks.length));
      chunks.forEach((chunk, i) => {
        chunk.classList.toggle("is-pending", i >= visible);
        chunk.classList.toggle("is-new", state === "running" && i === visible - 1);
      });
    }

    function tick() {
      progress = Math.min(1, progress + TICK_MS / 1000 / DEMO_SECONDS);
      if (progress >= 1) {
        state = "done";
        pause();
      }
      render();
    }

    function pause() {
      clearInterval(timer);
      timer = 0;
    }

    function sync() {
      const shouldRun = state === "running" && activePanel === "panel-file" && demoLive();
      if (shouldRun && !timer) timer = setInterval(tick, TICK_MS);
      if (!shouldRun) pause();
    }

    btn.hidden = false;
    btn.removeAttribute("data-i18n");
    status.removeAttribute("data-i18n");
    btn.addEventListener("click", () => {
      if (state === "running") {
        state = "cancelled";
        pause();
      } else {
        state = "running";
        progress = 0;
      }
      render();
      sync();
    });

    speed.textContent = `${Math.round(TOTAL_SECONDS / DEMO_SECONDS)}× RT`;
    return { render, sync };
  })();

  /* ------------------------------------------------------------------ */
  /* Word-synced reader: segments, scrubber, karaoke words, modes.        */
  /* ------------------------------------------------------------------ */

  const reader = (() => {
    const DURATION = 48;
    const list = document.getElementById("segments");
    const segments = [...list.querySelectorAll(".segment")];
    const scrubber = document.getElementById("scrubber");
    const timeNow = document.getElementById("time-now");
    const playBtn = document.getElementById("play-btn");
    const modeButtons = [...document.querySelectorAll(".mode-switch [data-mode]")];
    let words = []; // { el, start, end }
    let position = 0;
    let playing = false;
    let lastFrame = 0;
    let raf = 0;

    const starts = segments.map((seg) => Number(seg.dataset.start));

    function rebuildWords() {
      words = [];
      segments.forEach((seg, i) => {
        const textEl = seg.querySelector(".seg-text");
        const tokens = textEl.textContent.trim().split(/\s+/);
        const segStart = starts[i];
        const segEnd = (starts[i + 1] ?? DURATION) - 0.4;
        const step = (segEnd - segStart) / tokens.length;
        textEl.textContent = "";
        tokens.forEach((token, j) => {
          const span = document.createElement("span");
          span.className = "w";
          span.textContent = token;
          if (j) textEl.append(" ");
          textEl.append(span);
          words.push({ el: span, start: segStart + j * step, end: segStart + (j + 1) * step });
        });
      });
      render();
    }

    function render() {
      const fmt = (s) => `${String(Math.floor(s / 60)).padStart(2, "0")}:${String(Math.floor(s % 60)).padStart(2, "0")}`;
      const time = fmt(position);
      if (timeNow.textContent !== time) timeNow.textContent = time;
      scrubber.value = String(Math.round(position * 10));
      let active = 0;
      starts.forEach((start, i) => {
        if (position >= start) active = i;
      });
      segments.forEach((seg, i) => seg.classList.toggle("is-active", i === active));
      const started = position > 0 || playing;
      for (const w of words) {
        w.el.classList.toggle("is-spoken", started && w.start <= position);
        w.el.classList.toggle("is-current", started && position >= w.start && position < w.end);
      }
    }

    function frameStep(now) {
      const previousTick = Math.floor(position * 10);
      position = Math.min(DURATION, position + (now - lastFrame) / 1000);
      lastFrame = now;
      if (position >= DURATION) {
        setPlaying(false);
        return;
      }
      // The slider advances in tenths of a second, independent of display refresh rate.
      if (Math.floor(position * 10) !== previousTick) render();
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

    playBtn.removeAttribute("data-i18n-attr");
    playBtn.addEventListener("click", () => setPlaying(!playing));
    scrubber.addEventListener("input", () => {
      position = Number(scrubber.value) / 10;
      render();
    });
    segments.forEach((seg, i) => {
      seg.querySelector(".seg-time").addEventListener("click", () => {
        position = starts[i];
        if (playing) lastFrame = performance.now();
        render();
      });
    });
    modeButtons.forEach((btn) => {
      btn.addEventListener("click", () => {
        list.dataset.mode = btn.dataset.mode;
        modeButtons.forEach((b) => b.setAttribute("aria-pressed", String(b === btn)));
      });
    });

    return {
      rebuildWords,
      refresh: () => playBtn.setAttribute("aria-label", ui(playing ? "pause" : "play")),
      pause: () => playing && setPlaying(false),
    };
  })();

  /* ------------------------------------------------------------------ */
  /* Copy buttons                                                         */
  /* ------------------------------------------------------------------ */

  const copyButtons = [...document.querySelectorAll(".copy-btn")];
  function renderCopyButton(btn) {
    const state = btn.dataset.copied;
    const label = ui(state === "true" ? "copied" : state === "false" ? "copyFail" : "copy");
    btn.textContent = label;
    btn.setAttribute("aria-label", label + " · " + btn.closest(".step").querySelector("h3").textContent);
  }

  copyButtons.forEach((btn) => {
    btn.hidden = false;
    let reset = 0;
    btn.addEventListener("click", async () => {
      const source = document.getElementById(btn.dataset.copy);
      clearTimeout(reset);
      try {
        await navigator.clipboard.writeText(source.textContent);
        btn.dataset.copied = "true";
        announce(ui("copiedAnnounce"));
      } catch {
        // Clipboard API unavailable (insecure context or denied): select for manual copy.
        const range = document.createRange();
        range.selectNodeContents(source);
        const selection = window.getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
        btn.dataset.copied = "false";
        announce(ui("copyFail"));
      }
      renderCopyButton(btn);
      reset = setTimeout(() => {
        delete btn.dataset.copied;
        renderCopyButton(btn);
      }, 1800);
    });
  });

  /* ------------------------------------------------------------------ */
  /* Wiring                                                               */
  /* ------------------------------------------------------------------ */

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

  document.querySelectorAll("[data-lang]").forEach((btn) => {
    btn.addEventListener("click", () => applyLang(btn.dataset.lang, true));
  });

  if ("IntersectionObserver" in window) {
    new IntersectionObserver(
      ([entry]) => {
        frameVisible = entry.isIntersecting;
        syncDemos();
      },
      { threshold: 0.25 },
    ).observe(frame);
  } else {
    frameVisible = true;
  }
  document.addEventListener("visibilitychange", syncDemos);

  const film = document.querySelector(".film video");
  const watch = document.querySelector(".watch");
  function playbackError() {
    watch.hidden = true;
    film.controls = true;
    document.querySelector(".film-error").hidden = false;
  }

  if (film.canPlayType("video/mp4") && !film.error) {
    film.controls = false;
    watch.hidden = false;
    watch.addEventListener("click", () => {
      watch.hidden = true;
      film.controls = true;
      film.focus({ preventScroll: true });
      if (lang === "en-US" && film.textTracks[1]) film.textTracks[1].mode = "showing";
      film.play().catch((error) => {
        if (error.name !== "AbortError") playbackError();
      });
    });
    film.addEventListener("error", playbackError);
  } else {
    playbackError();
  }

  activateTab(0, false);
  applyLang(detectLang(), false);
})();

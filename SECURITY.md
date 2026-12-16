# Security & Privacy Policy

## Privacy Policy (iPhone, iPad, and macOS)

### No Third-Party AI Services
Sussurro does **not** send your voice recordings, transcripts, typed text, personal dictionary, or identifiers to any third-party cloud AI service — including the **Cohere Cloud API**, **OpenAI API**, **Anthropic**, or any external inference provider.
- **On-device speech recognition:** Speech-to-text defaults to **Cohere Transcribe 2.0 Nano**, an open-weight model (Apache 2.0) executed locally on your device's Apple Silicon GPU (`CohereMetal`) or optional Neural Engine bundle (`CohereCoreML`), with Apple's first-party `SpeechAnalyzer` (`AppleSpeechActor`) as system fallback. No audio or text is sent to Cohere.
- **On-device Apple Intelligence (`FoundationModels`):** Optional transcript cleanup, live preview refinement, keyboard next-word suggestions, and the keyboard prompt assistant run locally using Apple's first-party `SystemLanguageModel`.
- **macOS local loopback API:** The optional OpenAI-compatible HTTP endpoint on macOS (`127.0.0.1`) is disabled by default, does not exist in the iOS app, and processes audio locally on your Mac without ever contacting OpenAI.

### Data Processed, Collection, and Purpose
Sussurro has **no user accounts, analytics, advertising, or third-party tracking SDKs** (`PrivacyInfo.xcprivacy`: `NSPrivacyTracking = false`, `NSPrivacyCollectedDataTypes = []`). The developer receives **no** personal data, audio, transcripts, or analytics from your device.
- **On iPhone and iPad:**
  - **Microphone capture:** By default, the microphone opens only while you actively record dictation. If you explicitly turn on the optional **Warm Keyboard Session** (`5m`, `15m`, or `1h`), the app keeps capture active for that window with an in-memory rolling pre-roll capped at 500 ms while idle; idle audio is trimmed/discarded when dictation starts, cancels, expires, or stops.
  - **Local storage:** Dictation audio, imported or shared audio files, up to 200 transcripts, personal vocabulary, replacement rules, and keyboard preferences are stored strictly inside the local app and App Group (`group.dev.mneves.sussurro`) containers.
- **Custom Keyboard (`SussurroKeyboard`):**
  - Typing, swipe decoding, and bilingual autocorrect run offline against two read-only word lists inside the extension bundle. In eligible non-sensitive prose fields with autocorrect enabled, the keyboard locally tracks unfamiliar typed words as pending candidates (up to 300 entries retained up to 60 days) and promotes repeated words to the local learned dictionary inside the App Group container; nothing typed is sent off-device.
  - **Keyboard Full Access:** When enabled, Full Access lets the keyboard coordinate dictation with the host app, read the local history file on tap to display up to five recent dictations, check clipboard availability (`hasStrings`) on empty fields and read clipboard text only when you tap **Paste**, copy redirected dictation or prompt text locally (`localOnly`, 120 s expiration) when the target field changes, and—only when you invoke the optional **✨ AI Prompt**—pass the prompt plus up to 400 characters of surrounding field text to on-device Apple Intelligence (`FoundationModels`). Optional next-word prediction (off by default) uses at most six words locally.
- **Optional Model & Language Asset Downloads:**
  - **Core ML bundle (`ModelManager`):** If you explicitly tap Download, the host app performs a preliminary `HTTPS HEAD` check (when available) and an `HTTPS GET` request to fetch a static, byte-size and SHA-256 verified `.mlpackage` archive from Hugging Face (or a custom HTTPS URL you enter). No audio, transcripts, or personal text are uploaded; ordinary HTTPS transport metadata (such as your IP address) applies to the static file request.
  - **Apple Speech fallback (`AppleSpeechActor`):** If the selected dictation language asset is not yet installed on-device, Apple's `AssetInventory.downloadAndInstall()` may download that system language model directly from Apple without uploading audio to external servers.
- **Optional Mac Companion (`LAN / Tailscale`):** Unpaired by default (and upgraded installs require re-confirming updated consent before remote routing activates). Only after you supply pairing details, review the in-app disclosure (endpoints, device hostname sent on `/pair`, transport notice), and explicitly confirm can Sussurro send dictation audio, Automatic-mode live previews, recovered keyboard audio, and imported or shared audio files—along with language, transcript mode, and timestamp flags—strictly to **your own paired Mac** over your local network or Tailscale. Choose **Local On-Device Only** or tap **Unpair** at any time to stop remote offload. Direct in-keyboard Companion offload runs only when the Keychain credential is readable by the extension; otherwise host-mediated dictation routes through the app.

### Third-Party Data Sharing & Protection
Sussurro does **not** sell, rent, or share personal data with third-party commercial services, analytics providers, ad networks, or cloud AI services. Optional Mac Companion connects solely to a Mac you own and pair; any third-party infrastructure you configure (such as a custom HTTPS model mirror or personal Tailscale tailnet) operates strictly under your own control and endpoints.

### Platform Scope, Retention, Deletion, and Controller Contact
- **iPhone & iPad deletion:** Delete individual dictations in History; tap **Clear learned** in Dictation settings to delete both learned and pending keyboard words; tap **Unpair** in Privacy & Sync to revoke consent and remove Mac pairing credentials from the iOS Keychain (or see an error if Keychain removal fails while remote offload stays disabled); or delete the app to remove all local app/App Group containers (unpair first because Keychain items can outlast app deletion). iOS has no iCloud entitlement and disables iCloud sync.
- **macOS differences:** On macOS, Sussurro supports multiple local/external model variants (`~/.cache/cohere-metal/`), optional user-configured local transcription hooks (receiving transcript text on stdin), optional private-database iCloud sync (requires an iCloud-entitled build; disabled by default), and the optional loopback HTTP server (`127.0.0.1`, disabled by default). Removing `Sussurro.app` on macOS does not automatically delete `~/Library/Application Support/Sussurro/` or external model caches, which can be removed manually from those folders.
- **Data Controller & Privacy Contact:** `conhecendotudo.com.br` (Brasília, DF, Brazil) · Privacy inquiries: [contato@conhecendotudo.com.br](mailto:contato@conhecendotudo.com.br) · Security reports: private GitHub Security Advisories on [`mneves75/sussurro`](https://github.com/mneves75/sussurro).

## Privacy Architecture
By default Sussurro processes speech locally. The optional Mac Companion and sync features are described below.
- Speech recognition runs in-process on Apple Silicon GPU/ANE via [`BradleyFarquharson/cohere-metal`](https://github.com/BradleyFarquharson/cohere-metal) (`CohereMetal`, no network audio uploads).
- Optional post-processing uses Apple's on-device `FoundationModels` framework (`SystemLanguageModel`) with regex-escaped `<transcript>` and `<context>` delimiter isolation (`wrapUntrustedTranscript`, `wrapUntrustedContext`, blocking whitespace/nested-tag bypasses), chunk count bounds (24 chunks), and output length sanity checks to defend against prompt injection inside dictated speech or screen context.
- Transcript history and optional `.m4a` clips are stored locally under `~/Library/Application Support/Sussurro/` inside `0o700` directories with `0o600` file permissions, serialized by `actor HistoryStore` with symlink-escape path containment.
- Temporary clipboard writes for auto-paste are tagged with `org.nspasteboard.TransientType`, `org.nspasteboard.AutoGeneratedType`, and `org.nspasteboard.source`; snapshot payloads are capped at 25 MB, use `Mutex`-backed `PasteboardReadReceipt` timing (`NSPasteboardItemDataProvider`), and restore the previous clipboard only if `NSPasteboard.general.changeCount` still matches Sussurro's write.
- Secure Input (`IsSecureEventInputEnabled()`) and `AXSecureTextField` subroles are excluded automatically: Sussurro skips synthetic `⌘V` in protected contexts and `PasteVerifier` never captures or hashes secure field values.
- Accessibility queries are bounded by `AccessibilityTimeoutGuard` (`2.0 s` system-wide / `0.05 s` per-element probe without mutating the system-wide element), and `DeliveryTargetAssessment` avoids firing `⌘V` into guaranteed non-editable controls.
- `ProtectedSpanScanner` protects URLs, email addresses, and backtick code spans from replacement-rule mutation.

## iPhone and iPad app
- Sussurro for iPhone and iPad collects no data. It has no account, analytics, advertising or tracking, and the developer receives nothing from your device.
- Dictation audio, imported or shared files, transcripts, your dictionary and keyboard preferences are processed and stored on the device, in the container shared by the app and its keyboard. The app keeps up to 200 dictations.
- The keyboard asks for Full Access so it can start dictation via the app, display up to five recent dictations from local history, check/paste from the clipboard on empty fields when you tap Paste, copy redirected output with 120 s local expiration, and pass bounded field context to on-device Apple Intelligence when you invoke the prompt assistant. It does not send what you type anywhere.
- The iOS app does not sync to iCloud. Once you pair your own Mac and confirm the disclosure, Sussurro can send dictation, recovered, imported, or shared audio to that Mac over your network before trying the device, unless you choose Local On-Device Only in Privacy & Sync (see the Companion limitations below).
- Delete individual dictations in History, clear learned and pending keyboard words in Dictation settings, or delete the app to remove its containers. The Mac pairing is kept in the iOS Keychain, which can outlast the app, so choose Unpair in Privacy & Sync before you delete the app.

In Automatic mode the iOS host asks the paired Mac for the first useful preview, then prefers local Cohere for overlapping windows. If those engines fail, previews may still go to the paired Mac. Final recognition still sends the full recording when using the Mac. Select **Local only** to keep recognition on the device.

## Keyboard suggestions and recent items
- Typed corrections consult iOS and two read-only word lists in the extension bundle. The lookup runs on device, needs no Full Access and does not add a typed-word log. The existing learned dictionary remains separate.
- Optional Apple Foundation Models prediction is off by default. It uses up to six words on the device and only offers a word for manual insertion. The keyboard checks field eligibility, selection, memory and document context. It skips protected input and fields that disable predictions.
- The recent dictations menu reads up to five entries on demand with Full Access. It does not maintain a clipboard history. Recent emoji and dictionary preferences are stored separately from transcripts.
- The host and keyboard coordinate history changes with a lock in the shared container. An import may remain in the inbox for recovery if processing fails. Unfinished keyboard audio stays in the shared container after a recognition failure. The host retries failed recognition on the next launch.

## Media & File Input Hardening
- `AudioFileDecoder` accepts local regular files only (`url.isFileURL`, symlink resolution, 512 MB file limit, 2-hour 16 kHz decoded sample cap).
- `AVURLAsset` opens media with `AVAssetReferenceRestrictions.forbidAll`, preventing disguised `.mp4`/`.mov` reference manifests from making internal network (SSRF) or arbitrary file requests.
- `TranscribeAudioFileIntent` enforces the same 512 MB size cap and writes temporary payloads off `@MainActor` with `0o600` permissions.

## Companion & Local OpenAI API Hardening
- Both the Mac Companion server and the OpenAI-compatible local `/v1/audio/transcriptions` API are **opt-in and disabled by default**.
- Companion pairing uses a one-time pairing secret exchanged over `/pair` for per-device constant-time Bearer tokens (`CompanionAuth.constantTimeEquals`).
- **Known limitation — LAN transport is plaintext HTTP.** The Companion does not yet serve TLS, so on the local network the pairing secret, the Bearer token, and dictation audio travel unencrypted. Enable it only on a trusted network, or reach the Mac over Tailscale (WireGuard-encrypted). Self-signed TLS with certificate pinning in the pairing QR is planned.
- **Known limitation — the loopback API has no token.** Any process on the Mac (any local user) can submit audio to `127.0.0.1` while the API is enabled; it can read only the transcript of the audio it sends, never history or settings. Browsers are blocked by the `Origin`/`Host` guards.
- `/v1/health` and `/v1/audio/transcriptions` are restricted strictly to loopback peers (`isLoopbackPeer`), reject any cross-origin `Origin` header (`403 Forbidden`), reject non-loopback `Host` headers to defeat DNS rebinding (`403 Forbidden` JSON-encoded), cap headers at `64 KB` and bodies at `64 MB` (`413 Payload Too Large`) — the body limit is decided from the headers, so only an authorized audio route (valid Bearer token, or a guarded loopback API request) may announce more than `64 KB` and an unauthorized one is answered `401` before any body byte is buffered; at most 8 connections are served at once, enforce a `15 s` request-receipt timeout (disarmed once the request is fully read, so long transcriptions are not cut off), refuse duplicate `Content-Length` and any `Transfer-Encoding` (`400`), and write uploaded audio only to ephemeral `0o600` temp files deleted unconditionally on completion.

## URL Scheme Security (`sussurro://`)
- Incoming `sussurro://` URLs are parsed strictly via `URLComponents` (`SussurroURLParser`): non-`sussurro` schemes, userinfo, ports, queries, fragments, non-root paths, and unlisted hosts are rejected, and state-mutating commands (`toggle`, `start`, `paste-last`) enforce a 150 ms burst cooldown.
- Privileged URL automation (`sussurro://toggle|start|stop|cancel|paste-last`) is **disabled by default** (`urlAutomationEnabled = false`, `allowURLPasteLast = false`) so no same-session app can activate the microphone or paste without explicit user opt-in under **Settings → Hotkeys**.
- iOS: `sussurro-dictation://keyboard/record` starts the microphone only for a fresh (≤ 10 s), single-use handoff that the Sussurro Keyboard wrote to the App Group immediately before opening the app; a bare or replayed URL from another app is refused, and `/start` only brings the app forward (Warm mode is enabled in-app).
- `sussurro://hud-demo` is disabled in Release builds unless launched with `SUSSURRO_ALLOW_HUD_DEMO=1`.
- Background `AppIntents` enforce `IntentAuthenticationPolicy.requiresLocalDeviceAuthentication`.
- Auto-paste verifies the frontmost application PID matches the window active when dictation began (`.copiedFocusChanged` prevents pasting into an unintended window), and preserves clipboards > 25 MB or overlapping transient pastes intact.

## Reporting a Vulnerability
Please open a private GitHub Security Advisory on `mneves75/sussurro` or contact the repository owner directly. Do not disclose security issues in public issues.

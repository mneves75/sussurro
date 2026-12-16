# Security & Privacy Policy

## Privacy Policy (iPhone, iPad, and macOS)

### No Third-Party AI Services
Sussurro does **not** send your voice recordings, transcripts, typed text, personal dictionary, or identifiers to any third-party AI service — including the **Cohere Cloud API**, **OpenAI API**, **Anthropic**, or any external cloud inference server.
- **On-device speech recognition:** Speech-to-text uses **Cohere Transcribe 2.0 Nano**, an open-weight model (Apache 2.0) embedded in the app and executed locally on your device's Apple Silicon GPU (`CohereMetal`) or Neural Engine (`CohereCoreML`), with Apple's first-party on-device `SpeechAnalyzer` (`AppleSpeechActor`) as system fallback. No audio or text is sent to Cohere.
- **On-device Apple Intelligence (`FoundationModels`):** Optional transcript cleanup, live preview refinement, keyboard next-word suggestions, and the keyboard prompt assistant run locally using Apple's first-party `SystemLanguageModel`.
- **macOS local loopback API:** The optional OpenAI-compatible HTTP endpoint on macOS (`127.0.0.1`) is disabled by default, does not exist in the iOS app, and processes audio locally on your Mac without ever contacting OpenAI.

### Data Processed, Collection, and Purpose
Sussurro has **no user accounts, analytics, advertising, or third-party tracking SDKs** (`PrivacyInfo.xcprivacy`: `NSPrivacyTracking = false`, `NSPrivacyCollectedDataTypes = []`). The developer receives **zero** personal data from your device.
- **On iPhone and iPad:** Microphone audio (captured only when you tap Dictate), imported or shared audio files, up to 200 saved dictations, your personal vocabulary, text replacement rules, and keyboard preferences are processed and stored strictly inside the local app and App Group (`group.dev.mneves.sussurro`) containers.
- **Custom Keyboard (`SussurroKeyboard`):** Typing, swipe decoding, and bilingual autocorrect run offline against two read-only word lists inside the extension bundle. Full Access is requested only so the keyboard can start dictation via the host app and read up to five recent dictations on demand. What you type in other apps is never logged to a typed-word server or sent outside the device.
- **Optional Core ML Model Download:** If you explicitly tap Download in Model Manager, the host app performs a one-way HTTPS HEAD or HTTPS GET request to fetch a static, SHA-256-verified `.mlpackage` weight archive from Hugging Face (or a custom HTTPS mirror URL you enter). Zero audio, transcripts, or personal data are uploaded; standard HTTP transport metadata (such as your IP address) applies to downloading that static file.
- **Optional Mac Companion (`LAN / Tailscale`):** Unpaired by default. Only after you paste pairing credentials, review the in-app disclosure, and confirm pairing will Sussurro send dictation audio, selected language, and mode strictly to **your own paired Mac** over your local network or personal Tailscale network.

### Third-Party Data Sharing & Protection
Sussurro does **not** sell, rent, or share personal data with third parties for AI inference, analytics, or advertising. Optional iCloud synchronization (`CloudKit` private database) is available exclusively on macOS (opt-in, disabled by default) and is disabled in the iOS app (which carries no iCloud entitlement).

### Data Retention, Deletion, and Controller Contact
- **Delete items or clear history:** Delete individual dictations in History, clear keyboard learned words in Dictation settings, or tap **Unpair** in Privacy & Sync (which removes pairing credentials from the iOS Keychain).
- **Remove all local data:** Deleting the app removes the local app container, App Group container, transcripts, audio clips, and dictionaries.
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
- Dictation audio, transcripts, your dictionary and keyboard preferences are processed and stored on the device, in the container shared by the app and its keyboard. The app keeps up to 200 dictations.
- The keyboard asks for Full Access so it can start a dictation in the app and read your recent dictations. It does not send what you type anywhere.
- The iOS app does not sync to iCloud. Once you pair your own Mac, Sussurro can send dictation audio to that Mac over your network before trying the device, unless you choose Local On-Device Only in Privacy & Sync (see the Companion limitations below).
- Delete individual dictations in History. Deleting the app removes its dictations, dictionary and preferences. The Mac pairing is kept in the iOS Keychain, which can outlast the app, so choose Unpair in Privacy & Sync before you delete the app.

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

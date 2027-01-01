import AVFAudio
import Foundation
import os
import SussurroCore
import UIKit
import WebKit

/// The page is preloaded without microphone access. Each recording owns its callbacks.
@MainActor
final class WebKitKeyboardCapture: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private static let handlerName = "sussurro"
    private let webView: WKWebView
    private(set) var isPageLoaded = false
    private(set) var needsRebuild = false
    private var capability: KeyboardWebCaptureCapability?
    private var session = 0
    private var audio = KeyboardAudioStream()
    private let epoch = ContinuousClock.now
    private var now: Duration { epoch.duration(to: .now) }
    private var resampler = StreamingPCM16Resampler()
    private var onSamples: (@MainActor ([Float], Float) -> Void)?
    private var onFailure: (@MainActor (String) -> Void)?
    private var onStopped: (@MainActor () -> Void)?
    private var watchdog: Task<Void, Never>?
    private var uiLanguage: AppUILanguage = .system
    var isCapturing: Bool { audio.phase != .idle }
    var isAvailable: Bool { !needsRebuild && !(capability?.isUnavailable ?? false) }

    init(host: UIView, configuration: WKWebViewConfiguration = WKWebViewConfiguration()) {
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakMessageHandler(self), name: Self.handlerName)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isUserInteractionEnabled = false
        webView.alpha = 0.02
        host.addSubview(webView)
        webView.loadHTMLString(Self.htmlPage, baseURL: URL(string: "https://keyboard.sussurro.local/"))
    }

    func attach(to host: UIView) {
        if !needsRebuild, webView.superview !== host { host.addSubview(webView) }
    }

    func detach() {
        if isCapturing { stopCapture(discardPendingBuffer: true) }
        webView.removeFromSuperview()
    }

    func startCapture(
        uiLanguage: AppUILanguage = .system,
        onSamples: @escaping @MainActor ([Float], Float) -> Void,
        onFailure: @escaping @MainActor (String) -> Void
    ) {
        self.uiLanguage = uiLanguage
        let pt = uiLanguage.resolvedIsPortuguese
        guard isAvailable, !isCapturing else {
            onFailure(pt ? "Captura no teclado indisponível." : "In-keyboard capture is unavailable.")
            return
        }
        session &+= 1
        self.onSamples = onSamples
        self.onFailure = onFailure
        resampler.reset()
        audio.apply(.start, at: now)
        watchdog = Task { [weak self, session] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self, self.session == session else { return }
                if self.audio.apply(.tick, at: self.now) == .timedOut {
                    let msg = self.uiLanguage.resolvedIsPortuguese
                        ? "Sem sinal do microfone. Tente novamente no app Sussurro."
                        : "No microphone signal. Try again in the Sussurro app."
                    self.fail(msg)
                    return
                }
            }
        }
        if isPageLoaded { evaluateStartScript() }
    }

    private func evaluateStartScript() {
        webView.evaluateJavaScript("window.sussurroStart(\(session)); true;") { [weak self, session] _, error in
            guard let self, self.session == session, self.isCapturing, error != nil else { return }
            self.fail(Self.localizedError(code: "capture_failed", language: self.uiLanguage))
        }
    }

    func stopCapture(discardPendingBuffer: Bool, completion: (@MainActor () -> Void)? = nil) {
        guard isCapturing else { completion?(); return }
        watchdog?.cancel()
        audio.apply(.stop, at: now)
        let discard = discardPendingBuffer || audio.phase == .idle
        webView.evaluateJavaScript("window.sussurroStop(\(discard), \(session)); true;", completionHandler: nil)
        if discard {
            onStopped = nil
            finish()
            completion?()
            return
        }
        onStopped = completion
        watchdog = Task { [weak self, session] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self, self.session == session else { return }
            self.tearDown()
        }
    }

    private func finish() {
        watchdog?.cancel()
        watchdog = nil
        audio.apply(.finish, at: now)
        onSamples = nil
        onFailure = nil
        let stopped = onStopped
        onStopped = nil
        stopped?()
    }

    private func fail(_ message: String) {
        let failure = onStopped == nil ? onFailure : nil
        tearDown()
        failure?(message)
    }

    func tearDown() {
        guard !needsRebuild else { return }
        needsRebuild = true
        webView.evaluateJavaScript("window.sussurroStop(true, \(session)); true;", completionHandler: nil)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
        webView.removeFromSuperview()
        finish()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isPageLoaded = true
        if audio.phase == .starting { evaluateStartScript() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let msg = uiLanguage.resolvedIsPortuguese
            ? "Processo de áudio WebKit encerrado pelo sistema."
            : "WebKit audio process was terminated by the system."
        fail(msg)
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.handlerName, let body = message.body as? [String: Any],
              let type = body["type"] as? String else {
            return
        }
        switch type {
        case "capability":
            let cap = KeyboardWebCaptureCapability(
                hasGetUserMedia: (body["mic"] as? Bool) ?? false,
                hasAudioContext: (body["audio"] as? Bool) ?? false
            )
            capability = cap
            KeyboardCaptureAvailability().record(cap)
        case "pcm":
            guard isCapturing, body["id"] as? Int == session,
                  let rate = body["rate"] as? Double, let base64 = body["data"] as? String,
                  base64.utf8.count <= 16_384, let data = Data(base64Encoded: base64) else { return }
            let samples = resampler.appendPCM16(data, inputSampleRate: rate)
            if case let .display(level) = audio.apply(.samples(samples), at: now) {
                onSamples?(samples, level)
            }
        case "interrupted":
            if isCapturing, body["id"] as? Int == session { audio.apply(.interrupted, at: now) }
        case "resumed":
            if isCapturing, body["id"] as? Int == session { audio.apply(.resumed, at: now) }
        case "stopped":
            if body["id"] as? Int == session, audio.phase == .draining { finish() }
        case "error":
            guard isCapturing, body["id"] as? Int == session else { return }
            fail(Self.localizedError(code: body["code"] as? String, language: uiLanguage))
        default:
            break
        }
    }

    static func localizedError(code: String?, language: AppUILanguage) -> String {
        let pt = language.resolvedIsPortuguese
        return switch code {
        case "mic_denied":
            pt ? "Permissão de microfone negada." : "Microphone permission denied."
        case "mic_unavailable":
            pt ? "Microfone indisponível." : "Microphone unavailable."
        case "mic_disconnected":
            pt ? "Microfone desconectado." : "Microphone disconnected."
        case "mic_busy":
            pt ? "Microfone ocupado por outro app." : "Microphone is busy in another app."
        default:
            pt ? "Erro ao capturar áudio." : "Audio capture error."
        }
    }

    private static let htmlPage = """
    <!doctype html><meta charset="utf-8"><script>
    let current = null;
    const post = m => window.webkit.messageHandlers.sussurro.postMessage(m);
    post({type: "capability", mic: !!navigator.mediaDevices?.getUserMedia, audio: typeof AudioContext !== "undefined"});
    function release(job) {
      if (current === job) current = null;
      job.flush?.();
      if (job.node) job.node.onaudioprocess = null;
      job.stream?.getTracks().forEach(t => t.stop());
      job.ctx?.close().catch(() => {});
    }
    window.sussurroStart = async function(id) {
      if (current) release(current);
      const job = current = {id};
      const fail = (message, code) => {
        if (current !== job) return;
        release(job);
        post({type: "error", id, message, code});
      };
      try {
        const audio = {channelCount: 1, echoCancellation: false, noiseSuppression: false, autoGainControl: false};
        try {
          job.stream = await navigator.mediaDevices.getUserMedia({audio});
        } catch (error) {
          if (current !== job || error.name !== "OverconstrainedError") throw error;
          job.stream = await navigator.mediaDevices.getUserMedia({audio: true});
        }
        if (current !== job) return release(job);
        const track = job.stream.getAudioTracks()[0];
        if (!track || track.readyState === "ended") return fail("Microphone unavailable.", "mic_unavailable");
        track.onended = () => fail("Microphone disconnected.", "mic_disconnected");
        const ctx = job.ctx = new AudioContext();
        const reportState = () => {
          if (current !== job) return;
          if (track.muted || ctx.state === "suspended" || ctx.state === "interrupted") {
            post({type: "interrupted", id});
            if (ctx.state === "suspended" || ctx.state === "interrupted") ctx.resume().catch(() => {});
          } else if (ctx.state === "running") {
            post({type: "resumed", id});
          }
        };
        ctx.onstatechange = track.onmute = track.onunmute = reportState;
        await ctx.resume();
        if (current !== job) return;
        const source = ctx.createMediaStreamSource(job.stream);
        const node = job.node = ctx.createScriptProcessor(ctx.sampleRate <= 24000 ? 1024 : 4096, 1, 1);
        node.onaudioprocess = event => {
          if (current !== job || track.muted) return;
          const input = event.inputBuffer.getChannelData(0);
          const pcm = new Int16Array(input.length);
          for (let i = 0; i < input.length; i++) {
            const sample = Math.max(-1, Math.min(1, input[i]));
            pcm[i] = sample < 0 ? sample * 32768 : sample * 32767;
          }
          const data = btoa(String.fromCharCode(...new Uint8Array(pcm.buffer)));
          post({type: "pcm", id, rate: ctx.sampleRate, data});
          job.flush?.();
        };
        source.connect(node);
        node.connect(ctx.destination);
      } catch (error) {
        const name = error && error.name;
        let code = "capture_failed";
        if (name === "NotAllowedError" || name === "PermissionDeniedError" || name === "SecurityError") code = "mic_denied";
        else if (name === "NotFoundError" || name === "DevicesNotFoundError") code = "mic_unavailable";
        else if (name === "NotReadableError" || name === "TrackStartError" || name === "AbortError") code = "mic_busy";
        fail("", code);
      }
    };
    window.sussurroStop = async function(discard, id) {
      const job = current;
      if (!job || job.id !== id) return;
      if (!discard && job.node && job.ctx.state === "running") {
        await new Promise(resolve => {
          const timer = setTimeout(resolve, 250);
          job.flush = () => { clearTimeout(timer); resolve(); };
        });
      }
      if (current !== job) return;
      release(job);
      post({type: "stopped", id});
    };
    </script>
    """
}

/// Process-wide pool sharing a single `WKWebView` capture container across keyboard presentations
/// so dismissed `KeyboardViewController` hierarchies are never pinned in memory by WebKit.
@MainActor
final class KeyboardWebCapturePool {
    static let shared = KeyboardWebCapturePool()

    private var sharedCapture: WebKitKeyboardCapture?
    private var ownership = KeyboardCaptureOwnership()

    var hasWarmCapture: Bool {
        sharedCapture != nil && sharedCapture?.needsRebuild == false
    }

    func prepare(ownerID: Int, host: UIView, memoryWarned: Bool) {
        pruneTerminated()
        guard AVAudioApplication.shared.recordPermission == .granted else { return }
        guard !KeyboardCaptureAvailability().isUnavailable else { return }
        let headroom = UInt64(os_proc_available_memory())
        guard KeyboardLaunchWork.allowsOptionalWork(headroomBytes: headroom, memoryWarned: memoryWarned) else {
            return
        }
        guard ownership.canAcquire(by: ownerID), ownership.acquireIdle(by: ownerID) else {
            return
        }
        let capture = ensureSharedCapture(host: host)
        capture.attach(to: host)
    }

    func acquireForCapture(ownerID: Int, host: UIView, memoryWarned: Bool) -> WebKitKeyboardCapture? {
        pruneTerminated()
        guard !KeyboardCaptureAvailability().isUnavailable else { return nil }
        let isWarm = hasWarmCapture
        let headroom = UInt64(os_proc_available_memory())
        guard KeyboardMemoryBudget.allowsCaptureStart(
            headroomBytes: headroom,
            isWarmCapture: isWarm,
            memoryWarned: memoryWarned
        ) else {
            return nil
        }
        guard ownership.beginCapture(by: ownerID) else {
            return nil
        }
        let capture = ensureSharedCapture(host: host)
        capture.attach(to: host)
        return capture
    }

    func endCapture(ownerID: Int) {
        ownership.endCapture(by: ownerID)
    }

    func park(ownerID: Int) {
        guard ownership.park(by: ownerID) else { return }
        sharedCapture?.detach()
    }

    func handleMemoryWarning(ownerID: Int) {
        guard ownership.evictForMemoryWarning(by: ownerID) else { return }
        let evicted = sharedCapture
        sharedCapture = nil
        evicted?.tearDown()
    }

    func ownerDidDeinit(_ ownerID: Int) {
        guard ownership.ownerDidDeinit(ownerID) else { return }
        sharedCapture?.detach()
    }

    private func pruneTerminated() {
        if sharedCapture?.needsRebuild == true {
            _ = ownership.dropTerminated(by: nil)
            let stale = sharedCapture
            sharedCapture = nil
            stale?.tearDown()
        }
    }

    private func ensureSharedCapture(host: UIView) -> WebKitKeyboardCapture {
        if let existing = sharedCapture, !existing.needsRebuild {
            return existing
        }
        let created = WebKitKeyboardCapture(host: host)
        sharedCapture = created
        return created
    }
}

private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?

    init(_ target: any WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

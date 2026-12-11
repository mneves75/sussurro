import AVFAudio
import Foundation
import os
import SussurroCore
import UIKit
import WebKit

@MainActor
protocol KeyboardCaptureTransport: AnyObject {
    var isAvailable: Bool { get }
    var needsRebuild: Bool { get }
    func attach(to host: UIView)
    func detach()
    func startCapture(
        onStarted: @escaping @MainActor (Double) -> Void,
        onSamples: @escaping @MainActor ([Float], Float) -> Void,
        onFailure: @escaping @MainActor (String) -> Void
    )
    func stopCapture(discardPendingBuffer: Bool, completion: (@MainActor () -> Void)?)
    func tearDown()
}

/// Kill-switchable `WKWebView` `getUserMedia` transport for in-keyboard microphone capture.
/// Pre-warms a blank HTML page (zero mic access while idle) and opens `getUserMedia` strictly
/// on user commit, draining the trailing buffer and closing tracks immediately on stop.
@MainActor
final class WebKitKeyboardCapture: NSObject, KeyboardCaptureTransport, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private static let handlerName = "sussurro"
    private static let startupTimeoutDuration: Duration = .seconds(4.5)

    private let webView: WKWebView
    private var isPageLoaded = false
    private var startWhenLoaded = false
    private(set) var isCapturing = false
    private var processTerminated = false
    private(set) var isTornDown = false
    var isKilledBySwitch = false

    private var capability: KeyboardWebCaptureCapability?
    private var captureSampleRate: Double = 16_000
    private var resampler = StreamingPCM16Resampler(targetSampleRate: 16_000)

    private var onStarted: (@MainActor (Double) -> Void)?
    private var onSamples: (@MainActor ([Float], Float) -> Void)?
    private var onFailure: (@MainActor (String) -> Void)?
    var onCapability: (@MainActor (KeyboardWebCaptureCapability) -> Void)?
    var onProcessTerminated: (@MainActor () -> Void)?

    private var stopWaiters: [@MainActor () -> Void] = []
    private var startupWatchdogTask: Task<Void, Never>?
    private var stopTimeoutTask: Task<Void, Never>?

    var isAvailable: Bool {
        !isKilledBySwitch && !isTornDown && !processTerminated && !(capability?.isUnavailable ?? false)
    }

    var needsRebuild: Bool {
        isTornDown || processTerminated
    }

    init(host: UIView) {
        let configuration = WKWebViewConfiguration()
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
        guard !isTornDown else { return }
        if webView.superview !== host {
            host.addSubview(webView)
        }
    }

    func detach() {
        startWhenLoaded = false
        webView.removeFromSuperview()
        if !isCapturing {
            onStarted = nil
            onSamples = nil
            onFailure = nil
        }
    }

    func startCapture(
        onStarted: @escaping @MainActor (Double) -> Void,
        onSamples: @escaping @MainActor ([Float], Float) -> Void,
        onFailure: @escaping @MainActor (String) -> Void
    ) {
        guard isAvailable else {
            let reason: String
            if let capability, capability.isUnavailable {
                reason = "Captura WebKit indisponível neste dispositivo (Modo de Bloqueio ou sem áudio)."
            } else {
                reason = "Captura no teclado indisponível."
            }
            onFailure(reason)
            return
        }

        self.onStarted = onStarted
        self.onSamples = onSamples
        self.onFailure = onFailure
        resampler.reset()
        captureSampleRate = 16_000
        isCapturing = true
        scheduleStartupWatchdog()

        guard isPageLoaded else {
            startWhenLoaded = true
            return
        }
        evaluateStartScript()
    }

    func stopCapture(discardPendingBuffer: Bool, completion: (@MainActor () -> Void)? = nil) {
        startWhenLoaded = false
        cancelStartupWatchdog()

        guard isCapturing, !isTornDown, !processTerminated else {
            isCapturing = false
            completion?()
            return
        }

        if let completion {
            stopWaiters.append(completion)
        }
        webView.evaluateJavaScript("window.sussurroStop(\(discardPendingBuffer)); true;") { [weak self] _, error in
            guard error != nil else { return }
            Task { @MainActor [weak self] in
                self?.didStop()
            }
        }
        stopTimeoutTask?.cancel()
        stopTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled, !self.stopWaiters.isEmpty else { return }
            self.tearDown()
        }
    }

    func tearDown() {
        guard !isTornDown else {
            didStop()
            return
        }
        isTornDown = true
        startWhenLoaded = false
        cancelStartupWatchdog()
        stopTimeoutTask?.cancel()
        stopTimeoutTask = nil

        webView.evaluateJavaScript("window.sussurroStop(true); true;", completionHandler: nil)
        webView.loadHTMLString("", baseURL: nil)
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
        webView.removeFromSuperview()

        onStarted = nil
        onSamples = nil
        onFailure = nil
        onCapability = nil
        onProcessTerminated = nil
        didStop()
    }

    // MARK: - Private

    private func evaluateStartScript() {
        webView.evaluateJavaScript("window.sussurroStart(); true;") { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.cancelStartupWatchdog()
                let failure = self.onFailure
                self.onFailure = nil
                self.didStop()
                failure?(error.localizedDescription)
            }
        }
    }

    private func scheduleStartupWatchdog() {
        cancelStartupWatchdog()
        startupWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.startupTimeoutDuration)
            guard let self, !Task.isCancelled, self.isCapturing else { return }
            let failure = self.onFailure
            self.onFailure = nil
            self.stopCapture(discardPendingBuffer: true, completion: nil)
            failure?("Tempo esgotado ao iniciar microfone no teclado.")
        }
    }

    private func cancelStartupWatchdog() {
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
    }

    private func didStop() {
        isCapturing = false
        onStarted = nil
        onSamples = nil
        onFailure = nil
        stopTimeoutTask?.cancel()
        stopTimeoutTask = nil
        let waiters = stopWaiters
        stopWaiters.removeAll()
        for waiter in waiters {
            waiter()
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isPageLoaded = true
        if startWhenLoaded {
            startWhenLoaded = false
            evaluateStartScript()
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isPageLoaded = false
        processTerminated = true
        startWhenLoaded = false
        cancelStartupWatchdog()
        let wasCapturing = isCapturing
        let failure = onFailure
        onProcessTerminated?()
        didStop()
        if wasCapturing {
            failure?("Processo de áudio WebKit encerrado pelo sistema.")
        }
        Task { @MainActor [weak self] in
            self?.tearDown()
        }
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
            onCapability?(cap)
        case "started":
            cancelStartupWatchdog()
            captureSampleRate = (body["rate"] as? Double) ?? 16_000
            onStarted?(captureSampleRate)
        case "pcm":
            cancelStartupWatchdog()
            guard let base64 = body["data"] as? String, let data = Data(base64Encoded: base64) else {
                return
            }
            let resampled = resampler.appendPCM16(data, inputSampleRate: captureSampleRate)
            guard !resampled.isEmpty else { return }
            let peak = Float((body["peak"] as? Double) ?? 0)
            onSamples?(resampled, peak)
        case "stopped":
            didStop()
        case "error":
            cancelStartupWatchdog()
            let message = (body["message"] as? String) ?? "Erro ao capturar áudio."
            let failure = onFailure
            onFailure = nil
            didStop()
            failure?(message)
        default:
            break
        }
    }

    // MARK: - Capture Page

    private static let htmlPage = """
    <!doctype html><meta charset="utf-8"><script>
    let ctx = null, stream = null, source = null, node = null;
    let running = false, generation = 0, flushed = null, stopping = null;
    const post = (m) => window.webkit.messageHandlers.sussurro.postMessage(m);
    post({
      type: "capability",
      mic: !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia),
      audio: typeof AudioContext !== "undefined"
    });
    const release = (s, c) => {
      if (s) { try { s.getTracks().forEach((t) => t.stop()); } catch (_) {} }
      if (c) { c.close().catch(() => {}); }
    };
    window.sussurroStart = async function() {
      while (stopping) {
        await stopping;
      }
      if (running) return;
      running = true;
      const token = ++generation;
      const stale = () => token !== generation;
      let s = null, c = null;
      try {
        if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
          running = false;
          post({ type: "error", message: "getUserMedia indisponível no teclado." });
          return;
        }
        try {
          s = await navigator.mediaDevices.getUserMedia({
            audio: {
              channelCount: 1,
              echoCancellation: false,
              noiseSuppression: false,
              autoGainControl: false
            }
          });
        } catch (constraintErr) {
          s = await navigator.mediaDevices.getUserMedia({ audio: true });
        }
        if (stale()) return release(s, null);
        try {
          c = new AudioContext({ sampleRate: 16000 });
        } catch (_) {
          c = new AudioContext();
        }
        await c.resume();
        if (stale()) return release(s, c);

        stream = s;
        ctx = c;
        const activeTrack = stream.getAudioTracks()[0];
        if (activeTrack) {
          activeTrack.onended = () => {
            if (running && ctx && ctx.state === "suspended") {
              ctx.resume().catch(() => {});
            }
          };
          activeTrack.onmute = () => {
            if (running && ctx && ctx.state === "suspended") {
              ctx.resume().catch(() => {});
            }
          };
        }
        ctx.onstatechange = () => {
          if (running && ctx && ctx.state === "suspended") {
            ctx.resume().catch(() => {});
          }
        };

        source = ctx.createMediaStreamSource(stream);
        const bufferFrames = ctx.sampleRate <= 24000 ? 1024 : 4096;
        node = ctx.createScriptProcessor(bufferFrames, 1, 1);
        node.onaudioprocess = (event) => {
          if (!running && !flushed) return;
          const input = event.inputBuffer.getChannelData(0);
          const pcm = new Int16Array(input.length);
          let peak = 0;
          for (let i = 0; i < input.length; i++) {
            const sample = Math.max(-1, Math.min(1, input[i]));
            const absVal = Math.abs(sample);
            if (absVal > peak) peak = absVal;
            pcm[i] = sample < 0 ? sample * 0x8000 : sample * 0x7fff;
          }
          const bytes = new Uint8Array(pcm.buffer);
          let binary = "";
          for (let i = 0; i < bytes.length; i += 0x8000) {
            binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
          }
          post({ type: "pcm", data: btoa(binary), peak });
          if (flushed) flushed();
        };
        source.connect(node);
        node.connect(ctx.destination);
        post({ type: "started", rate: ctx.sampleRate, frames: bufferFrames });
      } catch (error) {
        if (stale()) return release(s, c);
        running = false;
        if (s !== stream) release(s, c);
        const msg = (error && (error.name ? error.name + ": " + error.message : error.message)) || String(error);
        post({ type: "error", message: msg });
      }
    };
    window.sussurroStop = async function(discardBuffer = false) {
      generation++;
      const wasRunning = running;
      running = false;
      if (flushed) flushed();
      let done = () => {};
      if (wasRunning) stopping = new Promise((resolve) => (done = resolve));
      if (!discardBuffer && wasRunning && node && ctx && ctx.state === "running") {
        await new Promise((resolve) => {
          const timer = setTimeout(() => flushed && flushed(), 250);
          flushed = () => { clearTimeout(timer); flushed = null; resolve(); };
        });
      }
      try { node && node.disconnect(); source && source.disconnect(); } catch (_) {}
      if (stream) { try { stream.getTracks().forEach((t) => t.stop()); } catch (_) {} }
      if (ctx) { try { await ctx.close(); } catch (_) {} }
      ctx = stream = source = node = null;
      post({ type: "stopped" });
      if (wasRunning) stopping = null;
      done();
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
        if let capture = sharedCapture {
            if capture.isCapturing {
                capture.stopCapture(discardPendingBuffer: true, completion: nil)
            }
            capture.detach()
        }
    }

    func handleMemoryWarning(ownerID: Int) {
        guard ownership.evictForMemoryWarning(by: ownerID) else { return }
        let evicted = sharedCapture
        sharedCapture = nil
        evicted?.tearDown()
    }

    func ownerDidDeinit(_ ownerID: Int) {
        guard ownership.ownerDidDeinit(ownerID) else { return }
        if let capture = sharedCapture {
            if capture.isCapturing {
                capture.stopCapture(discardPendingBuffer: true, completion: nil)
            }
            capture.detach()
        }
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
        created.onCapability = { capability in
            KeyboardCaptureAvailability().record(capability)
        }
        created.onProcessTerminated = { [weak self, weak created] in
            guard let self, let created, self.sharedCapture === created else { return }
            _ = self.ownership.dropTerminated(by: nil)
            self.sharedCapture = nil
        }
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

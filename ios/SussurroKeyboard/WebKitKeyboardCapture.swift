import Accelerate
import Foundation
import SussurroCore
import WebKit

@MainActor
protocol KeyboardCaptureTransport: AnyObject {
    var isAvailable: Bool { get }
    func startCapture(
        onSamples: @escaping ([Float]) -> Void,
        onFailure: @escaping (String) -> Void
    )
    func stopCapture()
}

/// Kill-switchable `WKWebView` `getUserMedia` transport for in-keyboard microphone capture.
/// Opens the microphone strictly on user commit and closes tracks immediately on stop.
@MainActor
final class WebKitKeyboardCapture: NSObject, KeyboardCaptureTransport, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private static let handlerName = "sussurroAudio"
    private let webView: WKWebView
    private var isPageLoaded = false
    private var pendingStart = false
    private var isCapturing = false
    private var onSamples: (([Float]) -> Void)?
    private var onFailure: ((String) -> Void)?
    var isKilledBySwitch = false

    var isAvailable: Bool {
        !isKilledBySwitch
    }

    override init() {
        let controller = WKUserContentController()
        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        super.init()
        controller.add(self, name: Self.handlerName)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.loadHTMLString(Self.captureHTML, baseURL: URL(string: "https://localhost"))
    }

    func startCapture(
        onSamples: @escaping ([Float]) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        guard isAvailable else {
            onFailure("In-keyboard capture disabled.")
            return
        }
        self.onSamples = onSamples
        self.onFailure = onFailure
        if isPageLoaded {
            isCapturing = true
            webView.evaluateJavaScript("window.sussurroStart();", completionHandler: nil)
        } else {
            pendingStart = true
        }
    }

    func stopCapture() {
        pendingStart = false
        guard isCapturing else { return }
        isCapturing = false
        webView.evaluateJavaScript("window.sussurroStop();", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isPageLoaded = true
        if pendingStart {
            pendingStart = false
            isCapturing = true
            webView.evaluateJavaScript("window.sussurroStart();", completionHandler: nil)
        }
    }

    func webView(
        _ webView: WKWebView,
        decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo,
        type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        type == .microphone ? .grant : .deny
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.handlerName, let body = message.body as? [String: Any] else { return }
        if let err = body["error"] as? String {
            isCapturing = false
            onFailure?(err)
            return
        }
        if let base64 = body["pcm16"] as? String, let data = Data(base64Encoded: base64) {
            let count = data.count / MemoryLayout<Int16>.size
            var floats = [Float](repeating: 0, count: count)
            data.withUnsafeBytes { raw in
                let ptr = raw.bindMemory(to: Int16.self)
                for i in 0..<count {
                    floats[i] = Float(ptr[i]) / 32_768.0
                }
            }
            onSamples?(floats)
        }
    }

    private static let captureHTML = """
    <!doctype html><html><body><script>
    let ctx = null, stream = null, proc = null, src = null;
    function post(obj) { window.webkit.messageHandlers.sussurroAudio.postMessage(obj); }
    window.sussurroStart = async function() {
      try {
        if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
          post({ error: "getUserMedia unavailable" }); return;
        }
        stream = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1, sampleRate: 16000 } });
        ctx = new AudioContext({ sampleRate: 16000 });
        src = ctx.createMediaStreamSource(stream);
        proc = ctx.createScriptProcessor(4096, 1, 1);
        proc.onaudioprocess = (ev) => {
          const input = ev.inputBuffer.getChannelData(0);
          const buf = new ArrayBuffer(input.length * 2);
          const view = new DataView(buf);
          for (let i = 0; i < input.length; i++) {
            const s = Math.max(-1, Math.min(1, input[i]));
            view.setInt16(i * 2, s < 0 ? s * 0x8000 : s * 0x7FFF, true);
          }
          let bin = ''; const bytes = new Uint8Array(buf);
          for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
          post({ pcm16: btoa(bin) });
        };
        src.connect(proc); proc.connect(ctx.destination);
      } catch (e) { post({ error: String(e) }); }
    };
    window.sussurroStop = async function() {
      try {
        if (proc) proc.disconnect();
        if (src) src.disconnect();
        if (stream) stream.getTracks().forEach(t => t.stop());
        if (ctx) await ctx.close();
      } catch (_) {}
      proc = null; src = null; stream = null; ctx = null;
    };
    </script></body></html>
    """
}

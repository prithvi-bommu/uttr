import Foundation
import UIKit
import WebKit

enum MicEvent: Equatable {
    case started
    /// 16-bit mono PCM at `CapturedAudio.liveSampleRate`.
    case audio(Data)
    /// The microphone stopped without being asked: a call, Siri, or iOS.
    case ended
    case failed(MicFailure)
}

enum MicFailure: Equatable {
    case notAllowed
    case other(String)
}

@MainActor
protocol MicCapturing: AnyObject {
    var onEvent: (MicEvent) -> Void { get set }
    func start()
    func stop()
}

/// Records through a hidden web view (`getUserMedia`), because iOS refuses a
/// keyboard extension's own AVAudioEngine. The web view must be in the
/// keyboard's view hierarchy.
@MainActor
final class WebMicCapture: NSObject, MicCapturing, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
    let webView: WKWebView
    var onEvent: (MicEvent) -> Void = { _ in }

    private let html: String
    private var heartbeat: Timer?
    private var isLoaded = false
    /// Numbers each recording so a late message from an old one is ignored.
    private var run = 0
    private var isRunning = false

    /// `sourceOverride` replaces the microphone with JavaScript that returns a
    /// promise of a MediaStream. Tests only.
    init(sourceOverride: String? = nil) {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        // Voice processing on: without it speech arrives far too quiet.
        html = Self.page.replacingOccurrences(of: "__SOURCE__", with: sourceOverride ?? """
        navigator.mediaDevices.getUserMedia({audio: {
          channelCount: 1, echoCancellation: true, autoGainControl: true, noiseSuppression: true}})
        """)
        super.init()
        config.userContentController.add(WeakMessageHandler(self), name: "mic")
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.alpha = 0.01
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        load()
    }

    func start() {
        run += 1
        isRunning = true
        if isLoaded { startPage() }
        heartbeat?.invalidate()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate("beat()") }
        }
    }

    func stop() {
        isRunning = false
        stopHeartbeat()
        evaluate("stop()")
    }

    /// Stops the pings but not the page, as a frozen keyboard would.
    func stopHeartbeat() {
        heartbeat?.invalidate()
        heartbeat = nil
    }

    // MARK: - Private

    private func load() {
        isLoaded = false
        // getUserMedia needs a secure origin. `.invalid` never resolves, and
        // nothing is fetched from it.
        webView.loadHTMLString(html, baseURL: URL(string: "https://uttr.invalid/"))
    }

    private func startPage() { evaluate("start(\(run))") }

    private func evaluate(_ script: String) { webView.evaluateJavaScript(script + "; 0") }

    private func endUnexpectedly(_ event: MicEvent) {
        guard isRunning else { return }
        isRunning = false
        stopHeartbeat()
        onEvent(event)
    }

    // MARK: - WebKit

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String,
              isRunning, body["run"] as? Int == run else { return }
        switch type {
        case "started":
            onEvent(.started)
        case "audio":
            if let text = body["data"] as? String, let data = Data(base64Encoded: text) { onEvent(.audio(data)) }
        case "ended":
            endUnexpectedly(.ended)
        default:
            let name = body["name"] as? String ?? "unknown"
            endUnexpectedly(.failed(name == "NotAllowedError" ? .notAllowed : .other(name)))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        isLoaded = true
        if isRunning { startPage() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        load()
        endUnexpectedly(.ended)
    }

    func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    private static let page = """
    <!doctype html><script>
    let ctx, stream, node, watchdog, lastBeat = 0, current = 0;
    function beat() { lastBeat = Date.now(); }
    async function start(run) {
      stop();
      current = run;
      const post = m => webkit.messageHandlers.mic.postMessage({...m, run});
      const end = () => { if (current === run) { stop(); post({type: 'ended'}); } };
      try {
        beat();
        if (navigator.audioSession) navigator.audioSession.type = 'play-and-record';
        const opened = await __SOURCE__;
        // A stop that arrived while the microphone was opening must win.
        if (run !== current) { opened.getTracks().forEach(t => t.stop()); return; }
        stream = opened;
        ctx = new AudioContext({sampleRate: 24000});
        await ctx.resume();
        if (run !== current) return;
        node = ctx.createScriptProcessor(1024, 1, 1);
        node.onaudioprocess = e => {
          const f = e.inputBuffer.getChannelData(0), pcm = new Int16Array(f.length);
          for (let i = 0; i < f.length; i++) pcm[i] = Math.max(-1, Math.min(1, f[i])) * 32767;
          post({type: 'audio', data: btoa(String.fromCharCode(...new Uint8Array(pcm.buffer)))});
        };
        ctx.createMediaStreamSource(stream).connect(node);
        node.connect(ctx.destination);
        stream.getTracks().forEach(t => t.onended = end);
        // If the keyboard goes quiet for 3 s, let go of the microphone.
        watchdog = setInterval(() => { if (Date.now() - lastBeat > 3000) end(); }, 500);
        post({type: 'started'});
      } catch (e) {
        if (run === current) { stop(); post({type: 'failed', name: e.name}); }
      }
    }
    function stop() {
      current = 0;
      clearInterval(watchdog);
      if (node) { node.onaudioprocess = null; node.disconnect(); node = null; }
      if (stream) { stream.getTracks().forEach(t => { t.onended = null; t.stop(); }); stream = null; }
      if (ctx) { ctx.close(); ctx = null; }
    }
    window.addEventListener('pagehide', stop);
    </script>
    """
}

/// The web view keeps its message handlers forever; this breaks the cycle.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

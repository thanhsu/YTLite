import UIKit
import WebKit

final class PlayerViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private var webView: WKWebView!
    private let homeURL = URL(string: "https://m.youtube.com")!

    /// Latest play state reported by the page.
    private var isPlaying = false
    /// Snapshot taken when the app starts going to the background (before WebKit pauses the video).
    private var wasPlayingBeforeBackground = false
    private var inBackground = false

    // Pretend the page is always visible so YouTube doesn't pause itself, and report play/pause to native.
    private static let keepAliveJS = """
    (function () {
      try {
        var P = Document.prototype;
        Object.defineProperty(P, 'hidden', { get: function () { return false; }, configurable: true });
        Object.defineProperty(P, 'webkitHidden', { get: function () { return false; }, configurable: true });
        Object.defineProperty(P, 'visibilityState', { get: function () { return 'visible'; }, configurable: true });
        Object.defineProperty(P, 'webkitVisibilityState', { get: function () { return 'visible'; }, configurable: true });
      } catch (e) {}
      var block = function (e) { e.stopImmediatePropagation(); };
      ['visibilitychange', 'webkitvisibilitychange'].forEach(function (t) {
        document.addEventListener(t, block, true);
        window.addEventListener(t, block, true);
      });
      window.addEventListener('pagehide', block, true);
      window.addEventListener('blur', function (e) { if (e.target === window) e.stopImmediatePropagation(); }, true);

      function report() {
        var v = document.querySelector('video');
        var playing = !!(v && !v.paused && !v.ended);
        try { window.webkit.messageHandlers.ytl.postMessage(playing); } catch (e) {}
      }
      ['play', 'playing', 'pause', 'ended', 'emptied'].forEach(function (t) {
        document.addEventListener(t, report, true);
      });
    })();
    """

    private static let resumeJS = """
    (function () {
      var v = document.querySelector('video');
      if (v && v.paused && !v.ended) { var p = v.play(); if (p && p.catch) p.catch(function () {}); }
    })(); true;
    """

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default() // keeps YouTube login between launches
        config.userContentController.addUserScript(
            WKUserScript(source: Self.keepAliveJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        config.userContentController.add(self, name: "ytl")

        webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        view.addSubview(webView)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        let refresh = UIRefreshControl()
        refresh.tintColor = .white
        refresh.addTarget(self, action: #selector(pullToRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(willResignActive),
                       name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(didEnterBackground),
                       name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(didBecomeActive),
                       name: UIApplication.didBecomeActiveNotification, object: nil)

        // Load only after the ad-block rules are compiled (fast; cached after first launch).
        AdBlock.install(on: config.userContentController) { [weak self] in
            guard let self = self else { return }
            self.webView.load(URLRequest(url: self.homeURL))
        }
    }

    // MARK: - Background playback

    @objc private func willResignActive() {
        wasPlayingBeforeBackground = isPlaying
    }

    @objc private func didEnterBackground() {
        inBackground = true
        guard wasPlayingBeforeBackground else { return }
        // WebKit pauses media when the app is backgrounded; nudge it to continue a few times.
        for delay in [0.1, 0.5, 1.0, 2.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, self.inBackground, self.wasPlayingBeforeBackground else { return }
                self.webView.evaluateJavaScript(Self.resumeJS, completionHandler: nil)
            }
        }
    }

    @objc private func didBecomeActive() {
        inBackground = false
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "ytl", let playing = message.body as? Bool else { return }
        isPlaying = playing
    }

    // MARK: - Navigation

    @objc private func pullToRefresh(_ sender: UIRefreshControl) {
        if webView.url == nil { webView.load(URLRequest(url: homeURL)) } else { webView.reload() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { sender.endRefreshing() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Block youtube:// / intent:// app-redirects; stay inside the web view.
        if let scheme = navigationAction.request.url?.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data"].contains(scheme) {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // target="_blank" links: open in the same web view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

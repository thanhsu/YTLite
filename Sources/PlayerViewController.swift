import UIKit
import WebKit
import AVFoundation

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

      function report(e) {
        var v = document.querySelector('video');
        var playing = !!(v && !v.paused && !v.ended);
        try { window.webkit.messageHandlers.ytl.postMessage({ playing: playing, ev: e ? e.type : '' }); } catch (err) {}
      }
      ['play', 'playing', 'pause', 'ended', 'emptied'].forEach(function (t) {
        document.addEventListener(t, report, true);
      });

      // "Video paused. Continue watching?" — keep YouTube's last-activity stamp fresh,
      // and if the dialog still appears, press "Yes" and resume.
      setInterval(function () { window._lact = Date.now(); }, 5000);
      var DIALOGS = 'ytm-dialog, ytm-confirm-dialog-renderer, yt-confirm-dialog-renderer, tp-yt-paper-dialog, ' +
                    'ytm-popup-container, .dialog-container, [role="dialog"], [role="alertdialog"]';
      var DIALOG_TEXT = /paused|continue watching|tạm dừng|tiếp tục xem/i;
      var YES = /^(yes|có|continue|tiếp tục|tiếp tục xem)$/i;
      window.__ytlDismiss = function () {
        var ds = document.querySelectorAll(DIALOGS);
        for (var i = 0; i < ds.length; i++) {
          var d = ds[i];
          if (!DIALOG_TEXT.test(d.innerText || d.textContent || '')) continue;
          var btns = d.querySelectorAll('button, [role="button"], a');
          for (var j = 0; j < btns.length; j++) {
            var t = (btns[j].innerText || btns[j].textContent || '').trim();
            if (YES.test(t)) {
              btns[j].click();
              window._lact = Date.now();
              setTimeout(function () {
                var v = document.querySelector('video');
                if (v && v.paused && !v.ended) { var p = v.play(); if (p && p.catch) p.catch(function () {}); }
              }, 300);
              return true;
            }
          }
        }
        return false;
      };
      setInterval(window.__ytlDismiss, 1000);
      document.addEventListener('pause', function () {
        setTimeout(window.__ytlDismiss, 200);
        setTimeout(window.__ytlDismiss, 800);
      }, true);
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
        guard message.name == "ytl", let body = message.body as? [String: Any] else { return }
        isPlaying = body["playing"] as? Bool ?? false
        let event = body["ev"] as? String ?? ""
        if isPlaying {
            stopAutoplayWindow()
        } else if event == "ended" {
            startAutoplayWindow()
        } else if event == "pause" && inBackground {
            handleBackgroundPause()
        }
    }

    // A pause while backgrounded may be the "Continue watching?" dialog. iOS suspends the app soon after
    // audio stops, so grab a few seconds of runtime and let the page dismiss the dialog if it's there.
    // (A normal pause from Control Center has no dialog, so nothing is clicked.)
    private func handleBackgroundPause() {
        var task: UIBackgroundTaskIdentifier = .invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "ytl-dismiss") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        for delay in [0.5, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.webView.evaluateJavaScript("window.__ytlDismiss && window.__ytlDismiss();", completionHandler: nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
            if task != .invalid { UIApplication.shared.endBackgroundTask(task); task = .invalid }
        }
    }

    // MARK: - Auto-continue to the next video

    // When a video ends, keep the app alive briefly (iOS suspends a backgrounded app once audio stops),
    // let YouTube load the next video and make sure it actually starts playing.
    private var autoplayTimer: Timer?
    private var autoplayStarted = Date.distantPast
    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    private static let autoplayJS = """
    (function () {
      var v = document.querySelector('video');
      if (!v) return 'none';
      if (v.paused && !v.ended) { var p = v.play(); if (p && p.catch) p.catch(function () {}); return 'play'; }
      return v.ended ? 'ended' : 'playing';
    })();
    """

    private static let nextJS = """
    (function () {
      var sel = ['.ytp-next-button', 'button.player-control-next', '.player-controls-next button',
                 'button[aria-label*="Next"]', 'button[aria-label*="next"]', 'button[aria-label*="tiếp theo"]',
                 'button[aria-label*="Tiếp theo"]'];
      for (var i = 0; i < sel.length; i++) {
        var b = document.querySelector(sel[i]);
        if (b && !b.disabled) { b.click(); return true; }
      }
      return false;
    })();
    """

    private func startAutoplayWindow() {
        stopAutoplayWindow()
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "ytl-next") { [weak self] in
            self?.stopAutoplayWindow()
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        autoplayStarted = Date()
        var triedNext = false
        autoplayTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let elapsed = Date().timeIntervalSince(self.autoplayStarted)
            if self.isPlaying || elapsed > 25 { self.stopAutoplayWindow(); return }
            self.webView.evaluateJavaScript(Self.autoplayJS) { result, _ in
                // YouTube didn't move on by itself (e.g. autoplay toggle off) → press "next".
                if (result as? String) == "ended", elapsed > 4, !triedNext {
                    triedNext = true
                    self.webView.evaluateJavaScript(Self.nextJS, completionHandler: nil)
                }
            }
        }
    }

    private func stopAutoplayWindow() {
        autoplayTimer?.invalidate()
        autoplayTimer = nil
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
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

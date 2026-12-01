import WebKit

enum AdBlock {
    /// Network-level blocking (WebKit content rules). WebKit regex has no "|", so one rule per pattern.
    static let contentRules = """
    [
      {"trigger":{"url-filter":"^[^:]+://+([^:/]+\\\\.)?doubleclick\\\\.net[:/]"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^[^:]+://+([^:/]+\\\\.)?googlesyndication\\\\.com[:/]"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^[^:]+://+([^:/]+\\\\.)?googleadservices\\\\.com[:/]"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^[^:]+://+([^:/]+\\\\.)?google-analytics\\\\.com[:/]"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"youtube\\\\.com/pagead/"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"youtube\\\\.com/ptracking"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"youtube\\\\.com/api/stats/ads"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"youtube\\\\.com/get_midroll_info"},"action":{"type":"block"}}
    ]
    """

    static func install(on controller: WKUserContentController, completion: @escaping () -> Void) {
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        guard let store = WKContentRuleListStore.default() else { completion(); return }
        store.compileContentRuleList(forIdentifier: "ytlite-ads", encodedContentRuleList: contentRules) { list, _ in
            DispatchQueue.main.async {
                if let list = list { controller.add(list) }
                completion()
            }
        }
    }

    /// 1) Strip ad data from YouTube's JSON  2) auto-skip any video ad that still plays  3) hide ad elements.
    static let script = """
    (function () {
      if (window.__ytlAdBlock) return; window.__ytlAdBlock = true;

      // ---- 1. prune ad payloads ----
      var KEYS = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams'];
      function prune(o, depth) {
        depth = depth || 0;
        if (!o || typeof o !== 'object' || depth > 4) return o;
        try {
          if (Array.isArray(o)) { for (var i = 0; i < o.length; i++) prune(o[i], depth + 1); return o; }
          for (var k = 0; k < KEYS.length; k++) { if (KEYS[k] in o) delete o[KEYS[k]]; }
          if (o.playerResponse) prune(o.playerResponse, depth + 1);
          if (o.response) prune(o.response, depth + 1);
        } catch (e) {}
        return o;
      }
      var origParse = JSON.parse;
      JSON.parse = function () { return prune(origParse.apply(this, arguments)); };
      if (window.Response && Response.prototype.json) {
        var origJson = Response.prototype.json;
        Response.prototype.json = function () { return origJson.apply(this, arguments).then(function (r) { return prune(r); }); };
      }
      ['ytInitialPlayerResponse', 'playerResponse'].forEach(function (name) {
        var val;
        try {
          Object.defineProperty(window, name, {
            configurable: true,
            get: function () { return val; },
            set: function (v) { val = prune(v); }
          });
        } catch (e) {}
      });

      // ---- 2. auto-skip video ads ----
      var inAd = false, mutedBefore = false;
      var SKIP = '.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, ' +
                 '.ytp-ad-skip-button-slot button, [class*="skip-ad"] button, button[class*="skip-ad"], ' +
                 '.ytp-ad-overlay-close-button';
      setInterval(function () {
        var player = document.querySelector('.html5-video-player');
        var v = document.querySelector('video');
        var ad = !!(player && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting')));
        if (ad && v) {
          if (!inAd) { inAd = true; mutedBefore = v.muted; }
          v.muted = true;
          if (isFinite(v.duration) && v.duration > 0 && v.currentTime < v.duration - 0.1) {
            try { v.currentTime = v.duration; } catch (e) {}
          }
          var btn = document.querySelector(SKIP);
          if (btn) btn.click();
        } else if (inAd) {
          inAd = false;
          if (v) v.muted = mutedBefore;
        }
      }, 250);

      // ---- 3. hide ad elements ----
      var css = [
        'ytm-promoted-sparkles-web-renderer', 'ytm-promoted-video-renderer', 'ytm-promoted-sparkles-text-search-renderer',
        'ytm-companion-ad-renderer', 'ytm-ad-slot-renderer', 'ad-slot-renderer', 'ytm-display-ad-renderer',
        'ytm-banner-promo-renderer', 'ytm-statement-banner-renderer', 'ytm-mealbar-promo-renderer',
        'ytm-paid-content-overlay-renderer', 'ytm-companion-slot', 'ytm-in-feed-ad-layout-renderer',
        '.ytp-ad-overlay-container', '.ytp-ad-text-overlay', '.ytp-ad-image-overlay', '#player-ads', '.ad-container',
        'ytm-rich-item-renderer:has(ytm-ad-slot-renderer)', 'ytm-rich-item-renderer:has(ad-slot-renderer)',
        'ytm-item-section-renderer:has(ytm-ad-slot-renderer)'
      ];
      function addStyle() {
        var root = document.head || document.documentElement;
        if (!root) { setTimeout(addStyle, 10); return; }
        // Add rules one by one so an unsupported selector (e.g. :has on older iOS) doesn't drop the rest.
        var s = document.createElement('style');
        root.appendChild(s);
        css.forEach(function (sel) {
          try { s.sheet.insertRule(sel + '{display:none !important}', s.sheet.cssRules.length); } catch (e) {}
        });
      }
      addStyle();
    })();
    """
}

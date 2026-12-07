import Foundation
import UIKit
import WebKit

enum ScrapeError: LocalizedError, Equatable {
    case badURL
    case blocked
    case http(Int)
    case noContent
    case noChapters

    var errorDescription: String? {
        switch self {
        case .badURL: return "That doesn't look like a valid link."
        case .blocked: return "The site's bot protection blocked the request. Finish the check when the browser window appears, then try again."
        case .http(let code): return "The site returned an error (\(code))."
        case .noContent: return "Couldn't find any chapter text on that page."
        case .noChapters: return "Couldn't find a chapter list on that page."
        }
    }
}

struct LoadedPage {
    let html: String
    let url: URL
    let usedWebView: Bool
}

/// Remembers which sites refuse plain requests, so we go straight to the browser view for them.
enum HostPolicy {
    private static let webViewKey = "webviewHosts"
    private static let renderKey = "renderHosts.v2"

    static func needsWebView(_ host: String) -> Bool { has(host, webViewKey) }
    static func markNeedsWebView(_ host: String) { add(host, webViewKey) }
    static func clearNeedsWebView(_ host: String) {
        let hosts = (UserDefaults.standard.stringArray(forKey: webViewKey) ?? []).filter { $0 != host }
        UserDefaults.standard.set(hosts, forKey: webViewKey)
    }

    /// Sites that hide junk in the page source, so chapters must be read from the rendered page.
    static func needsRendering(_ host: String) -> Bool { has(host, renderKey) }
    static func markNeedsRendering(_ host: String) { add(host, renderKey) }

    private static func has(_ host: String, _ key: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(host)
    }

    private static func add(_ host: String, _ key: String) {
        var hosts = UserDefaults.standard.stringArray(forKey: key) ?? []
        guard !hosts.contains(host) else { return }
        hosts.append(host)
        UserDefaults.standard.set(hosts, forKey: key)
    }
}

/// Remembers which refused sites have already been retried with a plain request in this app launch.
private enum ProbeState {
    private static let lock = NSLock()
    private static var hosts = Set<String>()

    static func shouldProbe(_ host: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return hosts.insert(host).inserted
    }
}

enum PageLoader {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// Loads a page. Tries a plain request first (fast) unless the site is known to need a
    /// browser view. `expand` renders the page in a browser view and expands "show all" lists.
    static func load(_ url: URL,
                     forceWebView: Bool = false,
                     expand: Bool = false,
                     markHidden: Bool = false) async throws -> LoadedPage {
        let host = (url.host ?? "").lowercased()

        // Plain requests are far faster. A site that refused them earlier is retried once per app launch,
        // since passing its check in the browser view usually makes plain requests work again.
        let flagged = HostPolicy.needsWebView(host)
        if !forceWebView && !expand && (!flagged || ProbeState.shouldProbe(host)) {
            do {
                let page = try await loadWithURLSession(url)
                if !looksBlocked(page.html) {
                    if flagged { HostPolicy.clearNeedsWebView(host) }
                    return page
                }
                HostPolicy.markNeedsWebView(host)
            } catch ScrapeError.blocked {
                HostPolicy.markNeedsWebView(host)
            }
        }

        do {
            return try await WebViewLoader.load(url, expand: expand, markHidden: markHidden)
        } catch ScrapeError.blocked {
            // Let the person pass the check in a visible browser window, then try once more.
            let shown = await BrowserGate.shared.requestVerification(for: url)
            guard shown else { throw ScrapeError.blocked }
            return try await WebViewLoader.load(url, expand: expand, markHidden: markHidden)
        }
    }

    static func loadWithURLSession(_ url: URL) async throws -> LoadedPage {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("ar,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ScrapeError.blocked }
        if [403, 429, 503].contains(http.statusCode) { throw ScrapeError.blocked }
        guard (200..<300).contains(http.statusCode) else { throw ScrapeError.http(http.statusCode) }
        let html = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        return LoadedPage(html: html, url: http.url ?? url, usedWebView: false)
    }

    static func looksBlocked(_ html: String) -> Bool {
        if html.count < 500 { return true }
        let lower = html.lowercased()
        let markers = [
            "just a moment...",
            "cf-browser-verification",
            "checking your browser",
            "enable javascript and cookies to continue",
            "attention required! | cloudflare",
            "cf-challenge"
        ]
        return markers.contains { lower.contains($0) }
    }
}

/// A tiny FIFO lock so only one hidden browser page loads at a time.
@MainActor
final class AsyncLock {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !locked {
            locked = true
            return
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            waiters.append(c)
        }
    }

    func release() {
        if waiters.isEmpty {
            locked = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

/// Loads a page in an off-screen WKWebView and returns the rendered HTML.
@MainActor
enum WebViewLoader {
    private static let lock = AsyncLock()

    static func load(_ url: URL,
                     expand: Bool = false,
                     markHidden: Bool = false,
                     timeout: TimeInterval = 45) async throws -> LoadedPage {
        await lock.acquire()
        defer { lock.release() }

        let page = try await Loader().run(url, expand: expand, markHidden: markHidden, timeout: timeout)

        // Share the site's cookies (such as a passed bot check) with plain requests.
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        for cookie in cookies { HTTPCookieStorage.shared.setCookie(cookie) }
        return page
    }

    /// One step of the sweep: click "load more" style controls that are on screen, open collapsed
    /// sections, scroll inner lists to their end, then scroll the page to __Y__.
    /// Returns "pageHeight:linkCount".
    private static let sweepScript = #"""
    (function (y) {
      // Remember every link seen so far: lazy lists may drop earlier sections as you scroll on.
      var store = window.__nvLinks = window.__nvLinks || {};
      document.querySelectorAll('a[href]').forEach(function (a) {
        var t = (a.textContent || '').replace(/\s+/g, ' ').trim();
        var list = store[a.href] = store[a.href] || [];
        if (t && list.length < 3 && list.indexOf(t) < 0) list.push(t);
      });
      var more =/(show more|load more|more chapters|view all|see all|show all|all chapters|عرض المزيد|تحميل المزيد|المزيد|عرض الكل|كل الفصول|جميع الفصول)/i;
      var tab = /^\s*(chapters|chapter list|الفصول|قائمة الفصول|عرض قائمة الفصول)\s*$/i;
      function visible(el) {
        var r = el.getBoundingClientRect();
        return r.width > 0 && r.height > 0 && r.bottom > -200 && r.top < window.innerHeight + 200;
      }
      function inPage(el) {
        var href = el.getAttribute('href');
        return !href || href.charAt(0) === '#' || href.indexOf('javascript') === 0;
      }
      document.querySelectorAll('details').forEach(function (d) { d.open = true; });
      document.querySelectorAll('button, a, div, span, li').forEach(function (el) {
        if (el.children.length > 2 || !inPage(el) || !visible(el)) return;
        var t = (el.innerText || '').trim();
        if (t.length === 0 || t.length > 30) return;
        if (more.test(t) || tab.test(t)) { try { el.click(); } catch (e) {} }
      });
      document.querySelectorAll('[aria-expanded="false"]').forEach(function (el) {
        if (el.closest('[class*="volume"], [class*="chapter"]') && visible(el)) {
          try { el.click(); } catch (e) {}
        }
      });
      document.querySelectorAll('*').forEach(function (el) {
        if (el.scrollHeight > el.clientHeight + 50) {
          var o = window.getComputedStyle(el).overflowY;
          if (o === 'auto' || o === 'scroll') el.scrollTop = el.scrollHeight;
        }
      });
      window.scrollTo(0, y);
      return document.documentElement.scrollHeight + ':' + document.links.length;
    })(__Y__)
    """#

    /// Tags every element the browser doesn't actually show, so hidden anti-scraping text can be dropped.
    private static let hiddenScript = #"""
    (function () {
      function clear(c) { return c === 'transparent' || /rgba\(\s*\d+,\s*\d+,\s*\d+,\s*0\s*\)/.test(c); }
      var els = document.body ? document.body.querySelectorAll('*') : [];
      for (var i = 0; i < els.length; i++) {
        var el = els[i];
        var tag = el.tagName;
        if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'NOSCRIPT' || tag === 'BR') continue;
        var cs = window.getComputedStyle(el);
        var hide = cs.display === 'none' || cs.visibility === 'hidden' || cs.visibility === 'collapse'
          || parseFloat(cs.opacity) === 0 || parseFloat(cs.fontSize) === 0 || clear(cs.color)
          || parseFloat(cs.textIndent) <= -999;
        if (!hide && (cs.position === 'absolute' || cs.position === 'fixed')) {
          var r = el.getBoundingClientRect();
          if (r.right <= 0 || r.bottom <= 0 || r.left > window.innerWidth + 1000) hide = true;
        }
        if (hide) el.setAttribute('data-nv-hidden', '1');
      }
      return 'ok';
    })()
    """#

    private static let probeScript = "document.body ? (document.body.innerText.length + ':' + document.links.length) : '0'"

    @MainActor
    private final class Loader: NSObject, WKNavigationDelegate {
        private var webView: WKWebView?
        private var continuation: CheckedContinuation<Void, Error>?

        func run(_ url: URL, expand: Bool, markHidden: Bool, timeout: TimeInterval) async throws -> LoadedPage {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
            view.customUserAgent = PageLoader.userAgent
            view.navigationDelegate = self
            view.alpha = 0.01
            view.isUserInteractionEnabled = false
            webView = view

            // Attached to a window (invisibly) so timers and scripts keep running.
            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let window = scene.windows.first {
                window.addSubview(view)
            }
            defer { cleanup() }

            try await navigate(url)

            // 1. Wait out any bot check that clears by itself.
            let deadline = Date().addingTimeInterval(timeout)
            while true {
                try await Task.sleep(nanoseconds: 1_000_000_000)
                let html = try await currentHTML()
                if !PageLoader.looksBlocked(html) { break }
                if Date() > deadline { throw ScrapeError.blocked }
            }

            // 2. Let scripts finish building the page (and expand "show all" lists).
            try await settle(expand: expand)
            if markHidden {
                _ = try? await view.evaluateJavaScript(WebViewLoader.hiddenScript)
            }

            var html = try await currentHTML()
            if expand { html += await collectedLinksHTML() }
            return LoadedPage(html: html, url: view.url ?? url, usedWebView: true)
        }

        /// Scrolls down the page in steps smaller than the screen, so lazy loaders fire for every
        /// section, and keeps going until the number of links stops growing at the bottom.
        private func sweep() async throws {
            guard let webView else { return }
            let screen = 844.0
            var y = 0.0
            var lastLinks = -1
            var stable = 0
            let deadline = Date().addingTimeInterval(90)

            while Date() < deadline {
                let script = WebViewLoader.sweepScript.replacingOccurrences(of: "__Y__", with: String(Int(y)))
                let value = try? await webView.evaluateJavaScript(script)
                try await Task.sleep(nanoseconds: 400_000_000)

                let parts = ((value as? String) ?? "0:0").split(separator: ":")
                let height = Double(parts.first ?? "0") ?? 0
                let links = Int(parts.last ?? "0") ?? 0
                let atBottom = y + screen + 60 >= height

                if atBottom {
                    stable = (links == lastLinks) ? stable + 1 : 0
                    if stable >= 6 { break }
                    y = max(height - screen, 0)   // stay at the bottom so end-of-list loaders keep firing
                } else {
                    stable = 0
                    y += 600
                }
                lastLinks = links
            }

            // One last pass at the bottom so links that just loaded are remembered too.
            let last = WebViewLoader.sweepScript.replacingOccurrences(of: "__Y__", with: String(Int(y)))
            _ = try? await webView.evaluateJavaScript(last)
        }

        /// Every link the sweep saw, as HTML anchors to append to the page before parsing.
        private func collectedLinksHTML() async -> String {
            guard let webView,
                  let value = try? await webView.evaluateJavaScript("JSON.stringify(window.__nvLinks || {})"),
                  let json = value as? String,
                  let data = json.data(using: .utf8),
                  let links = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] else { return "" }

            let host = webView.url?.host?.lowercased()
            func escape(_ s: String) -> String {
                s.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;")
                    .replacingOccurrences(of: "\"", with: "&quot;")
            }
            var html = "<div id=\"nv-collected\">"
            for (href, texts) in links {
                guard let u = URL(string: href), u.host?.lowercased() == host else { continue }
                if texts.isEmpty {
                    html += "<a href=\"\(escape(href))\"></a>"
                } else {
                    for t in texts { html += "<a href=\"\(escape(href))\">\(escape(t))</a>" }
                }
            }
            return html + "</div>"
        }

        private func settle(expand: Bool) async throws {
            guard let webView else { return }
            if expand { try await sweep() }
            var lastProbe = ""
            var stable = 0
            let needed = expand ? 2 : 1
            for _ in 0..<(expand ? 6 : 8) {
                try await Task.sleep(nanoseconds: 600_000_000)
                let value = try? await webView.evaluateJavaScript(WebViewLoader.probeScript)
                let probe = (value as? String) ?? "0"
                if probe == lastProbe {
                    stable += 1
                } else {
                    stable = 0
                    lastProbe = probe
                }
                if stable >= needed { break }
            }
        }

        private func navigate(_ url: URL) async throws {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                self.continuation = c
                self.webView?.load(URLRequest(url: url))
            }
        }

        private func currentHTML() async throws -> String {
            guard let webView else { throw ScrapeError.blocked }
            let result = try await webView.evaluateJavaScript("document.documentElement.outerHTML")
            return (result as? String) ?? ""
        }

        private func cleanup() {
            webView?.stopLoading()
            webView?.removeFromSuperview()
            webView = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            continuation?.resume()
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            continuation?.resume(throwing: error)
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }
}

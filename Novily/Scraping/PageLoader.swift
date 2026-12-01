import Foundation
import UIKit
import WebKit

enum ScrapeError: LocalizedError {
    case badURL
    case blocked
    case noContent
    case noChapters

    var errorDescription: String? {
        switch self {
        case .badURL: return "That doesn't look like a valid link."
        case .blocked: return "The site blocked the request (bot protection). Try again in a moment."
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

enum PageLoader {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// Loads a page. Tries a plain request first (fast); falls back to a hidden
    /// browser view when the site blocks plain requests or needs JavaScript.
    static func load(_ url: URL, forceWebView: Bool = false) async throws -> LoadedPage {
        if !forceWebView {
            if let page = try? await loadWithURLSession(url), !looksBlocked(page.html) {
                return page
            }
        }
        return try await WebViewLoader.load(url)
    }

    static func loadWithURLSession(_ url: URL) async throws -> LoadedPage {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("ar,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ScrapeError.blocked
        }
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
            "attention required! | cloudflare"
        ]
        return markers.contains { lower.contains($0) }
    }
}

/// Loads a page in an off-screen WKWebView and returns the rendered HTML.
@MainActor
enum WebViewLoader {
    static func load(_ url: URL, timeout: TimeInterval = 40) async throws -> LoadedPage {
        let loader = Loader()
        return try await loader.run(url, timeout: timeout)
    }

    @MainActor
    private final class Loader: NSObject, WKNavigationDelegate {
        private var webView: WKWebView?
        private var continuation: CheckedContinuation<Void, Error>?

        func run(_ url: URL, timeout: TimeInterval) async throws -> LoadedPage {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
            view.customUserAgent = PageLoader.userAgent
            view.navigationDelegate = self
            view.alpha = 0.01
            view.isUserInteractionEnabled = false
            webView = view

            // Attached to the key window (invisibly) so timers and scripts keep running.
            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let window = scene.windows.first {
                window.addSubview(view)
            }
            defer { cleanup() }

            try await navigate(url)

            let deadline = Date().addingTimeInterval(timeout)
            while true {
                try await Task.sleep(nanoseconds: 1_500_000_000)
                let html = try await currentHTML()
                if !PageLoader.looksBlocked(html) {
                    return LoadedPage(html: html, url: view.url ?? url, usedWebView: true)
                }
                if Date() > deadline { throw ScrapeError.blocked }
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

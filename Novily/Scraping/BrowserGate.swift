import SwiftUI
import UIKit
import WebKit

/// Shows a real browser window on top of the app so the person can pass a site's
/// "verify you're human" check once. Cookies are shared with the hidden page loader.
@MainActor
final class BrowserGate {
    static let shared = BrowserGate()

    private var window: UIWindow?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Waits until the person finishes the check. Returns false if no window could be shown.
    func requestVerification(for url: URL) async -> Bool {
        if window == nil {
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first else { return false }
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .alert + 1
            w.rootViewController = UIHostingController(
                rootView: BrowserChallengeView(url: url) { [weak self] in self?.finish() }
            )
            w.makeKeyAndVisible()
            window = w
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            waiters.append(c)
        }
        return true
    }

    func finish() {
        let scene = window?.windowScene
        window?.isHidden = true
        window = nil
        scene?.windows.first?.makeKey()
        let pending = waiters
        waiters = []
        for w in pending { w.resume() }
    }
}

struct BrowserChallengeView: View {
    let url: URL
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Quick check").font(.headline)
                    Text("Finish the site's check below. This closes by itself once the page loads.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done", action: onDone)
                    .buttonStyle(.borderedProminent)
            }
            .padding()
            .background(.bar)

            ChallengeWebView(url: url, onPassed: onDone)
        }
        .background(Color(.systemBackground))
    }
}

struct ChallengeWebView: UIViewRepresentable {
    let url: URL
    let onPassed: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPassed: onPassed) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = PageLoader.userAgent
        view.load(URLRequest(url: url))
        context.coordinator.start(view)
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator {
        private let onPassed: () -> Void
        private var timer: Timer?
        private var passed = false

        init(onPassed: @escaping () -> Void) { self.onPassed = onPassed }

        func start(_ view: WKWebView) {
            timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self, weak view] _ in
                guard let self, let view, !self.passed else { return }
                view.evaluateJavaScript("document.documentElement.outerHTML") { result, _ in
                    guard let html = result as? String, !PageLoader.looksBlocked(html), !self.passed else { return }
                    self.passed = true
                    // Give the site a moment to store its cookies before we continue.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.onPassed() }
                }
            }
        }

        func stop() {
            timer?.invalidate()
            timer = nil
        }
    }
}

import AeroKit
import CryptoKit
import os
import SwiftUI
@preconcurrency import WebKit

@MainActor
struct WebSeed {
    let token: UUID
    let url: URL
    let store: WKWebsiteDataStore

    fileprivate init(url: URL, store: WKWebsiteDataStore) {
        token = UUID()
        self.url = url
        self.store = store
    }
}

@MainActor
protocol WebStoring {
    func harbor(for ship: ShipKey) -> WebHarbor
    func wipe(_ ship: ShipKey) async
}

struct WebSpace: WebStoring {
    var name = ""

    func harbor(for ship: ShipKey) -> WebHarbor {
        WebHarbor(store: store(for: ship))
    }

    func wipe(_ ship: ShipKey) async {
        await store(for: ship).removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    private func store(for ship: ShipKey) -> WKWebsiteDataStore {
        let digest = SHA256.hash(data: Data((name + "\n" + ship.rawValue).utf8))
        return WKWebsiteDataStore(forIdentifier: UUID(uuid: digest.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) }))
    }
}

@MainActor
final class WebHarbor {
    let store: WKWebsiteDataStore

    fileprivate init(store: WKWebsiteDataStore) {
        self.store = store
    }

    func seed(url: URL, auth: Urbauth) async -> WebSeed? {
        guard let host = url.host, !host.isEmpty else { return nil }
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: auth.name,
            .value: auth.value,
            .domain: host,
            .path: "/",
        ]
        if url.scheme == "https" {
            properties[.secure] = "TRUE"
        }
        guard let cookie = HTTPCookie(properties: properties) else { return nil }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.httpCookieStore.setCookie(cookie) {
                continuation.resume()
            }
        }
        return WebSeed(url: url, store: store)
    }
}

@MainActor
struct ShipWebView: View {
    let seed: WebSeed
    let chrome: AppChrome?
    @Environment(\.layoutDirection) private var layoutDirection

    init(seed: WebSeed, chrome: AppChrome? = nil) {
        self.seed = seed
        self.chrome = chrome
    }

    var body: some View {
        GeometryReader { proxy in
            let safe = proxy.safeAreaInsets
            ShipPageRepresentable(
                seed: seed,
                chrome: chrome,
                insets: WebViewportInsets(
                    top: safe.top,
                    leading: safe.leading,
                    bottom: safe.bottom,
                    trailing: safe.trailing,
                    leftToRight: layoutDirection == .leftToRight
                )
            )
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)
    }
}

private struct ShipPageRepresentable: UIViewRepresentable {
    let seed: WebSeed
    let chrome: AppChrome?
    let insets: WebViewportInsets

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var backgroundObservation: NSKeyValueObservation?
        var loading: OSSignpostIntervalState?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            settle()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            settle()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            settle()
        }

        private func settle() {
            guard let loading else { return }
            self.loading = nil
            Trace.signposter.endInterval("WebLoad", loading)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ShipPageView {
        context.coordinator.loading = Trace.signposter.beginInterval("WebLoad", id: Trace.signposter.makeSignpostID())
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = seed.store
        let view = ShipPageView(frame: .zero, configuration: configuration)
        view.accessibilityIdentifier = "ship-web"
        view.chromeInsets = insets.edgeInsets
        view.navigationDelegate = context.coordinator
        chrome?.web = view
        context.coordinator.backgroundObservation = view.observe(\.underPageBackgroundColor, options: [.initial, .new]) { [weak chrome] view, _ in
            Task { @MainActor [weak chrome, weak view] in
                guard let chrome, let view, chrome.web === view else { return }
                chrome.pageBackground = Color(uiColor: view.underPageBackgroundColor)
            }
        }
        view.load(URLRequest(url: seed.url))
        return view
    }

    func updateUIView(_ view: ShipPageView, context: Context) {
        view.chromeInsets = insets.edgeInsets
    }
}

private final class ShipPageView: WKWebView {
    var chromeInsets: UIEdgeInsets = .zero {
        didSet {
            guard oldValue != chromeInsets else { return }
            safeAreaInsetsDidChange()
        }
    }

    override var safeAreaInsets: UIEdgeInsets { chromeInsets }
}

private extension WebViewportInsets {
    var edgeInsets: UIEdgeInsets {
        UIEdgeInsets(top: top, left: left, bottom: bottom, right: right)
    }
}

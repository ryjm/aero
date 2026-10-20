import AeroKit
import SwiftUI
@preconcurrency import WebKit

@MainActor
struct WebSeed {
    let token: UUID
    let url: URL
    let store: WKWebsiteDataStore

    private init(url: URL, store: WKWebsiteDataStore) {
        token = UUID()
        self.url = url
        self.store = store
    }

    static func make(url: URL, auth: Urbauth) async -> WebSeed? {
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
        let store = WKWebsiteDataStore.nonPersistent()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.httpCookieStore.setCookie(cookie) {
                continuation.resume()
            }
        }
        return WebSeed(url: url, store: store)
    }
}

@MainActor
struct ShipWebView: UIViewRepresentable {
    let seed: WebSeed
    let chrome: AppChrome?

    init(seed: WebSeed, chrome: AppChrome? = nil) {
        self.seed = seed
        self.chrome = chrome
    }

    final class Coordinator {
        var backgroundObservation: NSKeyValueObservation?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = seed.store
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.accessibilityIdentifier = "ship-web"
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

    func updateUIView(_ view: WKWebView, context: Context) {}
}

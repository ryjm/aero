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

    init(seed: WebSeed) {
        self.seed = seed
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = seed.store
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.accessibilityIdentifier = "ship-web"
        view.load(URLRequest(url: seed.url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

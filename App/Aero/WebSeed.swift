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

    func makeUIView(context: Context) -> ShipPageView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = seed.store
        let view = ShipPageView(frame: .zero, configuration: configuration)
        view.accessibilityIdentifier = "ship-web"
        view.chromeInsets = insets.edgeInsets
        chrome?.web = view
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

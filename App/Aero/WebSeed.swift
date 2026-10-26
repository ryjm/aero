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
    @State private var page: ShipPage
    @Environment(\.layoutDirection) private var layoutDirection

    init(seed: WebSeed, chrome: AppChrome? = nil) {
        self.seed = seed
        self.chrome = chrome
        _page = State(initialValue: ShipPage(home: seed.url))
    }

    var body: some View {
        GeometryReader { proxy in
            let safe = proxy.safeAreaInsets
            ShipPageRepresentable(
                seed: seed,
                page: page,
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
        .overlay {
            if case let .failed(failure) = page.load.phase {
                WebFailureView(failure: failure, retry: page.retry)
            }
        }
        .overlay(alignment: .top) {
            if case let .loading(value) = page.load.phase {
                WebProgressBar(value: value)
            }
        }
        .ignoresSafeArea(.keyboard)
        .onDisappear { page.detach() }
    }
}

private struct WebProgressBar: View {
    let value: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ProgressView(value: max(value, 0.08))
            .progressViewStyle(.linear)
            .tint(.tide)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: value)
            .accessibilityLabel("Loading page")
            .accessibilityIdentifier("web-progress")
    }
}

private struct WebFailureView: View {
    let failure: WebFailure
    let retry: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label(failure.title, systemImage: "exclamationmark.triangle")
                    .font(.system(.title3, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                Text(failure.detail)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: retry) {
                    Text("Retry")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.shore)
                        .padding(.horizontal, 28)
                        .frame(minHeight: 44)
                        .background(Color.tide, in: Capsule())
                }
                .buttonStyle(TactilePress())
                .padding(.top, 8)
                .accessibilityIdentifier("web-retry")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(.primary)
        .background(Color(.systemBackground).ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("web-failure")
        .onAppear {
            AccessibilityNotification.Announcement("\(failure.title). \(failure.detail)").post()
        }
    }
}

@Observable
@MainActor
final class ShipPage: NSObject, WKNavigationDelegate, WKUIDelegate {
    private(set) var load = WebLoad()
    @ObservationIgnored private let home: URL
    @ObservationIgnored private weak var view: WKWebView?
    @ObservationIgnored private weak var chrome: AppChrome?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var followed: Set<WKBackForwardListItem> = []
    @ObservationIgnored private var following = false
    @ObservationIgnored private var followNext = false
    @ObservationIgnored private var failedFollowing = false

    init(home: URL) {
        self.home = home
    }

    func attach(_ view: WKWebView, chrome: AppChrome?) {
        self.view = view
        self.chrome = chrome
        view.navigationDelegate = self
        view.uiDelegate = self
        chrome?.web = self
        observations = [
            view.observe(\.underPageBackgroundColor, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.paint() }
            },
            view.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                Task { @MainActor [weak self, weak view] in
                    guard let self, let view else { return }
                    self.load.progress(view.estimatedProgress)
                }
            },
            view.observe(\.canGoBack, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.historyChanged() }
            },
            view.observe(\.url, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.historyChanged() }
            },
        ]
        view.load(URLRequest(url: home))
    }

    func detach() {
        guard let chrome, chrome.web === self else { return }
        chrome.web = nil
        chrome.inner = nil
    }

    func retry() {
        guard let view else { return }
        if case let .failed(failure) = load.phase, let url = failure.url {
            followNext = failedFollowing
            view.load(URLRequest(url: url))
        } else if view.url == nil {
            view.load(URLRequest(url: home))
        } else {
            view.reload()
        }
    }

    private func uncover() {
        guard load.uncover() else { return }
        historyChanged()
        paint()
    }

    private func paint() {
        guard let view, let chrome, chrome.web === self else { return }
        if case .failed = load.phase {
            chrome.pageBackground = Color(.systemBackground)
        } else {
            chrome.pageBackground = Color(uiColor: view.underPageBackgroundColor)
        }
    }

    private func historyChanged() {
        guard let view, let chrome, chrome.web === self else { return }
        let list = view.backForwardList
        if load.covering, let current = list.currentItem {
            chrome.inner = InnerBack(title: current.title ?? "") { [weak self] in self?.uncover() }
        } else if let current = list.currentItem, followed.contains(current), let item = list.backItem {
            chrome.inner = InnerBack(title: item.title ?? "") { [weak view] in view?.goBack() }
        } else {
            chrome.inner = nil
        }
    }

    private func settle(_ webView: WKWebView) {
        if following, let current = webView.backForwardList.currentItem { followed.insert(current) }
        failedFollowing = following
        following = false
        historyChanged()
        paint()
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        load.start()
        historyChanged()
        paint()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let mainFrame = navigationAction.targetFrame?.isMainFrame != false
        guard let url = navigationAction.request.url, ShipPage.leavesShip(url, home: home, mainFrame: mainFrame) else {
            if mainFrame, navigationAction.targetFrame != nil {
                following = followNext || [.linkActivated, .formSubmitted].contains(navigationAction.navigationType)
                followNext = false
            }
            decisionHandler(.allow)
            return
        }
        UIApplication.shared.open(url)
        decisionHandler(.cancel)
    }

    nonisolated static func leavesShip(_ url: URL, home: URL, mainFrame: Bool) -> Bool {
        switch url.scheme?.lowercased() {
        case "about", "blob", "data", "javascript": return false
        case "http", "https": return mainFrame && url.host?.lowercased() != home.host?.lowercased()
        default: return true
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        followNext = true
        webView.load(navigationAction.request)
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable () -> Void) {
        let alert = UIAlertController(title: message, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, from: webView) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        let alert = UIAlertController(title: message, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, from: webView) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable (String?) -> Void) {
        let alert = UIAlertController(title: prompt, message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in completionHandler(alert?.textFields?.first?.text ?? "") })
        present(alert, from: webView) { completionHandler(nil) }
    }

    private func present(_ alert: UIAlertController, from view: WKWebView, otherwise: () -> Void) {
        var top = view.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let top else { return otherwise() }
        top.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame, let response = navigationResponse.response as? HTTPURLResponse {
            load.respond(status: response.statusCode)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        load.finish(url: webView.url)
        settle(webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        load.fail(error, showing: !webView.isLoading)
        settle(webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        load.failBeforeCommit(error, over: webView.backForwardList.currentItem != nil && !webView.isLoading)
        failedFollowing = following
        following = false
        historyChanged()
        paint()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

private struct ShipPageRepresentable: UIViewRepresentable {
    let seed: WebSeed
    let page: ShipPage
    let chrome: AppChrome?
    let insets: WebViewportInsets

    func makeUIView(context: Context) -> ShipPageView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = seed.store
        let view = ShipPageView(frame: .zero, configuration: configuration)
        view.accessibilityIdentifier = "ship-web"
        view.chromeInsets = insets.edgeInsets
        page.attach(view, chrome: chrome)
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

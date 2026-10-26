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
    @State private var page: ShipPage
    private let veil: WebOpeningVeil?
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(seed: WebSeed, chrome: AppChrome? = nil, charge: Charge? = nil, ship: URL? = nil) {
        self.seed = seed
        self.chrome = chrome
        let opening = TaskLook.selected.opening
        var veil: WebOpeningVeil?
        if opening != .none, let charge, let ship { veil = WebOpeningVeil(opening: opening, charge: charge, ship: ship) }
        self.veil = veil
        _page = State(initialValue: ShipPage(home: seed.url, veil: veil?.fill))
    }

    var body: some View {
        let load = page.load
        let veiled = load.opening && veil != nil
        let failure = load.failure
        GeometryReader { proxy in
            let safe = proxy.safeAreaInsets
            ShipPageRepresentable(
                seed: seed,
                page: page,
                chrome: chrome,
                covered: veiled || failure != nil,
                failed: failure != nil,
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
            ZStack {
                if veiled, let veil {
                    veil.transition(.opacity)
                }
                if let failure {
                    WebFailureView(failure: failure, retry: page.retry)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: veiled)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: failure)
        }
        .overlay(alignment: .top) {
            if case let .loading(value) = load.phase {
                WebProgressLine(progress: value)
            }
        }
        .ignoresSafeArea(.keyboard)
        .onDisappear { page.detach() }
    }
}

private struct WebOpeningVeil: View {
    let opening: WebOpening
    let charge: Charge
    let ship: URL

    var fill: Color {
        guard opening == .flood, let docket = DocketColor(charge.color) else { return .shore }
        return Color(red: docket.red, green: docket.green, blue: docket.blue)
    }

    var body: some View {
        DocketTile(charge: charge, ship: ship, size: 72)
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .padding(.bottom, 64)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill.ignoresSafeArea())
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Opening \(charge.title)")
            .accessibilityIdentifier("web-opening")
    }
}

private struct WebProgressLine: View {
    let progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Rectangle()
            .fill(Color.tide)
            .frame(height: 2)
            .scaleEffect(x: max(0.06, progress), y: 1, anchor: .leading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: progress)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Loading page")
            .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
            .accessibilityIdentifier("web-progress")
    }
}

private struct WebFailureView: View {
    let failure: WebFailure
    let retry: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    Image(systemName: failure.symbol)
                        .font(.system(.largeTitle))
                        .foregroundStyle(Color.tide)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                    Text(failure.title)
                        .font(.system(.title2, design: .serif))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(failure.detail)
                        .font(.body)
                        .foregroundStyle(Color.primary.opacity(0.72))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action: retry) {
                        TideCapsule(title: "Retry")
                    }
                    .buttonStyle(TactilePress())
                    .frame(maxWidth: 240)
                    .padding(.top, 12)
                    .accessibilityIdentifier("web-retry")
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(.primary)
        .background(Color.shore.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("web-failure")
        .sensoryFeedback(.error, trigger: failure)
        .onAppear {
            AccessibilityNotification.Announcement("\(failure.title). \(failure.detail)").post()
        }
    }
}

@Observable
@MainActor
final class ShipPage: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    nonisolated static let readiness = "aeroReady"
    private(set) var load = WebLoad()
    @ObservationIgnored private let home: URL
    @ObservationIgnored private let veil: Color?
    @ObservationIgnored private weak var view: WKWebView?
    @ObservationIgnored private weak var chrome: AppChrome?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var followed: Set<WKBackForwardListItem> = []
    @ObservationIgnored private var following = false
    @ObservationIgnored private var followNext = false
    @ObservationIgnored private var failedFollowing = false
    @ObservationIgnored private var loading: OSSignpostIntervalState?

    init(home: URL, veil: Color? = nil) {
        self.home = home
        self.veil = veil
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
        loading = Trace.signposter.beginInterval("WebLoad", id: Trace.signposter.makeSignpostID())
        view.load(URLRequest(url: home))
    }

    private func endLoad() {
        guard let loading else { return }
        self.loading = nil
        Trace.signposter.endInterval("WebLoad", loading)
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
        if load.failure != nil {
            chrome.pageBackground = .shore
        } else if load.opening, let veil {
            chrome.pageBackground = veil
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

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        load.commit(url: webView.url)
        paint()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        load.ready()
        paint()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        load.finish(url: webView.url)
        endLoad()
        settle(webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        load.fail(error, showing: !webView.isLoading)
        endLoad()
        settle(webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        load.failBeforeCommit(error, over: webView.backForwardList.currentItem != nil && !webView.isLoading)
        endLoad()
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
    let covered: Bool
    let failed: Bool
    let insets: WebViewportInsets

    func makeUIView(context: Context) -> ShipPageView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = seed.store
        configuration.userContentController.addUserScript(WKUserScript(
            source: "webkit.messageHandlers.\(ShipPage.readiness).postMessage(0)",
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
        configuration.userContentController.add(page, contentWorld: .defaultClient, name: ShipPage.readiness)
        let view = ShipPageView(frame: .zero, configuration: configuration)
        view.accessibilityIdentifier = "ship-web"
        view.chromeInsets = insets.edgeInsets
        page.attach(view, chrome: chrome)
        return view
    }

    func updateUIView(_ view: ShipPageView, context: Context) {
        view.chromeInsets = insets.edgeInsets
        view.isUserInteractionEnabled = !covered
        view.scrollView.isHidden = failed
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

import AeroKit
import Foundation
@preconcurrency import WebKit

/// Config and queue ordering from the desk's `rwkv-json` scry.
struct SeerRwkvStatus: Equatable, Sendable {
    let enabled: Bool
    let target: Double
    let maxDaily: Int
    let minDaily: Int
    let artifactURL: String?
    let artifactHash: String?
    let head: Int64?
    let fresh: Bool
    let answers: Int

    init(_ json: JSONValue) throws(SeerDecodeError) {
        let root = SeerCursor(json)
        enabled = try root.field("enabled").bool()
        target = Double(try root.field("target_ppm").integer()) / 1_000_000
        maxDaily = try root.field("max_daily").count()
        minDaily = try root.field("min_daily").count()
        artifactURL = try root.optional("artifact_url")?.string()
        artifactHash = try root.optional("artifact_hash")?.string()
        head = try root.optional("head")?.integer()
        fresh = try root.field("fresh").bool()
        let revlog = try root.field("revlog")
        guard case let .array(events) = revlog.value else { throw revlog.error("expected array") }
        answers = events.count
    }

    var runsLoader: Bool { enabled && artifactURL != nil && artifactHash != nil }

    var ordering: String {
        guard enabled else { return "Ordered by SM-2" }
        return fresh ? "Ordered by RWKV" : "Ordered by SM-2 until RWKV predictions arrive"
    }
}

extension SeerClient {
    func rwkv() async throws -> SeerRwkvStatus {
        try SeerRwkvStatus(try await access.fetchJSON(path: ShipPath("/~/scry/seer/rwkv.json")))
    }
}

/// One hidden page per review visit. A render during a pass requests one more pass against the latest config.
@MainActor
final class SeerRwkvRunner: NSObject, WKNavigationDelegate {
    private let webPage: NativeWebPage
    private let isPresented: @MainActor () -> Bool
    private var worker: Task<Void, Never>?
    private var requested = false
    private var view: WKWebView?
    private var loading: CheckedContinuation<Bool, Never>?

    private static let shell = """
    <!doctype html><html><head><meta charset="utf-8">
    <script>window.module = {exports: {}};</script>
    <script src="/apps/seer/rwkv-loader.js"></script></head><body></body></html>
    """

    // The page and worker both load the original script. Only its injected fetch has a native handoff;
    // a captured form is not a successful HTTP response. ShipAccess owns delivery and confirmation.
    private static let capture = """
    const {run, workerEngine} = window.module.exports;
    let form = null;
    await run({
        base: document.baseURI,
        engine: workerEngine(() => new Worker('/apps/seer/rwkv-loader.js')),
        fetch: (url, options) => {
            if (typeof url === 'string' && (!options?.method || options.method === 'GET')) {
                return window.fetch(url, options);
            }
            if (url === '/apps/seer/actions/rwkv-predictions' && options?.method === 'POST' &&
                options.credentials === 'same-origin' &&
                options.headers?.['content-type'] === 'application/x-www-form-urlencoded' &&
                typeof options.body === 'string') {
                form = options.body;
                throw new Error('Prediction form handed to Aero for delivery');
            }
            throw new Error('Unexpected RWKV request');
        }
    });
    return form;
    """

    init(webPage: NativeWebPage, isPresented: @escaping @MainActor () -> Bool) {
        self.webPage = webPage
        self.isPresented = isPresented
    }

    func request(in store: SeerStore) {
        requested = true
        guard worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            while requested, current(in: store) {
                requested = false
                await predict(in: store)
            }
        }
    }

    func stop() {
        requested = false
        worker?.cancel()
        if let view {
            discard(view)
            // stopLoading alone does not tear down a running worker or its document's fetches.
            view.loadHTMLString("", baseURL: nil)
        }
    }

    private func current(in store: SeerStore) -> Bool {
        !Task.isCancelled && isPresented() && store.libraryWritesInScope && webPage.isCurrent()
    }

    private func predict(in store: SeerStore) async {
        guard let status = try? await store.client.rwkv(), current(in: store),
              status.runsLoader, !status.fresh, status.head != nil else { return }
        guard let view = await prepared(in: store), current(in: store) else { return }
        let result: Any?
        do {
            result = try await view.callAsyncJavaScript(Self.capture, contentWorld: .page)
        } catch {
            discard(view)
            return
        }
        guard current(in: store), self.view === view, let form = result as? String,
              let batch = try? SeerPredictionBatch(rwkvForm: form) else { return }
        // The store retains an admitted intent even if this visit ends while it is in flight.
        if let delivery = store.submit(.rwkvPredictions(batch)) { _ = await delivery.value }
    }

    private func prepared(in store: SeerStore) async -> WKWebView? {
        if let view { return view }
        guard let seed = await webPage.seed(), current(in: store) else { return nil }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = seed.store
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        self.view = view
        let ready = await withCheckedContinuation { continuation in
            loading = continuation
            if view.loadHTMLString(Self.shell, baseURL: seed.url.appending(path: "apps/seer/review")) == nil {
                discard(view)
            }
        }
        guard ready, current(in: store), self.view === view else { return nil }
        return view
    }

    private func discard(_ old: WKWebView) {
        guard view === old else { return }
        view = nil
        old.navigationDelegate = nil
        old.stopLoading()
        loading?.resume(returning: false)
        loading = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard view === webView else { return }
        loading?.resume(returning: true)
        loading = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        discard(webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        discard(webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { discard(webView) }
}

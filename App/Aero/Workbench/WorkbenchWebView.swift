import SwiftUI
@preconcurrency import WebKit

@MainActor
struct WorkbenchWebView: UIViewRepresentable {
    enum Content: Equatable { case svg(Data), html(String) }
    let content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let view = Self.makeConfiguredWebView()
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        return view
    }

    static func makeConfiguredWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.allowsLinkPreview = false
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.accessibilityIdentifier = "workbench-result-web"
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let signature = Signature(content: content, dark: scheme == .dark, size: typeSize)
        guard context.coordinator.signature != signature else { return }
        context.coordinator.signature = signature
        context.coordinator.permitsInitialLoad = true
        let body: String
        switch content {
        case let .html(html): body = html
        case let .svg(data): body = String(decoding: data, as: UTF8.self)
        }
        let fontSize = UIFont.preferredFont(forTextStyle: .body,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: typeSize.workbenchContentSizeCategory)).pointSize
        let html = """
        <!doctype html><html><head>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src 'none'; form-action 'none'; base-uri 'none'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <style>html{color-scheme:\(scheme == .dark ? "dark" : "light")}body{background:transparent;color:\(scheme == .dark ? "#eef5f2" : "#142422");font: \(fontSize)px -apple-system;overflow-wrap:anywhere;margin:8px}pre{white-space:pre-wrap}svg{max-width:100%;height:auto}img{max-width:100%}</style>
        </head><body>\(body)</body></html>
        """
        view.loadHTMLString(html, baseURL: nil)
    }

    struct Signature: Equatable {
        let content: Content
        let dark: Bool
        let size: DynamicTypeSize
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var signature: Signature?
        var permitsInitialLoad = false

        func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                     completionHandler: @escaping @MainActor @Sendable (UIContextMenuConfiguration?) -> Void) {
            completionHandler(nil)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            nil
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            let initial = permitsInitialLoad && navigationAction.navigationType == .other
                && navigationAction.request.url?.absoluteString == "about:blank"
            if initial { permitsInitialLoad = false }
            decisionHandler(initial ? .allow : .cancel)
        }
    }
}

private extension DynamicTypeSize {
    var workbenchContentSizeCategory: UIContentSizeCategory {
        switch self {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        @unknown default: .large
        }
    }
}

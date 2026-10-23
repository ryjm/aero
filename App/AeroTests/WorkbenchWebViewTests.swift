import Foundation
import Testing
@preconcurrency import WebKit
@testable import Aero

private final class WorkbenchNavigationAction: WKNavigationAction {
    let testRequest: URLRequest
    let testType: WKNavigationType

    init(url: URL, type: WKNavigationType) {
        testRequest = URLRequest(url: url)
        testType = type
        super.init()
    }

    override var request: URLRequest { testRequest }
    override var navigationType: WKNavigationType { testType }
}

@MainActor
struct WorkbenchWebViewTests {
    @MainActor
    private final class Decision {
        var policy: WKNavigationActionPolicy?
    }

    @Test func delegateProtocolAllowsOnlyOneInitialBlankLoad() throws {
        let view = WorkbenchWebView.makeConfiguredWebView()
        let coordinator = WorkbenchWebView.Coordinator()
        coordinator.permitsInitialLoad = true
        let cases: [(String, WKNavigationType, WKNavigationActionPolicy)] = [
            ("about:blank", .other, .allow),
            ("about:blank", .other, .cancel),
            ("about:blank", .linkActivated, .cancel),
            ("data:text/html,hello", .other, .cancel),
            ("file:///tmp/workbench.html", .other, .cancel),
            ("https://example.com", .other, .cancel)
        ]
        for (url, type, expected) in cases {
            let action = WorkbenchNavigationAction(url: try #require(URL(string: url)), type: type)
            let decision = Decision()
            (coordinator as WKNavigationDelegate).webView?(view, decidePolicyFor: action) { policy in
                decision.policy = policy
            }
            #expect(decision.policy == expected)
        }
    }

    @Test func forbiddenNavigationCannotConsumeOrBypassInitialPermit() throws {
        let view = WorkbenchWebView.makeConfiguredWebView()
        let coordinator = WorkbenchWebView.Coordinator()
        coordinator.permitsInitialLoad = true
        for (url, type) in [("https://example.com", WKNavigationType.other), ("about:blank", .linkActivated)] {
            let action = WorkbenchNavigationAction(url: try #require(URL(string: url)), type: type)
            let decision = Decision()
            (coordinator as WKNavigationDelegate).webView?(view, decidePolicyFor: action) { decision.policy = $0 }
            #expect(decision.policy == .cancel)
            #expect(coordinator.permitsInitialLoad)
        }
    }

    @Test func configurationDisablesScriptsPersistenceAndLinkPreview() {
        let view = WorkbenchWebView.makeConfiguredWebView()
        #expect(!view.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        #expect(!view.configuration.websiteDataStore.isPersistent)
        #expect(!view.allowsLinkPreview)
    }
}

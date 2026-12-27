import SwiftUI
import UIKit

/// Shows a view in a window, so SwiftUI builds only what its lazy containers would build on a phone.
@MainActor
final class HostedView {
    let window: UIWindow

    init(_ view: some View) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
    }

    func close() { window.isHidden = true }

    var scrollView: UIScrollView? {
        func find(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
            return view.subviews.lazy.compactMap(find).first
        }
        return find(window)
    }

    func turn(_ count: Int = 200, until done: () async -> Bool = { false }) async {
        for _ in 0..<count {
            if await done() { return }
            await withCheckedContinuation { (next: CheckedContinuation<Void, Never>) in
                CATransaction.setCompletionBlock { next.resume() }
                window.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
            }
            await Task.yield()
        }
    }
}

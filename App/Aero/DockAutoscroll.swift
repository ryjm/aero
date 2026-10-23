import SwiftUI
import UIKit

private struct DockAutoscrollKey: EnvironmentKey {
    static let defaultValue: DockAutoscroll? = nil
}

extension EnvironmentValues {
    var dockAutoscroll: DockAutoscroll? {
        get { self[DockAutoscrollKey.self] }
        set { self[DockAutoscrollKey.self] = newValue }
    }
}

@MainActor
final class DockAutoscroll: NSObject {
    weak var scroll: UIScrollView?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var position: CGFloat = 0
    private var scrolled: (@MainActor (CGFloat) -> Void)?

    func update(position: CGFloat, scrolled: @escaping @MainActor (CGFloat) -> Void) {
        self.position = position
        self.scrolled = scrolled
        guard link == nil else { return }
        last = 0
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        last = 0
        scrolled = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let elapsed = last == 0 ? link.duration : min(link.timestamp - last, 1.0 / 15)
        last = link.timestamp
        guard let scroll, scroll.window != nil else {
            stop()
            return
        }
        let frame = scroll.convert(scroll.bounds, to: nil)
        let inset = scroll.adjustedContentInset
        let top = frame.minY + inset.top
        let bottom = frame.maxY - inset.bottom
        guard bottom > top else { return }
        let speed = DockOrder.autoscrollSpeed(position: position, viewport: top...bottom)
        let low = -inset.top
        let high = max(low, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
        let old = scroll.contentOffset.y
        let next = min(high, max(low, old + speed * CGFloat(elapsed)))
        guard next != old else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: next), animated: false)
        scrolled?(scroll.contentOffset.y - old)
    }
}

struct DockScrollProbe: UIViewRepresentable {
    let driver: DockAutoscroll

    func makeUIView(context: Context) -> UIView {
        let view = DockScrollView()
        view.driver = driver
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        (uiView as? DockScrollView)?.attach()
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: ()) {
        guard let view = uiView as? DockScrollView else { return }
        view.driver?.stop()
        view.driver?.scroll = nil
    }
}

private final class DockScrollView: UIView {
    weak var driver: DockAutoscroll?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        attach()
    }

    func attach() {
        var view = superview
        while let current = view {
            if let scroll = current as? UIScrollView {
                driver?.scroll = scroll
                return
            }
            view = current.superview
        }
    }
}

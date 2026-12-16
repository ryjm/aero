import SwiftUI
import UIKit

@MainActor
final class ChatPosition {
    var row: (PostID, CGFloat)?
    var reachedBottom = false
    weak var scroll: UIScrollView?

    var settled: Bool {
        guard let scroll else { return true }
        let inset = scroll.adjustedContentInset
        return ChatAnchor.settled(
            dragging: scroll.isDragging, decelerating: scroll.isDecelerating,
            offset: scroll.contentOffset.y, top: -inset.top,
            bottom: scroll.contentSize.height - scroll.bounds.height + inset.bottom
        )
    }
}

struct ChatScrollProbe: UIViewRepresentable {
    let position: ChatPosition
    let began: @MainActor () -> Void
    let ended: @MainActor (Bool) -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.owner = self
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.owner = self
    }

    final class Probe: UIView {
        var owner: ChatScrollProbe?
        private var link: CADisplayLink?
        private var forward = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            link?.invalidate()
            link = nil
            guard let position = owner?.position else { return }
            position.scroll?.panGestureRecognizer.removeTarget(self, action: #selector(pan(_:)))
            position.scroll = nil
            guard window != nil else { return }
            var view = superview
            while let current = view {
                if let scroll = current as? UIScrollView {
                    position.scroll = scroll
                    scroll.panGestureRecognizer.addTarget(self, action: #selector(pan(_:)))
                    return
                }
                view = current.superview
            }
        }

        @objc private func pan(_ gesture: UIPanGestureRecognizer) {
            switch gesture.state {
            case .began:
                link?.invalidate()
                link = nil
                owner?.began()
            case .ended, .cancelled:
                forward = gesture.state == .ended && gesture.translation(in: gesture.view).y < 0
                let link = CADisplayLink(target: self, selector: #selector(settle(_:)))
                link.add(to: .main, forMode: .common)
                self.link = link
            default:
                break
            }
        }

        @objc private func settle(_ link: CADisplayLink) {
            guard let owner, owner.position.scroll?.isTracking != true, owner.position.settled else { return }
            link.invalidate()
            self.link = nil
            owner.ended(forward)
        }
    }
}

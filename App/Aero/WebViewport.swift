import CoreGraphics

struct WebViewportInsets: Equatable {
    var top: CGFloat
    var left: CGFloat
    var bottom: CGFloat
    var right: CGFloat

    init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat, leftToRight: Bool) {
        self.top = Self.extent(top)
        self.bottom = Self.extent(bottom)
        let start = Self.extent(leading)
        let end = Self.extent(trailing)
        left = leftToRight ? start : end
        right = leftToRight ? end : start
    }

    private static func extent(_ value: CGFloat) -> CGFloat {
        value > 0 ? value : 0
    }
}

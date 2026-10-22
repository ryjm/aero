import CoreGraphics
import Testing
@testable import Aero

@Test func webViewportInsetsKeepTheObstructionAndFollowReadingDirection() {
    let portrait = WebViewportInsets(top: 118, leading: 0, bottom: 34, trailing: 0, leftToRight: true)
    #expect(portrait.top == 118)
    #expect(portrait.left == 0)
    #expect(portrait.bottom == 34)
    #expect(portrait.right == 0)

    let landscape = WebViewportInsets(top: 0, leading: 47, bottom: 21, trailing: 0, leftToRight: false)
    #expect(landscape.top == 0)
    #expect(landscape.left == 0)
    #expect(landscape.bottom == 21)
    #expect(landscape.right == 47)
}

@Test func webViewportInsetsDropNegativeEdges() {
    let insets = WebViewportInsets(top: -8, leading: -2, bottom: 0, trailing: 12, leftToRight: true)
    #expect(insets.top == 0)
    #expect(insets.left == 0)
    #expect(insets.bottom == 0)
    #expect(insets.right == 12)
}

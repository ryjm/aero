import SwiftUI
import Testing
@testable import Aero

struct ReadOnlyBarTests {
    @Test(arguments: [
        DynamicTypeSize.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge,
    ])
    func nonAccessibilitySizesKeepTheFullBar(size: DynamicTypeSize) {
        #expect(ReadOnlyBarLayout.choose(size) == .full)
    }

    @Test(arguments: [
        DynamicTypeSize.accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5,
    ])
    func accessibilitySizesUseTheCompactBar(size: DynamicTypeSize) {
        #expect(ReadOnlyBarLayout.choose(size) == .compact)
    }

    @Test func everySizeIsCovered() {
        for size in DynamicTypeSize.allCases {
            #expect(ReadOnlyBarLayout.choose(size) == (size.isAccessibilitySize ? .compact : .full))
        }
    }

    @Test func labels() {
        #expect(ReadOnlyBarLayout.noteLabel == "Read-only for now")
        #expect(ReadOnlyBarLayout.webLabel == "Open in Groups web")
    }
}

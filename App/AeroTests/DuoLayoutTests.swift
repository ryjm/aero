#if DEBUG
import SwiftUI
import UIKit
import Testing
@testable import Aero

@Test func shipRailNeedsRoomAndMoreThanOneShip() {
    #expect(!ShipRail.shows(width: 466, ships: 3))
    #expect(!ShipRail.shows(width: 393, ships: 3))
    #expect(ShipRail.shows(width: 669, ships: 3))
    #expect(ShipRail.shows(width: 852, ships: 2))
    #expect(!ShipRail.shows(width: 951, ships: 1))
}

@Test func diffSplitsByAvailableWidth() {
    #expect(!ForgeDiffView.splits(width: 466, accessibilitySize: false))
    #expect(!ForgeDiffView.splits(width: 669, accessibilitySize: false))
    #expect(ForgeDiffView.splits(width: 951, accessibilitySize: false))
    #expect(!ForgeDiffView.splits(width: 1024, accessibilitySize: true))
}

@MainActor
struct WorkbenchPagerResizeTests {
    @Test func resizingKeepsTheSelectedPage() async throws {
        let model = WorkbenchModel(adapter: WorkbenchFixtureAdapter(app: .obelisk))
        await model.loadReference()
        model.ring.jump(to: .editor)
        let host = UIHostingController(rootView: WorkbenchPager(model: model))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        let selected = model.ring.position
        for size in [CGSize(width: 466, height: 678), CGSize(width: 669, height: 951), CGSize(width: 951, height: 669), CGSize(width: 466, height: 678)] {
            window.frame = CGRect(origin: .zero, size: size)
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            host.view.layoutIfNeeded()
            #expect(model.ring.position == selected)
            #expect(model.ring.pane == .editor)
            #expect(Self.value(of: "workbench-pane-editor", in: host.view) == "settled")
        }
    }

    private static func value(of identifier: String, in root: NSObject) -> String? {
        var queue: [NSObject] = [root]
        while !queue.isEmpty {
            let node = queue.removeFirst()
            if let element = node as? UIAccessibilityIdentification, element.accessibilityIdentifier == identifier {
                return node.accessibilityValue
            }
            if let view = node as? UIView { queue.append(contentsOf: view.subviews) }
            queue.append(contentsOf: (node.accessibilityElements as? [NSObject]) ?? [])
            let count = node.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                queue.append(contentsOf: (0..<count).compactMap { node.accessibilityElement(at: $0) as? NSObject })
            }
        }
        return nil
    }
}
#endif

#if DEBUG
import SwiftUI
import UIKit
import Testing
@testable import Aero

@MainActor
struct WorkbenchRenderTests {
    @Test(arguments: WorkbenchPane.allCases, [ColorScheme.light, .dark])
    func paneRendersMoreThanOneColour(pane: WorkbenchPane, scheme: ColorScheme) async throws {
        let model = WorkbenchModel(adapter: WorkbenchFixtureAdapter(app: .obelisk))
        await model.loadReference()
        await model.open(ReferenceItem(id: "intake", title: "intake.urql", kind: .file))
        await model.run()
        model.ring.jump(to: pane)
        let content = WorkbenchPanel(model: model, pane: pane, visible: true)
            .frame(width: 330, height: 620)
            .environment(\.colorScheme, scheme)
        let host = UIHostingController(rootView: content)
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 330, height: 620)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        var colours = try renderedColours(of: host, in: window)
        while colours.count <= 1, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
            colours = try renderedColours(of: host, in: window)
        }
        #expect(colours.count > 1)
    }

    private func renderedColours(of host: UIViewController, in window: UIWindow) throws -> Set<UInt32> {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { context in
            host.view.layer.render(in: context.cgContext)
        }
        try #require(image.size.width > 0)
        try #require(image.size.height > 0)
        let source = try #require(image.cgImage)
        let width = 96
        let height = 180
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        try #require(rendered)
        var colours: Set<UInt32> = []
        for y in 12..<(height - 12) {
            for x in 12..<(width - 12) {
                let offset = (y * width + x) * 4
                let red = UInt32(pixels[offset] / 16)
                let green = UInt32(pixels[offset + 1] / 16)
                let blue = UInt32(pixels[offset + 2] / 16)
                colours.insert(red << 8 | green << 4 | blue)
            }
        }
        return colours
    }
}
#endif

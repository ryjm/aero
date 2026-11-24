import UIKit
import XCTest

@MainActor
enum SeerAuditEvidence {
    struct Location: Equatable {
        let path: [Int]
        let frame: CGRect
        let viewport: CGRect
        let unobstructed: Bool
        let readablePart: CGRect
    }

    static func pixels(_ shot: XCUIScreenshot, in app: XCUIApplication) throws -> ScreenPixels {
        var image = shot.image
        if image.imageOrientation != .up {
            let source = image
            let format = UIGraphicsImageRendererFormat()
            format.scale = source.scale
            image = UIGraphicsImageRenderer(size: source.size, format: format).image { _ in
                source.draw(in: CGRect(origin: .zero, size: source.size))
            }
        }
        let bitmap = try XCTUnwrap(image.cgImage)
        return try XCTUnwrap(ScreenPixels(image: bitmap, bounds: app.frame), "Screen pixels do not match the app's orientation/frame")
    }

    /// Match the live issue, not a query by its label. Walk its actual ancestor
    /// chain; an overlapping scroll view elsewhere is not this node's viewport.
    static func location(of target: XCUIElementSnapshot, tree: XCUIElementSnapshot, bounds: CGRect) -> Location? {
        guard !target.frame.isEmpty else { return nil }
        var matches: [(path: [Int], viewport: CGRect)] = []
        var otherContent: [(path: [Int], frame: CGRect)] = []
        func visit(_ node: XCUIElementSnapshot, _ path: [Int], _ viewport: CGRect) {
            let clips = [.window, .scrollView, .table, .collectionView, .textView].contains(node.elementType)
            let visible = clips ? viewport.intersection(node.frame) : viewport
            if node.elementType == target.elementType, node.identifier == target.identifier,
               node.label == target.label, node.frame == target.frame {
                matches.append((path, visible))
            }
            if [.button, .image, .staticText, .navigationBar, .toolbar].contains(node.elementType) {
                let intersection = node.frame.intersection(visible)
                if intersection.intersects(target.frame) { otherContent.append((path, intersection)) }
            }
            for (index, child) in node.children.enumerated() { visit(child, path + [index], visible) }
        }
        visit(tree, [], bounds)
        guard matches.count == 1, let match = matches.first else { return nil }
        let clipped = target.frame.intersection(match.viewport)
        var readable = clipped
        for other in otherContent where !match.path.starts(with: other.path) && !other.path.starts(with: match.path) {
            let overlap = readable.intersection(other.frame)
            guard !overlap.isEmpty else { continue }
            // A page-reading journey may still see lines below a navigation
            // bar or above a fixed button. An issue override never uses them.
            if overlap.minY == readable.minY {
                readable = CGRect(x: readable.minX, y: overlap.maxY, width: readable.width, height: readable.maxY - overlap.maxY)
            } else if overlap.maxY == readable.maxY {
                readable.size.height = overlap.minY - readable.minY
            } else {
                readable = .null
                break
            }
        }
        return Location(path: match.path, frame: target.frame, viewport: match.viewport,
                        unobstructed: readable == clipped, readablePart: readable)
    }

    static func measuredContrast(for target: XCUIElement, in app: XCUIApplication) throws -> (ScreenPixels.Crop, Location)? {
        guard target.exists, target.isHittable, !target.label.isEmpty else { return nil }
        guard target.elementType == .staticText ||
                (target.elementType == .progressIndicator && target.identifier == "seer-tally") else { return nil }
        let snapshot = try target.snapshot()
        let tree = try app.snapshot()
        guard let location = location(of: snapshot, tree: tree, bounds: app.frame), location.unobstructed else {
            print("UNMEASURED CONTRAST: ambiguous or occluded target", snapshot.identifier, snapshot.label, snapshot.frame)
            return nil
        }
        let screen = try pixels(XCUIScreen.main.screenshot(), in: app)
        guard let crop = try screen.contrastEvidence(for: snapshot.label, frame: location.frame, viewport: location.viewport,
                                                     onRejection: { print("UNMEASURED CONTRAST:", $0) }),
              target.exists, target.isHittable, target.frame == snapshot.frame, target.label == snapshot.label,
              target.identifier == snapshot.identifier,
              Self.location(of: try target.snapshot(), tree: try app.snapshot(), bounds: app.frame) == location else { return nil }
        return (crop, location)
    }

    static func attach(_ screenshot: XCUIScreenshot, as name: String, to test: XCTestCase) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }

    static func audit(_ app: XCUIApplication, scene: String, test: XCTestCase) throws -> [String] {
        let previous = test.continueAfterFailure
        test.continueAfterFailure = true
        defer { test.continueAfterFailure = previous }
        var findings: [String] = []
        var serial = 0
        let report: (XCUIAccessibilityAuditIssue) throws -> Bool = { issue in
            serial += 1
            let name = "seer-\(scene)-audit-\(serial)"
            if issue.auditType == .contrast, let target = issue.element,
               let (crop, location) = try measuredContrast(for: target, in: app) {
                let image = XCTAttachment(image: UIImage(cgImage: crop.image))
                image.name = "\(name)-override-crop"
                image.lifetime = .keepAlways
                test.add(image)
                let measurements = "\(issue.detailedDescription)\n\(target.identifier): \(target.label)\nframe \(location.frame), viewport \(location.viewport)\n\(crop.report)"
                let report = XCTAttachment(string: measurements)
                report.name = "\(name)-override-measurements"
                report.lifetime = .keepAlways
                test.add(report)
                print("MEASURED CONTRAST OVERRIDE", measurements)
                return true
            }
            let identity = issue.element.map { "\($0.elementType) '\($0.label)' [\($0.identifier)] \($0.frame)" } ?? "anonymous"
            let description = "\(scene): \(issue.auditType.rawValue) \(issue.detailedDescription): \(identity)"
            findings.append(description)
            attach(XCUIScreen.main.screenshot(), as: "\(name)-finding", to: test)
            print("UNRESOLVED AUDIT FINDING", description)
            return false // Leave the original XCTest issue in the result bundle.
        }
        do {
            try app.performAccessibilityAudit(for: .all, report)
        } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            try app.performAccessibilityAudit(for: .all, report)
        }
        return findings
    }
}

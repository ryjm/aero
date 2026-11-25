import XCTest

@MainActor
final class GroupsComposerTests: XCTestCase {
    private static let queryTimeout: TimeInterval = 30
    private static let restCap: CGFloat = 46
    private static let quoteCap: CGFloat = 80
    private static let longCap: CGFloat = 150
    private static let largeRestCap: CGFloat = 110

    private struct Look {
        let scene: String
        let name: String
        let arguments: [String]
        let measuresTyping: Bool
        let defaultSize: Bool
    }

    private static let looks: [Look] = [
        Look(scene: "thread", name: "light", arguments: ["-ryjm.aero.appearance", "light"], measuresTyping: true, defaultSize: true),
        Look(scene: "replies", name: "light", arguments: ["-ryjm.aero.appearance", "light"], measuresTyping: false, defaultSize: true),
        Look(scene: "thread", name: "dark", arguments: ["-ryjm.aero.appearance", "dark"], measuresTyping: false, defaultSize: true),
        Look(scene: "compose-quote", name: "light", arguments: ["-ryjm.aero.appearance", "light"], measuresTyping: false, defaultSize: true),
        Look(scene: "thread", name: "ax5", arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], measuresTyping: false, defaultSize: false),
    ]

    private var variants: [String] {
        let raw = ProcessInfo.processInfo.environment["COMPOSER_VARIANTS"] ?? ""
        let list = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return list.isEmpty ? [""] : list
    }

    private var shots: URL? {
        guard let path = ProcessInfo.processInfo.environment["COMPOSER_SHOTS"], !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private var threadRest: [String: CGFloat] = [:]

    func testComposerFootprint() {
        continueAfterFailure = true
        for variant in variants {
            for look in Self.looks {
                record(variant: variant, look: look)
            }
        }
    }

    private func record(variant: String, look: Look) {
        let app = XCUIApplication()
        var arguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", look.scene]
        if !variant.isEmpty { arguments += ["-ryjm.aero.groups-composer", variant] }
        app.launchArguments = arguments + look.arguments
        app.launch()
        defer { app.terminate() }

        let name = variant.isEmpty ? "default" : variant
        let label = "\(look.scene)-\(look.name)"
        let composer = app.descendants(matching: .any)["groups-composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: Self.queryTimeout), "COMPOSER \(name) \(label) never showed a composer")
        guard composer.exists else { return }
        let field = app.descendants(matching: .any)["groups-composer-field"]
        XCTAssertTrue(field.waitForExistence(timeout: Self.queryTimeout))
        let send = app.descendants(matching: .any)["groups-composer-send"]
        let window = app.windows.firstMatch.frame

        let rest = settledFrame(composer)
        let sendShown = visible(send)
        print("COMPOSER variant=\(name) case=\(label) rest=\(points(rest.height)) field=\(points(field.frame.height)) send=\(sendShown ? "visible" : "hidden") window=\(points(window.height))")
        shoot("\(name)-\(label)-rest")
        let quoted = look.scene == "compose-quote"
        let cap: CGFloat = quoted ? Self.quoteCap : (look.defaultSize ? Self.restCap : Self.largeRestCap)
        XCTAssertLessThanOrEqual(rest.height, cap, "COMPOSER \(name) \(label) is \(rest.height) pt at rest")
        if quoted, let thread = threadRest[name] {
            XCTAssertGreaterThan(rest.height, thread, "COMPOSER \(name) \(label) is no taller than the bare thread composer")
        }
        XCTAssertFalse(sendShown, "COMPOSER \(name) \(label) shows send with an empty draft")
        XCTAssertGreaterThan(field.frame.width, 44, "COMPOSER \(name) \(label) squeezed the field")
        if look.scene == "thread" && look.name == "light" {
            threadRest[name] = rest.height
        }
        switch look.scene {
        case "compose-quote":
            checkQuote(app: app, variant: name)
        case "replies":
            checkReplies(variant: name, rest: rest, field: field)
        default:
            break
        }
        guard look.measuresTyping else { return }
        typeLines(app: app, variant: name, rest: rest, field: field, composer: composer, send: send)
    }

    private func checkQuote(app: XCUIApplication, variant: String) {
        let chip = app.descendants(matching: .any)["groups-composer-quote"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "COMPOSER \(variant) compose-quote shows no quote chip")
        let clear = app.buttons["groups-composer-quote-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "COMPOSER \(variant) quote chip has no clear button")
        guard clear.exists else { return }
        clear.tap()
        let gone = NSPredicate(format: "exists == false")
        let wait = XCTWaiter().wait(for: [expectation(for: gone, evaluatedWith: chip)], timeout: 5)
        XCTAssertEqual(wait, .completed, "COMPOSER \(variant) clearing the quote left the chip")
    }

    private func checkReplies(variant: String, rest: CGRect, field: XCUIElement) {
        let placeholder = field.placeholderValue ?? ""
        print("COMPOSER variant=\(variant) replies placeholder=\(placeholder)")
        XCTAssertTrue(placeholder.hasPrefix("Reply to ~"), "COMPOSER \(variant) replies placeholder is \(placeholder)")
        guard let thread = threadRest[variant] else { return }
        XCTAssertEqual(rest.height, thread, accuracy: 1, "COMPOSER \(variant) replies composer differs from the thread one")
    }

    private func typeLines(app: XCUIApplication, variant: String, rest: CGRect, field: XCUIElement, composer: XCUIElement, send: XCUIElement) {
        field.tap()
        let keyboard = app.keyboards.firstMatch
        if keyboard.waitForExistence(timeout: 5) {
            let focused = settledFrame(composer)
            let top = keyboard.frame.minY
            let gap = top - focused.maxY
            print("COMPOSER note: XCUI's keyboard frame excludes the predictive row, so gap and above are information only")
            print("COMPOSER variant=\(variant) focused=\(points(focused.height)) gap=\(points(gap)) above=\(points(top - focused.minY))")
            shoot("\(variant)-thread-light-focused")
            XCTAssertEqual(focused.height, rest.height, accuracy: 1, "COMPOSER \(variant) changed height on focus")
        } else {
            print("COMPOSER variant=\(variant) keyboard=none")
        }
        field.typeText("one\ntwo\nthree\nfour\nfive\nsix\nseven\neight")
        let sendShown = send.waitForExistence(timeout: 3) && visible(send)
        let long = settledFrame(composer)
        print("COMPOSER variant=\(variant) long=\(points(long.height)) send=\(sendShown ? "visible" : "hidden")")
        shoot("\(variant)-thread-light-long")
        XCTAssertTrue(sendShown, "COMPOSER \(variant) hides send with text in the draft")
        XCTAssertGreaterThan(long.height, rest.height, "COMPOSER \(variant) did not grow with eight lines")
        XCTAssertLessThanOrEqual(long.height, Self.longCap, "COMPOSER \(variant) grew to \(long.height) pt")
    }

    private func visible(_ element: XCUIElement) -> Bool {
        element.exists && element.isHittable
    }

    private func settledFrame(_ element: XCUIElement) -> CGRect {
        let deadline = Date().addingTimeInterval(5)
        var last = element.frame
        var since = Date()
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            let frame = element.frame
            if abs(frame.minY - last.minY) < 0.5 && abs(frame.height - last.height) < 0.5 {
                if Date().timeIntervalSince(since) >= 0.4 { return frame }
            } else {
                since = Date()
            }
            last = frame
        }
        return last
    }

    private func shoot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let shots else { return }
        try? shot.pngRepresentation.write(to: shots.appendingPathComponent("\(name).png"))
    }

    private func points(_ value: CGFloat) -> String {
        String(format: "%.1f", value)
    }
}

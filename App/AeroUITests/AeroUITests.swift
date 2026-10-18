import XCTest

@MainActor
final class AeroUITests: XCTestCase {
    func testConnectFieldsExist() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["ship-url"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["access-code"].waitForExistence(timeout: 10))
    }
}

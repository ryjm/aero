import XCTest

extension XCUIElement {
    /// Strict `accessibilityIdentifier` lookup. Avoids `descendants(matching: .any)[id]`,
    /// which in XCTest also matches `accessibilityLabel`.
    @MainActor
    func element(_ identifier: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}

extension XCTestCase {
    @MainActor
    func element(_ identifier: String, _ app: XCUIApplication) -> XCUIElement {
        app.element(identifier)
    }

    @MainActor
    func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.element(identifier)
    }
}

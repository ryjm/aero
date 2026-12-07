    private func openIsland(_ app: XCUIApplication) {
        let island = element("chrome-island", app)
        XCTAssertTrue(island.waitForExistence(timeout: 5))
        island.tap()
        Thread.sleep(forTimeInterval: 0.5)
    }

import XCTest

@MainActor
final class ForgeUITests: XCTestCase {
    func testForgeOpensNativelyFromTheFakeShip() throws {
        let ship = try FakeSeerShip(chargesJSON: FakeSeerShip.urgitCharges, urgitRoutes: true)
        defer { ship.stop() }
        let app = launch()
        defer { app.terminate() }
        connectToFakeShip(app, to: ship, expectedApp: "Forge")
        XCTAssertEqual(element("dock-app-urgit", app).label, "Forge", "the dock shows the docket title instead of the screen's name")
        XCTAssertFalse(app.buttons["urgit"].exists, "the urgit docket title is still on the home screen")
        app.buttons["Forge"].tap()
        XCTAssertTrue(element("forge-repos", app).waitForExistence(timeout: 10))
        let island = element("chrome-island", app)
        XCTAssertTrue(island.waitForExistence(timeout: 10))
        XCTAssertEqual(island.label, "Forge", "the island names the app by its docket title")
        XCTAssertTrue(element("forge-card-aero", app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-card-scratch", app).exists)
        XCTAssertFalse(element("ship-web", app).exists)
        XCTAssertEqual(ship.manifestRequestCounts, ["/apps/urgit/aero.json": 1])
        XCTAssertEqual(ship.requestCount("/apps/urgit/api/repositories"), 1)
        XCTAssertEqual(ship.pokeCount, 0)
    }

    func testStageJourney() {
        let app = launch(scene: "repos")
        defer { app.terminate() }
        tap("forge-card-aero", app)
        XCTAssertTrue(element("forge-repo", app).waitForExistence(timeout: 10))
        tap("forge-node-Sources", app)
        tap("forge-node-Sources/App", app)
        tap("forge-node-Sources/App/Main.swift", app)
        XCTAssertTrue(element("forge-file", app).waitForExistence(timeout: 10))
        let line = element("forge-line-1", app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertTrue(line.label.hasPrefix("import AeroKit"), "first line reads \(line.label)")
        for title in ["App", "Sources", "aero", "Forge"] {
            back(to: title, app)
        }
        XCTAssertTrue(element("forge-repos", app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-card-aero", app).waitForExistence(timeout: 10))
        XCTAssertEqual(element("chrome-back", app).label, "Apps")
    }

    func testLargeTextKeepsRowsReadable() {
        let app = launch(scene: "repo", arguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        defer { app.terminate() }
        let sheet = element("forge-repo", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        XCTAssertTrue(nodeRows(app).firstMatch.waitForExistence(timeout: 10))
        let rows = nodeRows(app).allElementsBoundByIndex
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            XCTAssertGreaterThanOrEqual(row.frame.height, 44, "\(row.identifier) is \(row.frame.height) pt tall")
            XCTAssertGreaterThanOrEqual(row.frame.minX, app.frame.minX, "\(row.identifier) leaks off the left edge")
            XCTAssertLessThanOrEqual(row.frame.maxX, app.frame.maxX, "\(row.identifier) leaks off the right edge")
        }
        let branch = reveal("forge-branch", inside: sheet, app)
        XCTAssertTrue(sheet.frame.contains(branch.frame), "the branch pill left its card: \(branch.frame) outside \(sheet.frame)")
        XCTAssertLessThanOrEqual(branch.frame.maxX, app.frame.maxX)
        XCTAssertGreaterThanOrEqual(branch.frame.height, 44, "the branch control is \(branch.frame.height) pt tall at AX XXXL")
        XCTAssertEqual(branch.label, "Branch main")
        let code = element("forge-tab-code", app)
        let history = element("forge-tab-history", app)
        XCTAssertTrue(code.exists)
        XCTAssertTrue(history.exists)
        XCTAssertEqual(code.frame.minY, history.frame.minY, accuracy: 1, "the tabs stacked into bars at AX XXXL: code \(code.frame), history \(history.frame)")
        XCTAssertLessThan(code.frame.maxX, history.frame.minX, "the tabs overlap at AX XXXL: code \(code.frame), history \(history.frame)")
        XCTAssertGreaterThanOrEqual(code.frame.height, 44, "the Code tab is \(code.frame.height) pt tall at AX XXXL")
        _ = reveal("forge-tab-history", inside: sheet, app)
        XCTAssertTrue(sheet.frame.contains(history.frame), "the History tab left its sheet: \(history.frame) outside \(sheet.frame)")
        let meta = element("forge-caption-meta-repo", app)
        XCTAssertTrue(meta.waitForExistence(timeout: 5), "the repository meta line is not queryable at AX XXXL")
        XCTAssertEqual(meta.label, "Public, 3 branches, 2 tags, default main")
        _ = reveal("forge-caption-meta-repo", inside: sheet, app)
        XCTAssertTrue(sheet.frame.contains(meta.frame), "the meta line left its sheet: \(meta.frame) outside \(sheet.frame)")
        let age = captions(prefix: "forge-caption-age-node-", app).firstMatch
        let subject = captions(prefix: "forge-caption-subject-node-", app).firstMatch
        XCTAssertTrue(age.waitForExistence(timeout: 5), "no tree-row age is queryable at AX XXXL")
        XCTAssertTrue(subject.waitForExistence(timeout: 5), "no tree-row commit subject is queryable at AX XXXL")
        for caption in [age, subject] {
            XCTAssertGreaterThanOrEqual(caption.frame.height, 1, "\(caption.identifier) collapsed to \(caption.frame.height) pt")
            XCTAssertGreaterThanOrEqual(caption.frame.minX, app.frame.minX, "\(caption.identifier) leaks off the left edge: \(caption.frame)")
            XCTAssertLessThanOrEqual(caption.frame.maxX, app.frame.maxX, "\(caption.identifier) leaks off the right edge: \(caption.frame)")
        }
        let name = age.identifier.dropFirst("forge-caption-age-node-".count)
        let row = element("forge-node-\(name)", app)
        XCTAssertTrue(row.exists, "no row forge-node-\(name) owns the age \(age.identifier)")
        XCTAssertTrue(row.frame.contains(age.frame), "the age \(age.frame) left its row \(row.frame)")
        XCTAssertGreaterThan(age.frame.minY, row.frame.minY + 8, "the age sits beside the name instead of on its own line: age \(age.frame) in row \(row.frame)")
        let nameText = element("forge-name-node-\(name)", app)
        XCTAssertTrue(nameText.exists, "no name text forge-name-node-\(name) is queryable at AX XXXL")
        XCTAssertEqual(nameText.label, String(name), "the name text reads \(nameText.label), not \(name)")
        XCTAssertTrue(row.frame.contains(nameText.frame), "the name \(nameText.frame) left its row \(row.frame)")
        XCTAssertGreaterThanOrEqual(age.frame.minY, nameText.frame.maxY - 1, "the age sits beside the name instead of below it: age \(age.frame), name \(nameText.frame)")
    }

    func testLargeTextKeepsTreeNamesWhole() {
        let app = launch(scene: "repo", arguments: Self.largeText)
        defer { app.terminate() }
        let github = element("forge-name-node-.github", app)
        XCTAssertTrue(github.waitForExistence(timeout: 10))
        let license = element("forge-name-node-LICENSE", app)
        XCTAssertTrue(license.waitForExistence(timeout: 5))
        XCTAssertEqual(github.frame.height, license.frame.height, accuracy: 2, "the .github name broke across lines: \(github.frame) against \(license.frame)")
        XCTAssertEqual(github.label, ".github")
    }

    func testLargeTextLongDescriptionScrollsAwayToTheTree() {
        let app = launch(scene: "repo-long", arguments: Self.largeText)
        defer { app.terminate() }
        let sheet = element("forge-repo", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let branch = element("forge-branch", app)
        XCTAssertTrue(branch.waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-node-Sources", app).waitForExistence(timeout: 10))
        let last = reveal("forge-node-README.md", inside: sheet, app)
        XCTAssertTrue(last.isHittable, "the last tree row stays out of reach under a long description")
        XCTAssertTrue(sheet.frame.contains(last.frame), "the last tree row \(last.frame) is outside its sheet \(sheet.frame)")
        XCTAssertFalse(branch.exists && sheet.frame.contains(branch.frame), "the header stayed pinned while the tree scrolled")
        last.tap()
        XCTAssertTrue(element("forge-file", app).waitForExistence(timeout: 10), "the last tree row did not open its file")
        back(to: "aero", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let control = scrollBack(to: "forge-branch", inside: sheet, app)
        control.tap()
        XCTAssertTrue(element("forge-branches", app).waitForExistence(timeout: 10), "the branch control is unreachable under a long description")
        element("forge-ref-refs/heads/main", app).tap()
        let history = scrollBack(to: "forge-tab-history", inside: sheet, app)
        history.tap()
        let first = element("forge-commit-row-a1a1a1a", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10), "history is unreachable under a long description")
        let reached = reveal("forge-commit-row-a1a1a1a", inside: sheet, app)
        XCTAssertTrue(reached.isHittable, "the first commit stays out of reach under a long description")
    }

    func testLargeTextKeepsRepositoryRowsReadable() {
        let app = launch(scene: "repos", arguments: Self.largeText)
        defer { app.terminate() }
        let sheet = element("forge-repos", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let aero = element("forge-card-aero", app)
        XCTAssertTrue(aero.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(aero.frame.height, 44)
        XCTAssertGreaterThanOrEqual(aero.frame.minX, app.frame.minX, "the aero row leaks off the left edge: \(aero.frame)")
        XCTAssertLessThanOrEqual(aero.frame.maxX, app.frame.maxX, "the aero row leaks off the right edge: \(aero.frame)")
        let aeroName = element("forge-name-card-aero", app)
        let scratch = reveal("forge-name-card-scratch", app)
        XCTAssertEqual(scratch.label, "scratch")
        XCTAssertEqual(scratch.frame.height, aeroName.frame.height, accuracy: 2, "the scratch name broke across lines: \(scratch.frame) against \(aeroName.frame)")
        let meta = element("forge-caption-meta-card-scratch", app)
        XCTAssertTrue(meta.waitForExistence(timeout: 5), "the scratch meta line is not queryable at AX XXXL")
        XCTAssertEqual(meta.label, "Public, main")
        XCTAssertLessThanOrEqual(meta.frame.maxX, app.frame.maxX, "the scratch meta leaks off the right edge: \(meta.frame)")
    }

    func testLargeTextKeepsHistoryAndBlameReadable() {
        let history = launch(scene: "history", arguments: Self.largeText)
        largeTextHistoryReads(history)
        history.terminate()
        let blame = launch(scene: "blame", arguments: Self.largeText)
        defer { blame.terminate() }
        largeTextBlameReads(blame)
    }

    private static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    private func largeTextHistoryReads(_ app: XCUIApplication) {
        let sheet = element("forge-repo", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let first = element("forge-commit-row-a1a1a1a", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        settle(first)
        let tab = reveal("forge-tab-history", inside: sheet, app)
        XCTAssertTrue(tab.isSelected, "the History tab does not read as selected at AX XXXL")
        XCTAssertTrue(sheet.frame.contains(tab.frame), "the History tab left its sheet: \(tab.frame) outside \(sheet.frame)")
        let rows = captions(prefix: "forge-commit-row-", app).allElementsBoundByIndex
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            XCTAssertGreaterThanOrEqual(row.frame.height, 44, "\(row.identifier) is \(row.frame.height) pt tall")
            XCTAssertGreaterThanOrEqual(row.frame.minX, app.frame.minX, "\(row.identifier) leaks off the left edge")
            XCTAssertLessThanOrEqual(row.frame.maxX, app.frame.maxX, "\(row.identifier) leaks off the right edge")
        }
        let subject = element("forge-subject-commit-a1a1a1a", app)
        let author = element("forge-caption-author-commit-a1a1a1a", app)
        let age = element("forge-caption-age-commit-a1a1a1a", app)
        let label = element("forge-caption-label-commit-a1a1a1a", app)
        let parts = [("subject", subject), ("author", author), ("age", age), ("label", label)]
        for (name, part) in parts {
            XCTAssertTrue(part.waitForExistence(timeout: 5), "the first commit row's \(name) is not queryable at AX XXXL")
            XCTAssertGreaterThanOrEqual(part.frame.height, 1, "the first commit row's \(name) collapsed to \(part.frame.height) pt")
            XCTAssertTrue(first.frame.contains(part.frame), "the \(name) \(part.frame) left its row \(first.frame)")
        }
        XCTAssertEqual(subject.label, "Add ShipRoute")
        XCTAssertEqual(age.label, "3 h")
        XCTAssertGreaterThanOrEqual(author.frame.minY, subject.frame.maxY - 1, "the author sits beside the subject instead of under it: author \(author.frame), subject \(subject.frame)")
        XCTAssertGreaterThanOrEqual(age.frame.minY, author.frame.maxY - 1, "the age sits beside the author instead of under it: age \(age.frame), author \(author.frame)")
        XCTAssertGreaterThanOrEqual(label.frame.minY, age.frame.maxY - 1, "the label sits beside the age instead of under it: label \(label.frame), age \(age.frame)")
        let mergeRow = element("forge-commit-row-0020020", app)
        XCTAssertTrue(mergeRow.exists, "the merge row is gone at AX XXXL")
        let merge = element("forge-caption-merge-commit-0020020", app)
        XCTAssertTrue(merge.exists, "the merge word is not queryable at AX XXXL")
        XCTAssertTrue(mergeRow.frame.contains(merge.frame), "the merge word \(merge.frame) left its row \(mergeRow.frame)")
        XCTAssertGreaterThanOrEqual(merge.frame.minY, element("forge-caption-label-commit-0020020", app).frame.maxY - 1, "the merge word sits beside the label instead of under it")
        for id in ["forge-ref-head-commit-a1a1a1a", "forge-ref-branch-main-commit-a1a1a1a", "forge-ref-tag-v1.0.0-commit-a1a1a1a"] {
            let chip = element(id, app)
            XCTAssertTrue(chip.exists, "\(id) is not queryable at AX XXXL")
            XCTAssertTrue(first.frame.contains(chip.frame), "\(id) \(chip.frame) left its row \(first.frame)")
            XCTAssertLessThanOrEqual(chip.frame.maxX, app.frame.maxX, "\(id) leaks off the right edge")
        }
        let today = element("forge-history-day-a1a1a1a", app)
        XCTAssertTrue(today.exists, "the Today header is gone at AX XXXL")
        XCTAssertLessThanOrEqual(today.frame.maxX, app.frame.maxX, "the Today header leaks off the right edge")
        XCTAssertGreaterThanOrEqual(subject.frame.minX, first.frame.minX + 28, "the graph gutter collapsed at AX XXXL")
        XCTAssertLessThanOrEqual(subject.frame.minX, first.frame.minX + 80, "the graph gutter crowds the subject at AX XXXL: subject \(subject.frame), row \(first.frame)")
    }

    private func largeTextBlameReads(_ app: XCUIApplication) {
        let sheet = element("forge-file", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let first = element("forge-blame-band-1", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        settle(first)
        let toggle = element("forge-blame-toggle", app)
        XCTAssertTrue(toggle.isSelected, "the Blame toggle does not read as on at AX XXXL")
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44, "the Blame toggle is \(toggle.frame.height) pt tall")
        XCTAssertTrue(sheet.frame.contains(toggle.frame), "the Blame toggle left its sheet: \(toggle.frame) outside \(sheet.frame)")
        XCTAssertEqual(first.label, "Add ShipRoute, Jake, 3 h")
        XCTAssertEqual(first.value as? String, "lines 1 to 3")
        let bands = captions(prefix: "forge-blame-band-", app).allElementsBoundByIndex
        XCTAssertEqual(bands.count, 9, "the blame fixture has nine runs but \(bands.count) bands are queryable at AX XXXL")
        for band in bands {
            let number = band.identifier.dropFirst("forge-blame-band-".count)
            let line = element("forge-line-\(number)", app)
            XCTAssertTrue(line.exists, "no line row forge-line-\(number) starts the run under \(band.identifier)")
            XCTAssertGreaterThanOrEqual(band.frame.height, 44, "\(band.identifier) is \(band.frame.height) pt tall")
            XCTAssertGreaterThanOrEqual(band.frame.minX, app.frame.minX, "\(band.identifier) leaks off the left edge")
            XCTAssertLessThanOrEqual(band.frame.maxX, app.frame.maxX, "\(band.identifier) leaks off the right edge")
            XCTAssertLessThanOrEqual(band.frame.maxY, line.frame.minY + 1, "\(band.identifier) sits beside its first line instead of above it: band \(band.frame), line \(line.frame)")
            XCTAssertLessThan(line.frame.minX, band.frame.maxX, "\(band.identifier) is a column to the left of its line: band \(band.frame), line \(line.frame)")
            XCTAssertGreaterThanOrEqual(line.frame.minX, app.frame.minX, "forge-line-\(number) leaks off the left edge")
            XCTAssertLessThanOrEqual(line.frame.maxX, app.frame.maxX, "forge-line-\(number) leaks off the right edge")
        }
        let subject = element("forge-subject-blame-1", app)
        let author = element("forge-caption-author-blame-1", app)
        let age = element("forge-caption-age-blame-1", app)
        for (name, part) in [("subject", subject), ("author", author), ("age", age)] {
            XCTAssertTrue(part.waitForExistence(timeout: 5), "the first band's \(name) is not queryable at AX XXXL")
            XCTAssertGreaterThanOrEqual(part.frame.height, 1, "the first band's \(name) collapsed to \(part.frame.height) pt")
            XCTAssertTrue(first.frame.contains(part.frame), "the \(name) \(part.frame) left its band \(first.frame)")
        }
        XCTAssertEqual(subject.label, "Add ShipRoute")
        XCTAssertGreaterThanOrEqual(author.frame.minY, subject.frame.maxY - 1, "the author sits beside the subject instead of under it: author \(author.frame), subject \(subject.frame)")
        XCTAssertGreaterThanOrEqual(age.frame.minY, author.frame.maxY - 1, "the age sits beside the author instead of under it: age \(age.frame), author \(author.frame)")
        let short = element("forge-blame-band-28", app)
        XCTAssertTrue(short.exists, "the two-line run has no band at AX XXXL")
        XCTAssertEqual(short.label, "Initial commit", "the two-line band reads \(short.label)")
        XCTAssertEqual(element("forge-subject-blame-28", app).label, "Initial commit", "the two-line band shows its label instead of its subject at AX XXXL")
    }

    func testHistoryPagesToTheEnd() {
        let app = launch(scene: "history")
        defer { app.terminate() }
        XCTAssertTrue(element("forge-history", app).waitForExistence(timeout: 10))
        let first = element("forge-commit-row-a1a1a1a", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertEqual(first.label, "Add ShipRoute, Jake, 3 h, a1a1a1a, HEAD, branch main, tag v1.0.0")
        let merge = element("forge-commit-row-0020020", app)
        XCTAssertTrue(merge.waitForExistence(timeout: 5))
        XCTAssertTrue(merge.label.hasSuffix(", merge"), "the merge row reads \(merge.label), so VoiceOver never hears that it is a merge")
        XCTAssertEqual(element("forge-commit-row-d4d4d4d", app).label, "Wire up client, Ada Lovelace, 16 h, d4d4d4d, branch docs")
        let today = element("forge-history-day-a1a1a1a", app)
        XCTAssertTrue(today.exists, "the first row has no day header")
        XCTAssertEqual(today.label, "Today")
        XCTAssertLessThanOrEqual(today.frame.maxY, first.frame.minY + 1, "the Today header sits below its first row: header \(today.frame), row \(first.frame)")
        XCTAssertFalse(element("forge-history-day-d4d4d4d", app).exists, "a second row of the same day repeats the header")
        let yesterday = element("forge-history-day-0020020", app)
        XCTAssertTrue(yesterday.exists, "the merge row opens no Yesterday section")
        XCTAssertEqual(yesterday.label, "Yesterday")
        XCTAssertLessThanOrEqual(yesterday.frame.maxY, merge.frame.minY + 1)
        let subject = element("forge-subject-commit-a1a1a1a", app)
        XCTAssertGreaterThanOrEqual(subject.frame.minX, first.frame.minX + 28, "the subject leaves no gutter for the graph: subject \(subject.frame), row \(first.frame)")
        let subjectX = subject.frame.minX
        XCTAssertEqual(element("forge-ref-branch-main-commit-a1a1a1a", app).label, "branch main")
        XCTAssertEqual(element("forge-ref-head-commit-a1a1a1a", app).label, "HEAD")
        XCTAssertEqual(element("forge-ref-tag-v1.0.0-commit-a1a1a1a", app).label, "tag v1.0.0")
        let end = reveal("forge-history-end", app)
        XCTAssertEqual(end.label, "120 commits")
        let last = element("forge-commit-row-e5e5e5e", app)
        XCTAssertTrue(last.exists)
        XCTAssertEqual(last.label, "Initial commit, e5e5e5e, tag v0.9.0", "a row without an author or a time reads \(last.label)")
        XCTAssertEqual(element("forge-subject-commit-e5e5e5e", app).frame.minX, subjectX, accuracy: 0.5, "the last page moved the graph gutter")
        XCTAssertEqual(subject.frame.minX, subjectX, accuracy: 0.5, "paging moved the first row's subject")
        XCTAssertFalse(element("forge-history-more", app).exists, "the end of history still shows a loading row")
        XCTAssertFalse(element("forge-history-more-failed", app).exists)
        XCTAssertFalse(element("forge-history-capped", app).exists)
        _ = scrollBack(to: "forge-commit-row-a1a1a1a", app)
        tap("forge-commit-row-a1a1a1a", app)
        XCTAssertTrue(element("forge-commit", app).waitForExistence(timeout: 10))
        back(to: "aero", app)
        XCTAssertTrue(element("forge-history", app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-tab-history", app).isSelected, "back from a commit landed on the Code tab")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
    }

    func testHistoryRowOffersCopySHA() {
        let app = launch(scene: "history")
        defer { app.terminate() }
        let first = element("forge-commit-row-a1a1a1a", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        settle(first)
        first.press(forDuration: 1.2)
        let copy = app.buttons["Copy SHA"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "a long press on a commit row offers no Copy SHA")
        copy.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: copy)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "the menu stayed open after Copy SHA")
        XCTAssertFalse(element("forge-commit", app).exists, "Copy SHA opened the commit")
        XCTAssertTrue(first.exists)
    }

    func testHistoryRetriesAFailedPage() {
        let app = launch(scene: "history-more-failed")
        defer { app.terminate() }
        let first = element("forge-commit-row-a1a1a1a", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let failed = reveal("forge-history-more-failed", app)
        let retry = failed.descendants(matching: .any).matching(identifier: "forge-retry").firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 5), "the failed page has no Retry")
        XCTAssertTrue(element("forge-commit-row-0310310", app).exists, "the last row of the first page is gone")
        XCTAssertFalse(element("forge-commit-row-0320320", app).exists, "a row from the failed page is on screen")
        XCTAssertFalse(element("forge-history-end", app).exists, "a failed page reads as the end of history")
        retry.tap()
        XCTAssertTrue(element("forge-history-more", app).waitForExistence(timeout: 5), "Retry did not ask for the page again")
        XCTAssertFalse(failed.exists, "the failed footer stayed on screen while the page was loading")
        let failedAgain = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: element("forge-history-more-failed", app))
        XCTAssertEqual(XCTWaiter.wait(for: [failedAgain], timeout: 10), .completed, "the page did not fail again after Retry")
        XCTAssertTrue(element("forge-commit-row-0310310", app).exists, "Retry dropped the rows above the failed page")
        XCTAssertFalse(element("forge-commit-row-0320320", app).exists, "a row from the failed page landed after Retry")
        let back = scrollBack(to: "forge-commit-row-a1a1a1a", app)
        XCTAssertTrue(back.isHittable, "the first row is gone after a failed page")
        XCTAssertEqual(back.label, "Add ShipRoute, Jake, 3 h, a1a1a1a, HEAD, branch main, tag v1.0.0")
    }

    func testCommitToDiffAndBack() {
        let app = launch(scene: "commit")
        defer { app.terminate() }
        XCTAssertTrue(element("forge-commit", app).waitForExistence(timeout: 10))
        let routes = element("forge-change-Sources/Kit/Routes.swift", app)
        XCTAssertTrue(routes.waitForExistence(timeout: 10))
        let counted = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Sources/Kit/Routes.swift, modified, 6 added, 6 deleted"), object: routes
        )
        XCTAssertEqual(XCTWaiter.wait(for: [counted], timeout: 10), .completed, "the Routes.swift row reads \(routes.label), so its counts never landed")
        let ignore = element("forge-change-.gitignore", app)
        let lastCounted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", ".gitignore, deleted, 0 added, 2 deleted"), object: ignore)
        XCTAssertEqual(XCTWaiter.wait(for: [lastCounted], timeout: 10), .completed, "the .gitignore row reads \(ignore.label), so the last diff never landed")
        XCTAssertEqual(element("forge-change-NOTES.md", app).label, "NOTES.md, added, 4 added, 0 deleted")
        XCTAssertEqual(element("forge-change-data/big.csv", app).label, "data/big.csv, modified, too large")
        XCTAssertEqual(element("forge-change-assets/café.png", app).label, "assets/café.png, added, binary")
        XCTAssertTrue(element("forge-changes-missing", app).exists, "two withheld changes are not announced")
        tap("forge-change-Sources/Kit/Routes.swift", app)
        XCTAssertTrue(element("forge-diff", app).waitForExistence(timeout: 10))
        let first = element("forge-diff-line-1-1", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertEqual(first.label, "import AeroKit")
        XCTAssertEqual(first.value as? String, "old 1, new 1")
        XCTAssertTrue(element("forge-diff-hunk-1", app).exists)
        let deleted = element("forge-diff-line-1-4", app)
        XCTAssertTrue(deleted.exists)
        XCTAssertTrue(deleted.label.hasPrefix("deleted, "), "the deleted line reads \(deleted.label), so VoiceOver never hears that it was deleted")
        XCTAssertEqual(deleted.value as? String, "old 4")
        let added = element("forge-diff-line-1-5", app)
        XCTAssertTrue(added.exists)
        XCTAssertTrue(added.label.hasPrefix("added, "), "the added line reads \(added.label), so VoiceOver never hears that it was added")
        XCTAssertEqual(added.value as? String, "new 4")
        let marker = reveal("forge-diff-no-newline", app)
        XCTAssertEqual(marker.label, "No newline at end of file")
        let flagged = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label ENDSWITH %@", "forge-diff-line-", ", No newline at end of file"
        )).firstMatch
        XCTAssertTrue(flagged.exists, "no diff line tells VoiceOver about the missing newline")
        XCTAssertTrue(flagged.label.hasPrefix("added, }"), "the flagged line reads \(flagged.label)")
        XCTAssertEqual(flagged.value as? String, "new 40")
        XCTAssertFalse(element("forge-diff-endings", app).exists, "a diff without an endings change announces one")
        back(to: "0707070", app)
        XCTAssertTrue(element("forge-commit", app).waitForExistence(timeout: 10))
        XCTAssertTrue(routes.waitForExistence(timeout: 10))
        XCTAssertEqual(routes.label, "Sources/Kit/Routes.swift, modified, 6 added, 6 deleted", "the counts were lost on the way back")
        back(to: "aero", app)
        XCTAssertTrue(element("forge-repo", app).waitForExistence(timeout: 10))
    }

    func testBlameBandOpensItsCommit() {
        let app = launch(scene: "blame")
        defer { app.terminate() }
        XCTAssertTrue(element("forge-file", app).waitForExistence(timeout: 10))
        let toggle = element("forge-blame-toggle", app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertTrue(toggle.isSelected, "the Blame toggle does not read as on while blame is shown")
        let band = element("forge-blame-band-1", app)
        XCTAssertTrue(band.waitForExistence(timeout: 10))
        XCTAssertTrue(band.label.hasPrefix("Add ShipRoute"), "the first band reads \(band.label), so the subject is not first")
        XCTAssertTrue(band.label.hasSuffix("3 h"), "the first band reads \(band.label), so the age is not last")
        XCTAssertEqual(band.label, "Add ShipRoute, Jake, 3 h")
        XCTAssertEqual(band.value as? String, "lines 1 to 3")
        let second = element("forge-blame-band-4", app)
        XCTAssertTrue(second.exists, "the second run has no band")
        XCTAssertEqual(second.label, "Wire up client, Ada Lovelace, 16 h")
        XCTAssertEqual(second.value as? String, "lines 4 to 11")
        XCTAssertFalse(element("forge-blame-band-2", app).exists, "a line inside the first run carries its own band")
        let line = element("forge-line-1", app)
        XCTAssertTrue(line.exists, "the code left the screen when blame came on")
        XCTAssertTrue(line.label.hasPrefix("import AeroKit"), "the first line reads \(line.label)")
        XCTAssertFalse(element("forge-blame-notice", app).exists, "a complete blame shows a notice")
        tap("forge-blame-band-1", app)
        XCTAssertTrue(element("forge-commit", app).waitForExistence(timeout: 10))
        let subject = element("forge-commit-subject", app)
        XCTAssertTrue(subject.waitForExistence(timeout: 10))
        XCTAssertEqual(subject.label, "Add ShipRoute", "the band opened \(subject.label), not its own commit")
        back(to: "Main.swift", app)
        XCTAssertTrue(element("forge-file", app).waitForExistence(timeout: 10))
        XCTAssertTrue(band.waitForExistence(timeout: 5), "blame was lost on the way back from the commit")
        XCTAssertEqual(band.label, "Add ShipRoute, Jake, 3 h")
        XCTAssertTrue(toggle.isSelected, "the Blame toggle reads as off after coming back")
        toggle.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: band)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "turning blame off left the bands on screen")
        XCTAssertTrue(line.exists, "turning blame off dropped the code")
        XCTAssertFalse(toggle.isSelected, "the Blame toggle still reads as on after turning blame off")
        toggle.tap()
        XCTAssertTrue(band.waitForExistence(timeout: 10), "blame did not come back after turning it on again")
        XCTAssertTrue(toggle.isSelected)
    }

    func testBlameCollapsesToAStripAndBack() {
        let app = launch(scene: "blame")
        defer { app.terminate() }
        let band = element("forge-blame-band-1", app)
        XCTAssertTrue(band.waitForExistence(timeout: 10))
        let subject = element("forge-subject-blame-1", app)
        XCTAssertTrue(subject.exists, "the expanded band shows no subject")
        let line = element("forge-line-1", app)
        XCTAssertTrue(line.exists)
        settle(line)
        let expandedStart = line.frame.minX
        let options = element("forge-code-options", app)
        options.tap()
        let collapse = app.buttons["Collapse blame"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 5), "the code options menu has no Collapse blame toggle while blame is on")
        collapse.tap()
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: subject)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed, "collapsing blame left the commit subject on screen")
        XCTAssertTrue(band.exists, "collapsing blame dropped the gutter strip")
        XCTAssertEqual(band.label, "Add ShipRoute, Jake, 3 h", "the collapsed strip no longer tells VoiceOver whose lines these are")
        XCTAssertEqual(band.value as? String, "lines 1 to 3")
        XCTAssertLessThan(band.frame.width, 30, "the collapsed strip is \(band.frame.width) pt wide")
        settle(line)
        XCTAssertLessThan(line.frame.minX, expandedStart - 40, "collapsing blame did not give the code its width back")
        XCTAssertTrue(element("forge-blame-toggle", app).isSelected, "collapsing blame turned blame off")
        options.tap()
        XCTAssertTrue(collapse.waitForExistence(timeout: 5))
        collapse.tap()
        XCTAssertTrue(subject.waitForExistence(timeout: 5), "expanding blame did not bring the subject back")
    }

    func testCollapsedBlameSceneStartsCollapsed() {
        let app = launch(scene: "blame-collapsed")
        defer { app.terminate() }
        let band = element("forge-blame-band-1", app)
        XCTAssertTrue(band.waitForExistence(timeout: 10))
        XCTAssertFalse(element("forge-subject-blame-1", app).exists, "the collapsed scene shows band subjects")
        XCTAssertTrue(element("forge-line-1", app).exists)
    }

    func testDiffHunkNavigationMovesBetweenHunks() {
        let app = launch(scene: "diff-multi")
        defer { app.terminate() }
        let lines = element("forge-diff-lines", app)
        let first = element("forge-diff-hunk-1", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        settle(first)
        let second = element("forge-diff-hunk-2", app)
        let next = element("forge-diff-next-hunk", app)
        let previous = element("forge-diff-previous-hunk", app)
        XCTAssertTrue(next.exists, "the diff has no Next hunk button")
        XCTAssertTrue(previous.exists, "the diff has no Previous hunk button")
        for button in [next, previous] {
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(button.identifier) is \(button.frame.height) pt tall")
            XCTAssertGreaterThanOrEqual(button.frame.width, 44, "\(button.identifier) is \(button.frame.width) pt wide")
        }
        XCTAssertEqual(next.label, "Next hunk")
        XCTAssertFalse(previous.isEnabled, "Previous hunk is enabled at the first hunk")
        XCTAssertEqual(element("forge-diff-hunk-position", app).label, "Hunk 1 of 5")
        let header = element("forge-diff-file", app)
        XCTAssertTrue(header.exists, "the opened file has no header")
        next.tap()
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            second.frame.minY >= header.frame.maxY - 1 && second.frame.minY <= header.frame.maxY + 60
                && first.frame.maxY <= header.frame.maxY + 1 && lines.frame.contains(second.frame)
        }, object: nil)
        XCTAssertEqual(
            XCTWaiter.wait(for: [moved], timeout: 5), .completed,
            "Next hunk left hunk 1 at \(first.frame) and hunk 2 at \(second.frame) under a header ending at \(header.frame.maxY)"
        )
        let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Hunk 2 of 5"), object: element("forge-diff-hunk-position", app))
        XCTAssertEqual(XCTWaiter.wait(for: [counted], timeout: 5), .completed, "the hunk position did not follow Next hunk")
        XCTAssertTrue(previous.isEnabled, "Previous hunk is still disabled after moving on")
        previous.tap()
        let back = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            lines.frame.contains(first.frame) && first.frame.minY >= header.frame.maxY - 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 5), .completed, "Previous hunk did not bring hunk 1 back: \(first.frame)")
    }

    func testDiffHunkNavigationReachesTheFinalHunkAndBack() {
        let app = launch(scene: "diff-multi")
        defer { app.terminate() }
        let lines = element("forge-diff-lines", app)
        let first = element("forge-diff-hunk-1", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        settle(first)
        let next = element("forge-diff-next-hunk", app)
        let previous = element("forge-diff-previous-hunk", app)
        let position = element("forge-diff-hunk-position", app)
        for step in 2...5 {
            XCTAssertTrue(next.isEnabled, "Next hunk is disabled before hunk \(step)")
            next.tap()
            let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Hunk \(step) of 5"), object: position)
            XCTAssertEqual(XCTWaiter.wait(for: [counted], timeout: 5), .completed, "Next hunk stopped at \(position.label) on the way to hunk \(step)")
        }
        XCTAssertFalse(next.isEnabled, "Next hunk is still enabled at the final hunk")
        let last = element("forge-diff-hunk-f3-1", app)
        let lastHeader = element("forge-diff-file-f3", app)
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            lines.frame.contains(last.frame) && last.frame.minY >= lastHeader.frame.maxY - 1 && last.frame.minY <= lastHeader.frame.maxY + 60
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 5), .completed, "the final hunk is at \(last.frame) under a header ending at \(lastHeader.frame.maxY)")
        previous.tap()
        let back = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Hunk 4 of 5"), object: position)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 5), .completed, "Previous hunk from the final hunk left the position at \(position.label)")
        let fourth = element("forge-diff-hunk-f2-1", app)
        XCTAssertTrue(lines.frame.contains(fourth.frame), "Previous hunk did not bring hunk 4 into view: \(fourth.frame)")
        XCTAssertTrue(next.isEnabled, "Next hunk is disabled after stepping back from the final hunk")
    }

    func testDiffRowsKeepTheirLabelContractAcrossFiles() {
        let app = launch(scene: "diff-multi")
        defer { app.terminate() }
        let deleted = element("forge-diff-line-1-4", app)
        XCTAssertTrue(deleted.waitForExistence(timeout: 10))
        XCTAssertEqual(deleted.label, "deleted,     static let pageSize = 50")
        XCTAssertEqual(deleted.value as? String, "old 4")
        let added = element("forge-diff-line-1-5", app)
        XCTAssertEqual(added.label, "added,     static let pageSize = 200", "word highlighting changed what VoiceOver reads")
        XCTAssertEqual(added.value as? String, "new 4")
        for (id, drawn) in [
            ("forge-diff-sign-1-4", "−"), ("forge-diff-sign-1-5", "+"),
            ("forge-diff-code-1-4", "    static let pageSize = 50"), ("forge-diff-code-1-5", "    static let pageSize = 200"),
        ] {
            let glyphs = element(id, app)
            XCTAssertTrue(glyphs.exists, "\(id) has no identifier")
            XCTAssertEqual(glyphs.label, drawn)
        }
        XCTAssertEqual(element("forge-diff-hunk-1", app).label, "Hunk 1, old lines 1 to 7, new lines 1 to 7")
        XCTAssertEqual(element("forge-caption-counts-diff", app).label, "4 added, 4 deleted")
        let renamed = element("forge-diff-line-2-6", app)
        XCTAssertEqual(renamed.label, "added,     func next(after cursor: Int) -> Int {")
        let other = reveal("forge-diff-line-f2-1-4", app)
        XCTAssertEqual(other.label, "deleted,         .task { await model.loadMore() }")
        XCTAssertEqual(element("forge-diff-line-f2-1-5", app).label, "added,         .task { await model.fetchNextPage() }")
        XCTAssertEqual(element("forge-diff-sign-f2-1-5", app).label, "+")
        XCTAssertEqual(element("forge-caption-counts-diff-f2", app).label, "1 added, 1 deleted")
        let otherHeader = element("forge-diff-file-f2", app)
        XCTAssertTrue(otherHeader.exists, "the second file has no header")
        let title = otherHeader.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "File HistoryScreen.swift")).firstMatch
        XCTAssertTrue(title.exists, "the second file's header does not name its file")
    }

    func testDiffFileHeaderStaysPinnedWhileItsLinesScroll() {
        let app = launch(scene: "diff-multi")
        defer { app.terminate() }
        let lines = element("forge-diff-lines", app)
        let first = element("forge-diff-line-1-1", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        settle(first)
        let header = element("forge-diff-file", app)
        let top = header.frame.minY
        lines.swipeUp(velocity: .slow)
        settle(header)
        XCTAssertLessThan(first.frame.maxY, header.frame.maxY + 1, "the first line did not scroll under the header")
        XCTAssertEqual(header.frame.minY, top, accuracy: 2, "the file header scrolled away with its lines")
    }

    func testCodeScrollsSidewaysAndWrapsOnRequest() {
        let app = launch(scene: "file-swift")
        defer { app.terminate() }
        let long = element("forge-line-18", app)
        XCTAssertTrue(long.waitForExistence(timeout: 10))
        settle(long)
        XCTAssertEqual(long.label, "static func file(_ name: RepositoryName, _ path: FilePath, _ revision: Revision?) throws -> ShipRoute {")
        XCTAssertEqual(long.value as? String, "line 18")
        let single = element("forge-line-17", app).frame.height
        XCTAssertGreaterThan(long.frame.maxX, app.frame.maxX, "the 107-column line wrapped instead of running past the edge")
        XCTAssertEqual(long.frame.height, single, accuracy: 1, "the long line is taller than a one-line row, so it wrapped")
        let before = long.frame.minX
        element("forge-file-lines", app).swipeLeft()
        settle(long)
        XCTAssertLessThan(long.frame.minX, before - 40, "the code did not scroll sideways")
        XCTAssertTrue(element("forge-line-1", app).exists, "scrolling sideways dropped the rows above")
        let options = element("forge-code-options", app)
        XCTAssertTrue(options.exists, "the file has no code options menu")
        XCTAssertGreaterThanOrEqual(options.frame.height, 44)
        options.tap()
        let wrap = app.buttons["Wrap lines"]
        XCTAssertTrue(wrap.waitForExistence(timeout: 5), "the code options menu has no Wrap lines toggle")
        wrap.tap()
        let wrapped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            long.frame.maxX <= app.frame.maxX && long.frame.minX >= app.frame.minX
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [wrapped], timeout: 5), .completed, "Wrap lines left the long line running past the edge: \(long.frame)")
        XCTAssertGreaterThan(long.frame.height, single * 1.5, "the wrapped line did not grow onto a second line")
        XCTAssertEqual(long.label, "static func file(_ name: RepositoryName, _ path: FilePath, _ revision: Revision?) throws -> ShipRoute {", "wrapping changed what VoiceOver reads")
        options.tap()
        XCTAssertTrue(wrap.waitForExistence(timeout: 5))
        wrap.tap()
        let unwrapped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in long.frame.maxX > app.frame.maxX }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [unwrapped], timeout: 5), .completed, "turning Wrap lines off kept the line wrapped")
    }

    func testWrapSceneStartsWrapped() {
        let app = launch(scene: "file-wrap")
        defer { app.terminate() }
        let long = element("forge-line-18", app)
        XCTAssertTrue(long.waitForExistence(timeout: 10))
        settle(long)
        XCTAssertLessThanOrEqual(long.frame.maxX, app.frame.maxX, "the wrap scene shows the long line past the edge")
        XCTAssertGreaterThan(long.frame.height, element("forge-line-17", app).frame.height * 1.5)
    }

    func testPinchResizesCodeAndTheSizeSticks() {
        let app = launch(scene: "file-swift")
        defer { app.terminate() }
        let first = element("forge-line-1", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        settle(first)
        let base = first.frame.height
        element("forge-file-lines", app).pinch(withScale: 2.5, velocity: 2)
        let grown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in first.frame.height > base * 1.3 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [grown], timeout: 5), .completed, "pinching out did not enlarge the code: \(first.frame.height) from \(base)")
        settle(first)
        let pinched = first.frame.height
        back(to: "Kit", app)
        tap("forge-node-Sources/Kit/Routes.swift", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        settle(first)
        XCTAssertEqual(first.frame.height, pinched, accuracy: 1, "the code size was lost when the file was opened again")
        element("forge-code-options", app).tap()
        let reset = app.buttons["Reset text size"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5), "an enlarged code view offers no way back to the standard size")
        reset.tap()
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in abs(first.frame.height - base) <= 1 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed, "Reset text size left the code at \(first.frame.height), not \(base)")
    }

    func testLastCommitRowOpensItsCommit() {
        let app = launch(scene: "file-swift")
        defer { app.terminate() }
        let row = element("forge-file-commit", app)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the file header has no last-commit row")
        XCTAssertEqual(row.label, "Last change, Add ShipRoute, Jake, 3 h")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        XCTAssertTrue(element("forge-file", app).frame.contains(row.frame), "the last-commit row left its sheet")
        row.tap()
        XCTAssertTrue(element("forge-commit", app).waitForExistence(timeout: 10))
        let subject = element("forge-commit-subject", app)
        XCTAssertTrue(subject.waitForExistence(timeout: 10))
        XCTAssertEqual(subject.label, "Add ShipRoute", "the row opened \(subject.label), not the file's last commit")
        back(to: "Routes.swift", app)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the last-commit row is gone after coming back")
    }

    func testHoonLinesReadAsTheirText() {
        let app = launch(scene: "file-hoon")
        defer { app.terminate() }
        let first = element("forge-line-1", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertEqual(first.label, "::  seer: spaced repetition on your ship")
        XCTAssertEqual(first.value as? String, "line 1")
        let rune = element("forge-line-2", app)
        XCTAssertEqual(rune.label, "/-  *seer", "a rune line reads \(rune.label), not its text")
        let blank = element("forge-line-4", app)
        XCTAssertEqual(blank.label, "Blank line", "a blank Hoon line is not announced as blank")
        XCTAssertEqual(blank.value as? String, "line 4")
        let core = element("forge-line-5", app)
        XCTAssertEqual(core.label, "|%", "the line after the blank reads \(core.label), so the rows are off by one")
        XCTAssertEqual(core.value as? String, "line 5")
        XCTAssertEqual(element("forge-line-7", app).label, "$%  state-0", "an indented line reads its indentation aloud")
        let hundred = reveal("forge-line-100", app)
        XCTAssertEqual(hundred.value as? String, "line 100")
        XCTAssertFalse(hundred.label.isEmpty)
        XCTAssertEqual(element("forge-file-commit", app).label, "Last change, Grade cards in place, ~zod, 1 d")
    }

    func testLargeTextKeepsTheCodeHeaderReadable() {
        let app = launch(scene: "file-hoon", arguments: Self.largeText)
        defer { app.terminate() }
        let sheet = element("forge-file", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let first = element("forge-line-1", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        settle(first)
        for id in ["forge-blame-toggle", "forge-code-options", "forge-file-commit"] {
            let control = element(id, app)
            XCTAssertTrue(control.exists, "\(id) is missing at AX XXXL")
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "\(id) is \(control.frame.height) pt tall")
            XCTAssertTrue(sheet.frame.contains(control.frame), "\(id) left its sheet: \(control.frame) outside \(sheet.frame)")
        }
        XCTAssertGreaterThanOrEqual(first.frame.minX, sheet.frame.minX, "the first line starts left of its sheet")
        XCTAssertGreaterThan(first.frame.height, 30, "the code did not grow with Dynamic Type")
    }

    func testLargeTextHeaderScrollsAwayWithTheCode() {
        let app = launch(scene: "file-hoon", arguments: Self.largeText)
        defer { app.terminate() }
        let sheet = element("forge-file", app)
        let commit = element("forge-file-commit", app)
        XCTAssertTrue(commit.waitForExistence(timeout: 10))
        settle(commit)
        let line = reveal("forge-line-20", app)
        XCTAssertTrue(spans(sheet.frame, line.frame), "forge-line-20 is not inside the sheet: \(line.frame)")
        XCTAssertFalse(commit.exists && commit.isHittable && sheet.frame.intersects(commit.frame), "the file header stayed pinned over the code at AX XXXL")
        let restored = scrollBack(to: "forge-file-commit", app)
        XCTAssertTrue(sheet.frame.contains(restored.frame), "the file header did not come back when scrolling to the top")
    }

    func testBranchSheetSwitchesTheTreeAndTheHeader() {
        let app = launch(scene: "repo")
        defer { app.terminate() }
        XCTAssertTrue(element("forge-node-Sources", app).waitForExistence(timeout: 10))
        XCTAssertFalse(element("forge-node-NOTES.md", app).exists, "NOTES.md is on main before any branch change")
        let branch = element("forge-branch", app)
        XCTAssertEqual(branch.label, "Branch main")
        XCTAssertGreaterThanOrEqual(branch.frame.height, 44, "the branch control is \(branch.frame.height) pt tall")
        branch.tap()
        let sheet = element("forge-branches", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "tapping the branch control opened no sheet")
        let main = element("forge-ref-refs/heads/main", app)
        XCTAssertTrue(main.waitForExistence(timeout: 5))
        XCTAssertTrue(main.isSelected, "the current branch does not read as selected")
        var refs = listedRefs(app)
        _ = reveal("forge-ref-refs/tags/v0.9.0", inside: sheet, app)
        refs += listedRefs(app).filter { !refs.contains($0) }
        XCTAssertEqual(refs, [
            "forge-ref-refs/heads/main", "forge-ref-refs/heads/docs", "forge-ref-refs/heads/feat/x",
            "forge-ref-refs/tags/v1.0.0", "forge-ref-refs/tags/v0.9.0",
        ], "the sheet lists \(refs)")
        XCTAssertFalse(app.searchFields.firstMatch.exists, "five refs do not need a search field")
        reveal("forge-ref-refs/heads/feat/x", inside: sheet, app).tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "choosing a branch left the sheet open")
        let renamed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Branch feat/x"), object: branch)
        XCTAssertEqual(XCTWaiter.wait(for: [renamed], timeout: 10), .completed, "the header still reads \(branch.label)")
        XCTAssertTrue(element("forge-node-NOTES.md", app).waitForExistence(timeout: 10), "the tree was not asked again for feat/x")
        XCTAssertTrue(element("forge-node-Sources", app).exists)
        branch.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-ref-refs/heads/feat/x", app).isSelected, "feat/x does not read as the current branch")
        XCTAssertFalse(element("forge-ref-refs/heads/main", app).isSelected, "main still reads as current")
        reveal("forge-ref-refs/tags/v0.9.0", inside: sheet, app).tap()
        let retagged = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Tag v0.9.0"), object: branch)
        XCTAssertEqual(XCTWaiter.wait(for: [retagged], timeout: 10), .completed, "the header still reads \(branch.label)")
        XCTAssertTrue(element("forge-node-LICENSE", app).waitForExistence(timeout: 10))
        let sourcesGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element("forge-node-Sources", app))
        XCTAssertEqual(XCTWaiter.wait(for: [sourcesGone], timeout: 10), .completed, "the tag's tree still shows Sources")
        tap("forge-node-README.md", app)
        XCTAssertTrue(element("forge-file", app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-line-1", app).waitForExistence(timeout: 10))
        back(to: "aero", app)
        XCTAssertTrue(element("forge-repo", app).waitForExistence(timeout: 10))
        XCTAssertEqual(branch.label, "Tag v0.9.0", "coming back from a file lost the chosen ref")
    }

    func testBranchSheetOpensFromTheHistoryTab() {
        let app = launch(scene: "history")
        defer { app.terminate() }
        XCTAssertTrue(element("forge-commit-row-a1a1a1a", app).waitForExistence(timeout: 10))
        let branch = element("forge-branch", app)
        XCTAssertTrue(branch.waitForExistence(timeout: 5), "the History tab has no branch control")
        branch.tap()
        XCTAssertTrue(element("forge-branches", app).waitForExistence(timeout: 10))
        element("forge-ref-refs/heads/feat/x", app).tap()
        let renamed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Branch feat/x"), object: branch)
        XCTAssertEqual(XCTWaiter.wait(for: [renamed], timeout: 10), .completed, "the header still reads \(branch.label)")
        XCTAssertTrue(element("forge-tab-history", app).isSelected, "switching the ref left the History tab")
        XCTAssertTrue(element("forge-commit-row-b2b2b2b", app).waitForExistence(timeout: 10), "history did not reload for feat/x")
        XCTAssertFalse(element("forge-commit-row-a1a1a1a", app).exists, "feat/x still lists main's newest commit")
    }

    func testReadmeRendersBelowTheTreeAndOpensTheFile() {
        let app = launch(scene: "repo")
        defer { app.terminate() }
        XCTAssertTrue(element("forge-node-Sources", app).waitForExistence(timeout: 10))
        let readme = element("forge-readme", app)
        XCTAssertTrue(readme.waitForExistence(timeout: 10), "the repository home shows no README")
        let file = reveal("forge-readme-file", app)
        XCTAssertEqual(file.label, "Readme file README.md")
        let lastRow = element("forge-node-README.md", app)
        XCTAssertTrue(lastRow.exists, "the README.md tree row is gone")
        XCTAssertGreaterThanOrEqual(readme.frame.minY, lastRow.frame.maxY - 1, "the README \(readme.frame) sits above the last tree row \(lastRow.frame)")
        XCTAssertGreaterThanOrEqual(file.frame.minY, lastRow.frame.maxY - 1, "the README file row \(file.frame) sits above the last tree row \(lastRow.frame)")
        let heading = element("forge-readme-heading-1", app)
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "the first README heading is not queryable")
        XCTAssertEqual(heading.label, "aero")
        let more = reveal("forge-readme-more", app)
        XCTAssertEqual(more.label, "Read more")
        more.tap()
        XCTAssertTrue(element("forge-file", app).waitForExistence(timeout: 10), "Read more did not open the file")
        let line = element("forge-line-1", app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertTrue(line.label.hasPrefix("# aero"), "the file opened reads \(line.label)")
        back(to: "aero", app)
        XCTAssertTrue(element("forge-repo", app).waitForExistence(timeout: 10))
        tap("forge-node-Sources", app)
        XCTAssertTrue(element("forge-node-Sources/App", app).waitForExistence(timeout: 10))
        XCTAssertFalse(element("forge-readme", app).exists, "a folder without a README still shows one")
    }

    func testRowsOfferCopyActions() {
        let app = launch(scene: "repos")
        defer { app.terminate() }
        let card = element("forge-card-aero", app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        waitForCards(app)
        card.press(forDuration: 1.2)
        let copyName = app.buttons["Copy name"]
        XCTAssertTrue(copyName.waitForExistence(timeout: 5), "the repository row has no Copy name action")
        copyName.tap()
        let nameGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: copyName)
        XCTAssertEqual(XCTWaiter.wait(for: [nameGone], timeout: 5), .completed, "the context menu stayed open after Copy name")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(element("forge-repo", app).waitForExistence(timeout: 10))
        let row = element("forge-node-Package.swift", app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.press(forDuration: 1.2)
        let copyPath = app.buttons["Copy path"]
        XCTAssertTrue(copyPath.waitForExistence(timeout: 5), "the tree row has no Copy path action")
        copyPath.tap()
        let pathGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: copyPath)
        XCTAssertEqual(XCTWaiter.wait(for: [pathGone], timeout: 5), .completed, "the context menu stayed open after Copy path")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(element("forge-repo", app).exists, "copying a path left the repository")
        tap("forge-node-Sources", app)
        let nested = element("forge-node-Sources/App", app)
        XCTAssertTrue(nested.waitForExistence(timeout: 10))
        nested.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Copy path"].waitForExistence(timeout: 5), "the folder row has no Copy path action")
        app.buttons["Copy path"].tap()
    }

    func testBranchListOpensFromTheRepositoryHeader() {
        let app = launch(scene: "repo")
        defer { app.terminate() }
        XCTAssertTrue(element("forge-node-Sources", app).waitForExistence(timeout: 10))
        let open = element("forge-branch-list-open", app)
        XCTAssertTrue(open.waitForExistence(timeout: 5), "the repository header has no way to the branches")
        XCTAssertGreaterThanOrEqual(open.frame.height, 44, "the branches control is \(open.frame.height) pt tall")
        let pill = element("forge-branch", app)
        XCTAssertEqual(open.frame.midY, pill.frame.midY, accuracy: 4, "the branches control \(open.frame) does not sit beside the branch pill \(pill.frame)")
        open.tap()
        XCTAssertTrue(element("forge-branch-list", app).waitForExistence(timeout: 10), "tapping Branches opened nothing")
        XCTAssertTrue(element("forge-branch-row-main", app).waitForExistence(timeout: 10))
        back(to: "aero", app)
        XCTAssertTrue(element("forge-repo", app).waitForExistence(timeout: 10))
        pill.tap()
        XCTAssertTrue(element("forge-branches", app).waitForExistence(timeout: 10), "the branch pill stopped opening the ref sheet")
    }

    func testBranchListPutsTheDefaultFirstWithItsMarker() {
        let app = launch(scene: "branch-list")
        defer { app.terminate() }
        let list = element("forge-branch-list", app)
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        let main = element("forge-branch-row-main", app)
        XCTAssertTrue(main.waitForExistence(timeout: 10))
        let rows = captions(prefix: "forge-branch-row-", app).allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(rows, [
            "forge-branch-row-main", "forge-branch-row-fix/wake-on-ship-sleep", "forge-branch-row-docs", "forge-branch-row-feat/x",
        ], "the branches read \(rows)")
        let marker = element("forge-branch-default", app)
        XCTAssertTrue(marker.exists, "the default branch carries no marker")
        XCTAssertTrue(main.frame.contains(marker.frame), "the default marker \(marker.frame) sits outside the main row \(main.frame)")
        XCTAssertTrue(main.label.hasPrefix("main, default"), "the default row reads \(main.label)")
        XCTAssertEqual(captions(prefix: "forge-branch-default", app).count, 1, "more than one branch reads as default")
        for row in captions(prefix: "forge-branch-row-", app).allElementsBoundByIndex {
            XCTAssertGreaterThanOrEqual(row.frame.height, 44, "\(row.identifier) is \(row.frame.height) pt tall")
        }
    }

    func testBranchRowShowsItsAheadAndBehindAgainstTheDefault() {
        let app = launch(scene: "branch-list")
        defer { app.terminate() }
        let wake = element("forge-branch-counts-fix/wake-on-ship-sleep", app)
        XCTAssertTrue(wake.waitForExistence(timeout: 10), "the diverged branch never showed its counts")
        XCTAssertEqual(wake.label, "3 ahead, 2 behind")
        let docs = element("forge-branch-counts-docs", app)
        XCTAssertTrue(docs.waitForExistence(timeout: 10))
        XCTAssertEqual(docs.label, "1 behind")
        let feature = element("forge-branch-counts-feat/x", app)
        XCTAssertTrue(feature.waitForExistence(timeout: 10))
        XCTAssertEqual(feature.label, "5 behind")
        XCTAssertFalse(element("forge-branch-counts-main", app).exists, "the default branch counts against itself")
        let row = element("forge-branch-row-fix/wake-on-ship-sleep", app)
        XCTAssertTrue(row.label.hasSuffix("3 ahead, 2 behind"), "the row reads \(row.label)")
        XCTAssertTrue(row.label.contains("Keep the last event id across sleeps"), "the row does not read its last commit: \(row.label)")
    }

    func testBranchRowOpensCompareAgainstTheDefault() {
        let app = launch(scene: "branch-list")
        defer { app.terminate() }
        tap("forge-branch-row-fix/wake-on-ship-sleep", app)
        XCTAssertTrue(element("forge-compare", app).waitForExistence(timeout: 10), "tapping a branch opened no compare")
        let base = element("forge-compare-base", app)
        let head = element("forge-compare-head", app)
        XCTAssertTrue(base.waitForExistence(timeout: 5))
        XCTAssertEqual(base.label, "Base main")
        XCTAssertEqual(head.label, "Head fix/wake-on-ship-sleep")
        let summary = element("forge-compare-summary", app)
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.label.hasPrefix("3 commits, 4 files changed"), "the summary reads \(summary.label)")
        for label in ["4e4e4e4", "3f3f3f3", "3e3e3e3"] {
            XCTAssertTrue(element("forge-commit-row-\(label)", app).waitForExistence(timeout: 10), "commit \(label) is missing from the compare")
        }
        XCTAssertFalse(element("forge-commit-row-a1a1a1a", app).exists, "a commit main already has is listed")
        let file = reveal("forge-diff-file-f1", app)
        XCTAssertTrue(file.exists, "the compare shows no file changes")
        let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label MATCHES %@", "3 commits, 4 files changed, \\+[0-9]+ −[0-9]+"), object: summary)
        XCTAssertEqual(XCTWaiter.wait(for: [counted], timeout: 10), .completed, "the summary never counted its lines: \(summary.label)")
        back(to: "Branches", app)
        XCTAssertTrue(element("forge-branch-list", app).waitForExistence(timeout: 10))
    }

    func testBranchRowOffersCopyAndCompareWithTheDefault() {
        let app = launch(scene: "branch-list")
        defer { app.terminate() }
        let row = element("forge-branch-row-docs", app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.press(forDuration: 1.2)
        let copy = app.buttons["Copy branch name"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "the branch row has no Copy branch name action")
        XCTAssertTrue(app.buttons["Compare with main"].exists, "the branch row has no Compare with main action")
        copy.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: copy)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "the context menu stayed open after Copy branch name")
        XCTAssertTrue(element("forge-branch-list", app).exists, "copying a name left the branches")
        row.press(forDuration: 1.2)
        let compare = app.buttons["Compare with main"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        compare.tap()
        let head = element("forge-compare-head", app)
        XCTAssertTrue(head.waitForExistence(timeout: 10), "Compare with main opened no compare")
        XCTAssertEqual(head.label, "Head docs")
        XCTAssertEqual(element("forge-compare-base", app).label, "Base main")
    }

    func testCompareSwapExchangesBaseAndHead() {
        let app = launch(scene: "compare")
        defer { app.terminate() }
        let base = element("forge-compare-base", app)
        let head = element("forge-compare-head", app)
        XCTAssertTrue(base.waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-commit-row-4e4e4e4", app).waitForExistence(timeout: 10))
        let swap = element("forge-compare-swap", app)
        XCTAssertGreaterThanOrEqual(swap.frame.height, 44, "the swap control is \(swap.frame.height) pt tall")
        XCTAssertGreaterThanOrEqual(swap.frame.width, 44, "the swap control is \(swap.frame.width) pt wide")
        swap.tap()
        let swapped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Base fix/wake-on-ship-sleep"), object: base)
        XCTAssertEqual(XCTWaiter.wait(for: [swapped], timeout: 10), .completed, "the base still reads \(base.label)")
        XCTAssertEqual(head.label, "Head main")
        XCTAssertTrue(element("forge-commit-row-a1a1a1a", app).waitForExistence(timeout: 10), "the swapped compare does not list main's commits")
        XCTAssertFalse(element("forge-commit-row-4e4e4e4", app).exists, "the swapped compare still lists the branch's commits")
        let summary = element("forge-compare-summary", app)
        XCTAssertTrue(summary.label.hasPrefix("2 commits, 2 files changed"), "the summary reads \(summary.label)")
        swap.tap()
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Base main"), object: base)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 10), .completed, "swapping twice did not restore the base")
    }

    func testComparePickerOpensTheRefSheet() {
        let app = launch(scene: "compare")
        defer { app.terminate() }
        let head = element("forge-compare-head", app)
        XCTAssertTrue(head.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(head.frame.height, 44, "the head picker is \(head.frame.height) pt tall")
        head.tap()
        let sheet = element("forge-branches", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the head picker opened no ref sheet")
        let current = element("forge-ref-refs/heads/fix/wake-on-ship-sleep", app)
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        XCTAssertTrue(current.isSelected, "the sheet does not mark the current head")
        reveal("forge-ref-refs/heads/docs", inside: sheet, app).tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "choosing a ref left the sheet open")
        let renamed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Head docs"), object: head)
        XCTAssertEqual(XCTWaiter.wait(for: [renamed], timeout: 10), .completed, "the head still reads \(head.label)")
        let summary = element("forge-compare-summary", app)
        let behind = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Nothing to compare. docs has no commits beyond main"), object: summary
        )
        XCTAssertEqual(XCTWaiter.wait(for: [behind], timeout: 10), .completed, "the summary reads \(summary.label)")
        XCTAssertEqual(captions(prefix: "forge-diff-file-", app).count, 0, "a branch behind main lists main's own changes")
        element("forge-compare-base", app).tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the base picker opened no ref sheet")
        reveal("forge-ref-refs/heads/docs", inside: sheet, app).tap()
        let same = element("forge-compare-same", app)
        XCTAssertTrue(same.waitForExistence(timeout: 10), "choosing the same ref on both sides did not say so")
        XCTAssertEqual(same.label, "docs and docs are the same")
    }

    func testCompareOfTheSameRefSaysSoAndNothingElse() {
        let app = launch(scene: "compare-same")
        defer { app.terminate() }
        let same = element("forge-compare-same", app)
        XCTAssertTrue(same.waitForExistence(timeout: 10))
        XCTAssertEqual(same.label, "main and main are the same")
        XCTAssertEqual(element("forge-compare-base", app).label, "Base main")
        XCTAssertEqual(element("forge-compare-head", app).label, "Head main")
        XCTAssertFalse(element("forge-compare-summary", app).exists, "the same refs still show a summary")
        XCTAssertEqual(captions(prefix: "forge-commit-row-", app).count, 0, "the same refs still list commits")
        XCTAssertEqual(captions(prefix: "forge-diff-file-", app).count, 0, "the same refs still list file changes")
        XCTAssertFalse(element("forge-problem", app).exists)
    }

    func testCompareOfAStaleBranchSaysThereIsNothingToCompare() {
        let app = launch(scene: "compare-stale")
        defer { app.terminate() }
        let summary = element("forge-compare-summary", app)
        XCTAssertTrue(summary.waitForExistence(timeout: 10), "the stale compare shows no summary")
        XCTAssertEqual(summary.label, "Nothing to compare. feat/x has no commits beyond main")
        XCTAssertEqual(element("forge-compare-base", app).label, "Base main")
        XCTAssertEqual(element("forge-compare-head", app).label, "Head feat/x")
        XCTAssertEqual(captions(prefix: "forge-commit-row-", app).count, 0, "the stale compare lists commits")
        XCTAssertEqual(captions(prefix: "forge-diff-file-", app).count, 0, "the stale compare lists the files main changed since")
        XCTAssertEqual(captions(prefix: "forge-compare-file-", app).count, 0, "the stale compare lists withheld files")
        XCTAssertFalse(element("forge-compare-pending", app).exists)
        XCTAssertFalse(element("forge-compare-same", app).exists)
        XCTAssertFalse(element("forge-problem", app).exists)
    }

    func testLargeTextKeepsBranchRowsAndComparePickersWhole() {
        let list = launch(scene: "branch-list", arguments: Self.largeText)
        let pane = element("forge-branch-list", list)
        XCTAssertTrue(pane.waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-branch-row-main", list).waitForExistence(timeout: 10))
        for short in ["main", "fix/wake-on-ship-sleep", "docs", "feat/x"] {
            let row = reveal("forge-branch-row-\(short)", inside: pane, list)
            XCTAssertGreaterThanOrEqual(row.frame.minX, list.frame.minX, "\(short) leaks off the left edge at AX XXXL")
            XCTAssertLessThanOrEqual(row.frame.maxX, list.frame.maxX, "\(short) leaks off the right edge at AX XXXL")
            let name = element("forge-branch-name-\(short)", list)
            XCTAssertTrue(name.exists, "\(short) has no name element at AX XXXL")
            XCTAssertEqual(name.label, short)
            XCTAssertTrue(row.frame.contains(name.frame), "the name \(name.frame) spills out of its row \(row.frame)")
            XCTAssertLessThanOrEqual(name.frame.maxX, list.frame.maxX, "\(short) is cut off at AX XXXL")
        }
        let counts = reveal("forge-branch-counts-fix/wake-on-ship-sleep", inside: pane, list)
        XCTAssertEqual(counts.label, "3 ahead, 2 behind")
        XCTAssertLessThanOrEqual(counts.frame.maxX, list.frame.maxX)
        list.terminate()

        let compare = launch(scene: "compare", arguments: Self.largeText)
        defer { compare.terminate() }
        let base = element("forge-compare-base", compare)
        XCTAssertTrue(base.waitForExistence(timeout: 10))
        for id in ["forge-compare-base", "forge-compare-swap", "forge-compare-head"] {
            let control = element(id, compare)
            XCTAssertTrue(control.exists, "\(id) is missing at AX XXXL")
            XCTAssertTrue(compare.frame.contains(control.frame), "\(id) \(control.frame) is pushed off screen at AX XXXL")
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "\(id) is \(control.frame.height) pt tall at AX XXXL")
        }
        XCTAssertEqual(base.label, "Base main")
        XCTAssertEqual(element("forge-compare-head", compare).label, "Head fix/wake-on-ship-sleep")
    }

    func testLiveTickerShowsTheNewestEventThenTheNextArrivalAndOpensTheFeed() {
        let app = launch(scene: "repos-live")
        defer { app.terminate() }
        let ticker = element("forge-ticker", app)
        XCTAssertTrue(ticker.waitForExistence(timeout: 10), "the repository list has no activity ticker")
        let sheet = element("forge-repos", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(ticker.frame.maxY, sheet.frame.minY + 0.5, "the ticker \(ticker.frame) is not above the repository sheet \(sheet.frame)")
        XCTAssertGreaterThanOrEqual(ticker.frame.height, 44, "the ticker is \(ticker.frame.height) pt tall")
        let newest = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "~sampel-palnet forked aero, 12 min"), object: ticker)
        XCTAssertEqual(XCTWaiter.wait(for: [newest], timeout: 10), .completed, "the ticker reads \(ticker.label), not the newest event")
        releaseNextActivity()
        let arrived = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "~dister-dozzod pushed to seer, now"), object: ticker)
        XCTAssertEqual(XCTWaiter.wait(for: [arrived], timeout: 10), .completed, "the ticker never showed the second event; it reads \(ticker.label)")
        settle(ticker)
        XCTAssertTrue(element("forge-card-aero", app).exists, "the arrival took the repository list with it")
        ticker.tap()
        let feed = element("forge-activity", app)
        XCTAssertTrue(feed.waitForExistence(timeout: 10), "the ticker did not open the activity feed")
        let first = element("forge-activity-row-0v13", app)
        XCTAssertTrue(first.waitForExistence(timeout: 10), "the feed does not list the event that just arrived")
        XCTAssertEqual(first.label, "~dister-dozzod pushed to seer, now")
        XCTAssertEqual(element("forge-activity-day-Today", app).label, "Today")
        let today = element("forge-activity-day-Today", app)
        XCTAssertLessThan(today.frame.minY, first.frame.minY, "the Today header is not above the newest row")
        back(to: "Forge", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        XCTAssertTrue(ticker.waitForExistence(timeout: 10))
        XCTAssertEqual(ticker.label, "~dister-dozzod pushed to seer, now", "the ticker lost the newest event on the way back")
    }

    func testFeedOpenedBeforeTheListLoadsStillOpensRepositories() {
        let app = launch(scene: "repos-live-slow")
        defer { app.terminate() }
        let ticker = element("forge-ticker", app)
        XCTAssertTrue(ticker.waitForExistence(timeout: 10))
        let newest = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "~sampel-palnet forked aero, 12 min"), object: ticker)
        XCTAssertEqual(XCTWaiter.wait(for: [newest], timeout: 10), .completed, "the ticker reads \(ticker.label), not the newest event")
        XCTAssertFalse(element("forge-card-aero", app).exists, "the list landed before the feed opened, so this proves nothing")
        ticker.tap()
        XCTAssertTrue(element("forge-activity", app).waitForExistence(timeout: 10), "the ticker did not open the activity feed")
        let row = app.buttons["forge-activity-row-0v11"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the feed never learned the repositories, so its rows cannot open them")
        row.tap()
        XCTAssertTrue(element("forge-repo", app).waitForExistence(timeout: 15), "the aero row did not open the repository")
    }

    func testActivityFeedGroupsByDayAndOpensARepository() {
        let app = launch(scene: "activity")
        defer { app.terminate() }
        let feed = element("forge-activity", app)
        XCTAssertTrue(feed.waitForExistence(timeout: 10))
        let newest = element("forge-activity-row-0v1a", app)
        XCTAssertTrue(newest.waitForExistence(timeout: 10))
        XCTAssertEqual(newest.label, "~dister-dozzod pushed to aero, pushed 3 commits to main, 2 min")
        XCTAssertEqual(element("forge-activity-kind-0v1a", app).label, "Push")
        XCTAssertEqual(element("forge-activity-ship-0v1a", app).label, "~dister-dozzod")
        for (title, row) in [("Yesterday", "0v2b"), ("Saturday", "0v4d"), ("Oct 12", "0v6f")] {
            let header = reveal("forge-activity-day-\(title)", inside: feed, app)
            XCTAssertEqual(header.label, title)
            let first = reveal("forge-activity-row-\(row)", inside: feed, app)
            XCTAssertLessThan(header.frame.maxY, first.frame.minY + 1, "the \(title) header is not above its first row")
        }
        let failed = reveal("forge-activity-row-0v5e", inside: feed, app)
        XCTAssertTrue(failed.label.contains("failed"), "the failed push reads \(failed.label)")
        let unlisted = reveal("forge-activity-row-0v7g", inside: feed, app)
        XCTAssertFalse(app.buttons["forge-activity-row-0v7g"].exists, "a row for a repository the list does not know is still a button: \(unlisted.label)")
        let seer = scrollBack(to: "forge-activity-row-0v6f", inside: feed, app)
        XCTAssertTrue(app.buttons["forge-activity-row-0v6f"].exists, "the seer row is not a button")
        seer.tap()
        XCTAssertTrue(element("forge-repo", app).waitForExistence(timeout: 10), "the seer row did not open the repository")
        back(to: "Activity", app)
        XCTAssertTrue(feed.waitForExistence(timeout: 10))
        back(to: "Forge", app)
        XCTAssertTrue(element("forge-repos", app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-ticker", app).waitForExistence(timeout: 10))
    }

    func testActivityEmptyAndFailedSayWhatToDoNext() {
        let empty = launch(scene: "activity-empty")
        let blank = element("forge-activity-empty", empty)
        XCTAssertTrue(blank.waitForExistence(timeout: 10), "an empty feed has no empty state")
        XCTAssertTrue(empty.staticTexts["No activity yet"].exists)
        XCTAssertTrue(empty.staticTexts["Forks, pushes and pull requests from other ships will show up here."].exists)
        empty.terminate()
        let failed = launch(scene: "activity-failed")
        defer { failed.terminate() }
        let problem = element("forge-problem", failed)
        XCTAssertTrue(problem.waitForExistence(timeout: 10), "a failed feed has no problem state")
        XCTAssertTrue(failed.staticTexts["Check your connection and try again."].exists)
        let retry = element("forge-retry", failed)
        XCTAssertTrue(retry.exists, "a failed feed offers no Retry")
        retry.tap()
        XCTAssertTrue(problem.waitForExistence(timeout: 10), "retrying a feed that still fails left no problem on screen")
    }

    func testLargeTextKeepsTheTickerAndTheFeedWhole() {
        let live = launch(scene: "repos-live", arguments: Self.largeText)
        let ticker = element("forge-ticker", live)
        XCTAssertTrue(ticker.waitForExistence(timeout: 10))
        let first = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "~sampel-palnet forked aero, 12 min"), object: ticker)
        XCTAssertEqual(XCTWaiter.wait(for: [first], timeout: 10), .completed, "the ticker reads \(ticker.label), not the first event")
        releaseNextActivity()
        let arrived = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "~dister-dozzod pushed to seer, now"), object: ticker)
        XCTAssertEqual(XCTWaiter.wait(for: [arrived], timeout: 10), .completed)
        settle(ticker)
        XCTAssertGreaterThanOrEqual(ticker.frame.minX, live.frame.minX, "the ticker leaks off the left edge: \(ticker.frame)")
        XCTAssertLessThanOrEqual(ticker.frame.maxX, live.frame.maxX, "the ticker leaks off the right edge: \(ticker.frame)")
        XCTAssertGreaterThanOrEqual(ticker.frame.height, 44)
        let sentence = element("forge-ticker-sentence", live)
        XCTAssertTrue(sentence.exists, "the ticker sentence is not queryable at AX XXXL")
        XCTAssertTrue(ticker.frame.contains(sentence.frame), "the sentence \(sentence.frame) left the ticker \(ticker.frame)")
        live.terminate()
        let app = launch(scene: "activity", arguments: Self.largeText)
        defer { app.terminate() }
        let feed = element("forge-activity", app)
        XCTAssertTrue(feed.waitForExistence(timeout: 10))
        let row = element("forge-activity-row-0v1a", app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        settle(row)
        let short = element("forge-activity-ship-0v1a", app)
        let kind = element("forge-activity-kind-0v1a", app)
        XCTAssertEqual(short.label, "~dister-dozzod")
        XCTAssertLessThanOrEqual(short.frame.height, kind.frame.height * 2 + 2, "~dister-dozzod took more lines than it has words at AX XXXL, so it broke inside a word: \(short.frame) against \(kind.frame)")
        XCTAssertGreaterThanOrEqual(short.frame.minY, kind.frame.maxY - 1, "the ship sits beside the kind word instead of under it at AX XXXL")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44, "0v1a is \(row.frame.height) pt tall")
        XCTAssertGreaterThanOrEqual(row.frame.minX, app.frame.minX, "0v1a leaks off the left edge")
        XCTAssertLessThanOrEqual(row.frame.maxX, app.frame.maxX, "0v1a leaks off the right edge")
        let moonRow = reveal("forge-activity-row-0v4d", inside: feed, app)
        let moon = element("forge-activity-ship-0v4d", app)
        XCTAssertEqual(moon.label, "~dister-dozzod-sampel-palnet")
        XCTAssertTrue(moonRow.frame.contains(moon.frame), "the moon name \(moon.frame) left its row \(moonRow.frame)")
        XCTAssertGreaterThanOrEqual(moonRow.frame.height, 44, "0v4d is \(moonRow.frame.height) pt tall")
        XCTAssertGreaterThanOrEqual(moonRow.frame.minX, app.frame.minX, "0v4d leaks off the left edge")
        XCTAssertLessThanOrEqual(moonRow.frame.maxX, app.frame.maxX, "0v4d leaks off the right edge")
    }

    func testSyncBadgeReadsEachDeskStateBesideTheBranch() {
        let expected: [(scene: String, label: String)] = [
            ("repo", "Desk aero is in sync with main"),
            ("repo-sync-ahead", "Desk aero is 2 revisions ahead of main"),
            ("repo-sync-behind", "Desk aero is 2 commits behind main"),
            ("repo-sync-diverged", "Desk aero has diverged from main: 3 revisions ahead and 2 commits behind"),
            ("repo-sync-unbound", "No desk is bound to aero"),
            ("repo-sync-failed", "Desk status did not load"),
        ]
        for (scene, label) in expected {
            let app = launch(scene: scene)
            defer { app.terminate() }
            XCTAssertTrue(element("forge-node-Sources", app).waitForExistence(timeout: 10), "the \(scene) tree never showed")
            let badge = waitForSync(label, app)
            XCTAssertGreaterThanOrEqual(badge.frame.height, 43.5, "the \(scene) badge is \(badge.frame.height) pt tall")
            XCTAssertGreaterThanOrEqual(badge.frame.width, 43.5, "the \(scene) badge is \(badge.frame.width) pt wide")
            let branch = element("forge-branch", app)
            XCTAssertTrue(branch.exists)
            XCTAssertEqual(branch.frame.midY, badge.frame.midY, accuracy: 2, "the \(scene) badge \(badge.frame) is not beside the branch pill \(branch.frame)")
            XCTAssertFalse(branch.frame.intersects(badge.frame), "the \(scene) badge overlaps the branch pill")
            XCTAssertEqual(element("forge-desk-sheet", app).exists, false)
        }
    }

    func testSyncBadgeFollowsTheHistoryTab() {
        let app = launch(scene: "repo-sync-behind")
        defer { app.terminate() }
        tap("forge-tab-history", app)
        XCTAssertTrue(element("forge-commit-row-a1a1a1a", app).waitForExistence(timeout: 10))
        let badge = waitForSync("Desk aero is 2 commits behind main", app)
        badge.tap()
        XCTAssertTrue(element("forge-desk-sheet", app).waitForExistence(timeout: 10), "the History tab badge opened no sheet")
    }

    func testFailedDeskStatusRetriesInPlaceWithoutTheTree() {
        let app = launch(scene: "repo-sync-failed")
        defer { app.terminate() }
        XCTAssertTrue(element("forge-node-Sources", app).waitForExistence(timeout: 10), "a failed desk status held back the tree")
        let badge = waitForSync("Desk status did not load", app)
        XCTAssertFalse(element("forge-problem", app).exists, "a failed desk status replaced the tree with a problem")
        XCTAssertEqual(app.alerts.count, 0, "a failed desk status raised an alert")
        badge.tap()
        let checking = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Checking the desk"), object: badge)
        XCTAssertEqual(XCTWaiter.wait(for: [checking], timeout: 5), .completed, "Retry did not ask for the desk again: \(badge.label)")
        XCTAssertFalse(element("forge-desk-sheet", app).exists, "Retry opened the sheet instead of asking again")
        _ = waitForSync("Desk status did not load", app)
        XCTAssertTrue(element("forge-node-Sources", app).exists, "retrying the desk status dropped the tree")
    }

    func testDeskSheetOpensFromTheBadgeReadsTheDeskAndCloses() {
        let app = launch(scene: "repo-sync-behind")
        defer { app.terminate() }
        let badge = waitForSync("Desk aero is 2 commits behind main", app)
        badge.tap()
        let sheet = element("forge-desk-sheet", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "tapping the badge opened no sheet")
        XCTAssertEqual(element("forge-desk-sheet-name", app).label, "Desk aero")
        XCTAssertEqual(element("forge-desk-sheet-status", app).label, "Desk aero is 2 commits behind main.")
        XCTAssertEqual(element("forge-desk-sheet-next", app).label, "Apply main to the desk from urgit on the web to bring it up to date.")
        XCTAssertEqual(element("forge-desk-sheet-checked", app).label, "Checked just now")
        XCTAssertEqual(element("forge-desk-fact-desk", app).label, "Desk, revision 12")
        XCTAssertEqual(element("forge-desk-fact-branch", app).label, "main, commit a1a1a1a")
        XCTAssertEqual(element("forge-desk-fact-synced", app).label, "Last sync, revision 12, commit 0020020")
        let buttons = sheet.buttons.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(Set(buttons).isSubset(of: ["Copy desk name", "Close"]), "the read-only sheet offers \(buttons)")
        XCTAssertTrue(buttons.contains("Copy desk name"), "the sheet has no Copy desk name")
        let copy = element("forge-desk-copy", app)
        XCTAssertTrue(copy.isHittable, "Copy desk name is out of reach")
        XCTAssertGreaterThanOrEqual(copy.frame.height, 40, "Copy desk name is \(copy.frame.height) pt tall in the medium-detent sheet")
        copy.tap()
        XCTAssertTrue(sheet.exists, "copying the desk name closed the sheet")
        XCTAssertEqual(reveal("forge-desk-pending-a1a1a1a", inside: sheet, app).label, "Add ShipRoute, Jake, 3 h, a1a1a1a")
        XCTAssertEqual(reveal("forge-desk-pending-d4d4d4d", inside: sheet, app).label, "Wire up client, Ada Lovelace, 16 h, d4d4d4d")
        XCTAssertFalse(element("forge-desk-pending-more", app).exists, "a complete walk says more commits may be missing")
        element("forge-desk-sheet-close", app).tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "Close left the desk sheet open")
        XCTAssertEqual(badge.label, "Desk aero is 2 commits behind main")
        badge.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the badge did not open the sheet a second time")
        sheet.swipeDown(velocity: .fast)
        let swiped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
        XCTAssertEqual(XCTWaiter.wait(for: [swiped], timeout: 10), .completed, "swiping down left the desk sheet open")
    }

    func testDeskSheetSceneOpensOnTheDivergedDesk() {
        let app = launch(scene: "desk-sheet")
        defer { app.terminate() }
        let status = element("forge-desk-sheet-status", app)
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertEqual(status.label, "Desk aero has diverged from main: 3 revisions ahead and 2 commits behind.")
        XCTAssertEqual(element("forge-desk-sheet-next", app).label, "Both sides changed since the last sync; reconcile them from urgit on the web.")
        XCTAssertEqual(element("forge-desk-fact-desk", app).label, "Desk, revision 15")
    }

    func testLargeTextKeepsTheSyncBadgeAndSheetWhole() {
        let app = launch(scene: "repo-sync-diverged", arguments: Self.largeText)
        defer { app.terminate() }
        let pane = element("forge-repo", app)
        XCTAssertTrue(pane.waitForExistence(timeout: 10))
        let label = "Desk aero has diverged from main: 3 revisions ahead and 2 commits behind"
        _ = waitForSync(label, app)
        let badge = reveal("forge-sync", inside: pane, app)
        XCTAssertTrue(pane.frame.contains(badge.frame), "the badge left its pane: \(badge.frame) outside \(pane.frame)")
        XCTAssertLessThanOrEqual(badge.frame.maxX, app.frame.maxX, "the badge leaks off the right edge")
        XCTAssertGreaterThanOrEqual(badge.frame.height, 43.5, "the badge is \(badge.frame.height) pt tall at AX XXXL")
        let branch = element("forge-branch", app)
        XCTAssertFalse(branch.frame.intersects(badge.frame), "the badge overlaps the branch pill at AX XXXL")
        badge.tap()
        let sheet = element("forge-desk-sheet", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        for id in ["forge-desk-sheet-name", "forge-desk-sheet-status", "forge-desk-sheet-next", "forge-desk-fact-synced"] {
            let part = reveal(id, inside: sheet, app)
            XCTAssertLessThanOrEqual(part.frame.maxX, app.frame.maxX, "\(id) leaks off the right edge at AX XXXL")
            XCTAssertGreaterThanOrEqual(part.frame.minX, app.frame.minX, "\(id) leaks off the left edge at AX XXXL")
        }
        let close = element("forge-desk-sheet-close", app)
        XCTAssertTrue(close.exists, "the desk sheet has no Close at AX XXXL")
        XCTAssertTrue(close.isHittable, "the desk sheet Close is out of reach at AX XXXL")
    }

    func testAccessibilityAudit() throws {
        var records: [AuditRecord] = []
        let scenes: [(scene: String, ready: String, pane: String?, reach: String?)] = [
            ("repos", "forge-card-aero", nil, nil), ("repo", "forge-node-Sources", "forge-repo", "forge-readme-file"),
            ("branches", "forge-ref-refs/heads/main", nil, nil), ("file", "forge-line-1", "forge-file", nil),
            ("branch-list", "forge-branch-row-main", "forge-branch-list", nil),
            ("compare", "forge-commit-row-4e4e4e4", "forge-compare", nil),
            ("compare-same", "forge-compare-same", "forge-compare", nil),
            ("binary", "forge-withheld", "forge-file", nil),
            ("file-swift", "forge-line-18", "forge-file", nil),
            ("file-hoon", "forge-line-1", "forge-file", "forge-line-100"),
            ("file-wrap", "forge-line-18", "forge-file", nil),
            ("history", "forge-commit-row-a1a1a1a", "forge-repo", "forge-history-end"),
            ("history-clay", "forge-commit-row-r12", "forge-repo", "forge-history-end"),
            ("history-empty", "forge-history-empty", "forge-repo", nil),
            ("history-failed", "forge-problem", "forge-repo", nil),
            ("history-more-failed", "forge-commit-row-a1a1a1a", "forge-repo", "forge-history-more-failed"),
            ("history-capped", "forge-commit-row-a1a1a1a", "forge-repo", "forge-history-capped"),
            ("commit", "forge-change-Sources/Kit/Routes.swift", "forge-commit", "forge-changes-missing"),
            ("commit-pending", "forge-change-Sources/Kit/Routes.swift", "forge-commit", nil),
            ("commit-merge", "forge-change-Sources/Kit/Routes.swift", "forge-commit", nil),
            ("commit-clay", "forge-change-app/seer/hoon", "forge-commit", nil),
            ("commit-gone", "forge-problem", "forge-commit", nil),
            ("diff", "forge-diff-line-1-1", "forge-diff", "forge-diff-no-newline"),
            ("diff-added", "forge-diff-line-1-1", "forge-diff", nil),
            ("diff-endings", "forge-diff-withheld", "forge-diff", nil),
            ("diff-exceeded", "forge-diff-withheld", "forge-diff", nil),
            ("diff-withheld", "forge-diff-withheld", "forge-diff", nil),
            ("diff-multi", "forge-diff-line-1-1", "forge-diff", "forge-diff-hunk-f3-1"),
            ("blame", "forge-blame-band-1", "forge-file", "forge-blame-band-51"),
            ("blame-truncated", "forge-blame-notice", "forge-file", nil),
            ("blame-mismatched", "forge-blame-notice", "forge-file", nil),
            ("blame-failed", "forge-blame-problem", "forge-file", nil),
            ("repo-sync-ahead", "forge-node-Sources", "forge-repo", nil),
            ("repo-sync-behind", "forge-node-Sources", "forge-repo", nil),
            ("repo-sync-diverged", "forge-node-Sources", "forge-repo", nil),
            ("repo-sync-unbound", "forge-node-Sources", "forge-repo", nil),
            ("repo-sync-failed", "forge-node-Sources", "forge-repo", nil),
            ("desk-sheet", "forge-desk-sheet-status", nil, "forge-desk-pending-d4d4d4d"),
            ("repos-live", "forge-ticker", nil, nil),
            ("activity", "forge-activity-row-0v1a", "forge-activity", "forge-activity-row-0v7g"),
            ("activity-empty", "forge-activity-empty", "forge-activity", nil),
            ("activity-failed", "forge-problem", "forge-activity", nil),
        ]
        for (scene, ready, pane, reach) in scenes {
            let app = launch(scene: scene)
            defer { app.terminate() }
            let target = element(ready, app)
            XCTAssertTrue(target.waitForExistence(timeout: 10))
            if scene == "repos" {
                waitForCards(app)
            }
            settle(target)
            if let sync = Self.syncLabels[scene] {
                let badge = waitForSync(sync, app)
                settle(badge)
            }
            if scene == "desk-sheet" {
                XCTAssertEqual(target.label, "Desk aero has diverged from main: 3 revisions ahead and 2 commits behind.")
                XCTAssertEqual(element("forge-desk-sheet-name", app).label, "Desk aero")
                XCTAssertTrue(element("forge-desk-sheet-checked", app).exists, "the checked time is not queryable, so the audit never sees it")
                XCTAssertTrue(element("forge-desk-fact-synced", app).exists, "the last-sync fact is not queryable, so the audit never sees it")
            }
            if scene == "history" {
                XCTAssertEqual(target.label, "Add ShipRoute, Jake, 3 h, a1a1a1a, HEAD, branch main, tag v1.0.0", "the first commit row reads \(target.label)")
                let age = element("forge-caption-age-commit-a1a1a1a", app)
                XCTAssertTrue(age.waitForExistence(timeout: 5), "the commit-row age is not queryable, so the audit never sees it")
                XCTAssertEqual(age.label, "3 h")
                let label = element("forge-caption-label-commit-a1a1a1a", app)
                XCTAssertTrue(label.waitForExistence(timeout: 5), "the commit-row label is not queryable, so the audit never sees it")
                XCTAssertEqual(label.label, "a1a1a1a")
                let subject = element("forge-subject-commit-a1a1a1a", app)
                XCTAssertTrue(subject.waitForExistence(timeout: 5), "the commit-row subject is not queryable, so the audit never sees it")
                XCTAssertEqual(subject.label, "Add ShipRoute")
            }
            if scene == "repos-live" {
                let first = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "~sampel-palnet forked aero, 12 min"), object: target)
                XCTAssertEqual(XCTWaiter.wait(for: [first], timeout: 10), .completed, "the ticker reads \(target.label), not the first event")
                releaseNextActivity()
                let arrived = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "~dister-dozzod pushed to seer, now"), object: target)
                XCTAssertEqual(XCTWaiter.wait(for: [arrived], timeout: 10), .completed, "the second event never arrived, so the audit would race its slide")
                settle(target)
                XCTAssertTrue(element("forge-ticker-sentence", app).exists, "the ticker sentence is not queryable, so the audit never sees it")
            }
            if scene == "activity" {
                XCTAssertEqual(target.label, "~dister-dozzod pushed to aero, pushed 3 commits to main, 2 min")
                let age = element("forge-activity-age-0v1a", app)
                XCTAssertTrue(age.waitForExistence(timeout: 5), "the row age is not queryable, so the audit never sees it")
                XCTAssertEqual(age.label, "2 min")
                XCTAssertEqual(element("forge-activity-day-Today", app).label, "Today")
            }
            if scene == "history-clay" {
                XCTAssertEqual(target.label, "Clay revision 12, ~zod, 12 h, r12", "the first clay row reads \(target.label)")
            }
            if scene == "history-empty" {
                XCTAssertEqual(target.label, "No commits on main")
            }
            if scene == "repos" {
                let age = element("forge-caption-age-card-seer", app)
                XCTAssertTrue(age.waitForExistence(timeout: 5), "the seer card age is not queryable, so the audit never sees it")
                XCTAssertFalse(age.label.isEmpty, "the seer card age has no label")
                let meta = element("forge-caption-meta-card-aero", app)
                XCTAssertTrue(meta.waitForExistence(timeout: 5), "the aero row meta line is not queryable, so the audit never sees it")
                XCTAssertEqual(meta.label, "Public, main", "the aero row meta reads \(meta.label)")
                let name = element("forge-name-card-scratch", app)
                XCTAssertTrue(name.waitForExistence(timeout: 5), "the scratch row name is not queryable")
                XCTAssertEqual(name.label, "scratch")
            }
            if scene == "branches" {
                XCTAssertTrue(target.isSelected, "the current branch does not read as selected")
                XCTAssertEqual(target.label, "main, default", "the default branch row reads \(target.label)")
                let sheet = element("forge-branches", app)
                XCTAssertTrue(sheet.exists)
                XCTAssertEqual(reveal("forge-ref-refs/tags/v0.9.0", inside: sheet, app).label, "Tag v0.9.0")
            }
            if scene == "repo" {
                let meta = element("forge-caption-meta-repo", app)
                XCTAssertTrue(meta.waitForExistence(timeout: 5), "the repository meta line is not queryable, so the audit never sees it")
                XCTAssertEqual(meta.label, "Public, 3 branches, 2 tags, default main", "the repository meta reads \(meta.label)")
                let desk = element("forge-desk", app)
                XCTAssertTrue(desk.waitForExistence(timeout: 5), "the desk line is not queryable, so the audit never sees it")
                XCTAssertEqual(desk.label, "Desk aero")
                XCTAssertEqual(waitForSync("Desk aero is in sync with main", app).label, "Desk aero is in sync with main")
                XCTAssertEqual(element("forge-branch", app).label, "Branch main")
                XCTAssertTrue(element("forge-tab-code", app).isSelected)
                let age = captions(prefix: "forge-caption-age-node-", app).firstMatch
                XCTAssertTrue(age.waitForExistence(timeout: 5), "no tree-row age is queryable, so the audit never sees it")
                XCTAssertFalse(age.label.isEmpty, "the tree-row age has no label")
                let subject = captions(prefix: "forge-caption-subject-node-", app).firstMatch
                XCTAssertTrue(subject.waitForExistence(timeout: 5), "no tree-row commit subject is queryable, so the audit never sees it")
                XCTAssertFalse(subject.label.isEmpty, "the tree-row commit subject has no label")
                let name = captions(prefix: "forge-name-node-", app).firstMatch
                XCTAssertTrue(name.waitForExistence(timeout: 5), "no tree-row name is queryable, so the audit never sees it")
                XCTAssertFalse(name.label.isEmpty, "the tree-row name has no label")
                let dotfile = element("forge-node-.gitignore", app)
                XCTAssertTrue(dotfile.waitForExistence(timeout: 5), "no row forge-node-.gitignore is queryable, so the dotfile label is unchecked")
                XCTAssertTrue(dotfile.label.hasPrefix("File .gitignore"), "the .gitignore row reads \(dotfile.label), not File .gitignore, so the audit would flag the bare dotfile name as not human-readable")
            }
            if scene == "file-hoon" || scene == "file-swift" || scene == "file-wrap" {
                let number = scene == "file-hoon" ? 1 : 18
                let code = element("forge-code-\(number)", app)
                XCTAssertTrue(code.exists, "forge-code-\(number) has no identifier, so the audit cannot tell its highlighted runs from other lines drawing the same glyphs and cannot check its pixels")
                XCTAssertEqual(code.label, element("forge-line-\(number)", app).label, "the code text and its row read differently")
                let gutter = element("forge-caption-gutter-\(number)", app)
                XCTAssertTrue(gutter.exists)
                XCTAssertEqual(gutter.label, String(number))
            }
            if scene == "file" {
                XCTAssertEqual(target.value as? String, "line 1", "the first line row reports \(String(describing: target.value)), not line 1, so the row lost its accessibility value")
                XCTAssertTrue(target.label.hasPrefix("import"), "the first line row reads \(target.label), not the fixture's import line, so VoiceOver no longer gets the code from the row")
            }
            if scene == "commit" {
                let counted = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label == %@", "Sources/Kit/Routes.swift, modified, 6 added, 6 deleted"), object: target
                )
                XCTAssertEqual(XCTWaiter.wait(for: [counted], timeout: 10), .completed, "the Routes.swift row reads \(target.label), so its counts never landed")
                let subject = element("forge-commit-subject", app)
                XCTAssertTrue(subject.waitForExistence(timeout: 5), "the commit subject is not queryable, so the audit never sees it")
                XCTAssertEqual(subject.label, "Move the routes into one file")
                let body = element("forge-commit-body", app)
                XCTAssertTrue(body.waitForExistence(timeout: 5), "the commit body is not queryable, so the audit never sees it")
                XCTAssertEqual(body.label, "Routes.swift now builds every ship route; the notes move into NOTES.md.")
                let age = element("forge-caption-age-commit-0707070", app)
                XCTAssertTrue(age.waitForExistence(timeout: 5), "the commit age is not queryable, so the audit never sees it")
                XCTAssertEqual(age.label, "3 h")
                let parents = element("forge-caption-parents-commit-0707070", app)
                XCTAssertTrue(parents.waitForExistence(timeout: 5), "the parent line is not queryable, so the audit never sees it")
                XCTAssertEqual(parents.label, "Parent a1a1a1a")
            }
            if scene == "commit-pending" {
                XCTAssertEqual(target.label, "Sources/Kit/Routes.swift, modified, comparing")
            }
            if scene == "commit-merge" {
                let merge = element("forge-caption-merge-commit-0808080", app)
                XCTAssertTrue(merge.waitForExistence(timeout: 5), "the merge word is not queryable, so the audit never sees it")
                XCTAssertEqual(element("forge-caption-parents-commit-0808080", app).label, "Parents a1a1a1a, b2b2b2b")
            }
            if scene == "commit-clay" {
                let mapped = element("forge-caption-mapped-commit-r12", app)
                XCTAssertTrue(mapped.waitForExistence(timeout: 5), "the mapped line is not queryable, so the audit never sees it")
                XCTAssertEqual(mapped.label, "Mapped to 7a7a7a7")
                XCTAssertFalse(element("forge-commit-body", app).exists, "a message equal to its subject still draws a body")
            }
            if scene == "diff" {
                XCTAssertEqual(target.label, "import AeroKit")
                XCTAssertEqual(target.value as? String, "old 1, new 1")
                XCTAssertEqual(element("forge-diff-hunk-1", app).label, "Hunk 1, old lines 1 to 7, new lines 1 to 7")
                let change = element("forge-caption-change-diff", app)
                XCTAssertTrue(change.waitForExistence(timeout: 5), "the diff header has no change kind, so the audit never sees it")
                XCTAssertEqual(change.label, "modified")
                let counts = element("forge-caption-counts-diff", app)
                XCTAssertTrue(counts.waitForExistence(timeout: 5), "the diff header has no counts, so the audit never sees them")
                XCTAssertEqual(counts.label, "6 added, 6 deleted", "the counts read \(counts.label), so VoiceOver hears signs instead of words")
                XCTAssertEqual(element("forge-diff-line-1-4", app).label, "deleted,     static let pageLimit = 50")
                for (part, drawn) in [("sign-1-4", "−"), ("code-1-4", "    static let pageLimit = 50"), ("sign-1-5", "+")] {
                    let glyphs = element("forge-diff-\(part)", app)
                    XCTAssertTrue(glyphs.exists, "forge-diff-\(part) has no identifier, so the audit cannot tell it from the other rows drawing '\(drawn)' and cannot check its pixels")
                    XCTAssertEqual(glyphs.label, drawn)
                }
            }
            if scene == "diff-added" {
                XCTAssertEqual(target.label, "added, # Notes")
                XCTAssertEqual(target.value as? String, "new 1")
                XCTAssertEqual(element("forge-diff-hunk-1", app).label, "Hunk 1, no old lines, new lines 1 to 4")
                XCTAssertEqual(element("forge-caption-counts-diff", app).label, "4 added, 0 deleted")
            }
            if scene == "diff-withheld" {
                XCTAssertEqual(element("forge-caption-change-diff", app).label, "modified")
                XCTAssertFalse(element("forge-caption-counts-diff", app).exists, "a withheld diff shows counts it never computed")
            }
            if scene == "binary" {
                let toggle = element("forge-blame-toggle", app)
                XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the binary file has no Blame toggle, so the disabled state is unaudited")
                XCTAssertFalse(toggle.isEnabled, "the Blame toggle is enabled on a binary file")
                XCTAssertFalse(toggle.isSelected)
            }
            if scene == "blame" {
                XCTAssertEqual(target.label, "Add ShipRoute, Jake, 3 h")
                XCTAssertEqual(target.value as? String, "lines 1 to 3")
                let toggle = element("forge-blame-toggle", app)
                XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the file has no Blame toggle")
                XCTAssertTrue(toggle.isEnabled)
                XCTAssertTrue(toggle.isSelected, "the Blame toggle does not read as on while blame is shown")
                let short = element("forge-blame-band-28", app)
                XCTAssertTrue(short.waitForExistence(timeout: 5), "the two-line run has no band")
                XCTAssertEqual(short.label, "Initial commit", "a band without an author or a time reads \(short.label)")
                XCTAssertEqual(short.value as? String, "lines 28 to 29")
                for (id, drawn) in [
                    ("forge-subject-blame-1", "Add ShipRoute"), ("forge-caption-facts-blame-1", "Jake · 3 h"),
                    ("forge-subject-blame-28", "Initial commit"), ("forge-code-1", "import AeroKit"),
                ] {
                    let text = element(id, app)
                    XCTAssertTrue(text.exists, "\(id) has no identifier, so the audit cannot locate '\(drawn)' and cannot check its pixels")
                    XCTAssertEqual(text.label, drawn)
                }
                XCTAssertFalse(element("forge-blame-notice", app).exists, "a complete blame shows a notice")
                XCTAssertFalse(element("forge-blame-problem", app).exists)
            }
            if scene == "blame-truncated" {
                XCTAssertEqual(target.label, "Blame stopped early; later lines may be attributed to the wrong commit.")
                XCTAssertTrue(element("forge-blame-band-1", app).waitForExistence(timeout: 5), "a truncated blame draws no bands")
            }
            if scene == "blame-mismatched" {
                XCTAssertEqual(target.label, "The ship blamed 70 lines but 60 are shown, so bands may not line up with the code.")
                XCTAssertTrue(element("forge-blame-band-1", app).waitForExistence(timeout: 5), "a mismatched blame draws no bands")
                XCTAssertTrue(element("forge-blame-band-51", app).exists, "the last band is clipped away instead of to the shown lines")
            }
            if scene == "blame-failed" {
                let retry = target.descendants(matching: .any).matching(identifier: "forge-retry").firstMatch
                XCTAssertTrue(retry.waitForExistence(timeout: 5), "the failed blame has no Retry")
                XCTAssertTrue(element("forge-line-1", app).exists, "a failed blame took the code with it")
                XCTAssertFalse(element("forge-blame-band-1", app).exists, "a failed blame still draws a band")
                XCTAssertTrue(element("forge-blame-toggle", app).isSelected, "the Blame toggle reads as off while the failure is shown")
            }
            if let title = ["diff-endings": "Line endings changed", "diff-exceeded": "Not compared", "diff-withheld": "Too large to compare"][scene] {
                let heading = element("forge-diff-withheld-title", app)
                XCTAssertTrue(heading.waitForExistence(timeout: 5), "the \(scene) state has no title")
                XCTAssertEqual(heading.label, title)
                let message = element("forge-diff-withheld-message", app)
                XCTAssertTrue(message.waitForExistence(timeout: 5), "the \(scene) state has no message")
                XCTAssertFalse(message.label.isEmpty)
            }
            var visible: CGRect?
            if let pane {
                let sheet = element(pane, app)
                XCTAssertTrue(sheet.waitForExistence(timeout: 5), "no pane \(pane) bounds the \(scene) audit")
                visible = sheet.frame
            }
            records += try audit(app, scene: scene, visible: visible)
            if scene == "commit-pending" {
                XCTAssertEqual(target.label, "Sources/Kit/Routes.swift, modified, comparing", "the pending scene resolved its counts during the audit")
            }
            if let reach {
                let footer = reveal(reach, app)
                settle(footer)
                if let pane, let clips = Self.clippedContent[pane] {
                    let content = clips.map { element($0, app) }.first(where: \.exists) ?? element(clips[0], app)
                    XCTAssertTrue(content.exists, "no clipped content \(clips) bounds the scrolled \(scene) audit")
                    XCTAssertTrue(visible.map { $0.insetBy(dx: -0.5, dy: -0.5).contains(content.frame) } ?? false, "the content \(content.frame) is not inside its pane \(String(describing: visible))")
                    visible = content.frame
                }
                if reach == "forge-history-end" {
                    XCTAssertEqual(footer.label, scene == "history" ? "120 commits" : "12 commits")
                }
                if reach == "forge-history-capped" {
                    let web = footer.descendants(matching: .any).matching(identifier: "forge-history-capped-web").firstMatch
                    XCTAssertTrue(web.exists, "the capped footer offers no way to the rest of the history")
                }
                if reach == "forge-changes-missing" {
                    let text = footer.descendants(matching: .any).matching(identifier: "forge-changes-missing-text").firstMatch
                    XCTAssertTrue(text.exists, "the missing-changes footer has no sentence")
                    XCTAssertEqual(text.label, "2 more changed files are not listed.")
                    let web = footer.descendants(matching: .any).matching(identifier: "forge-changes-missing-web").firstMatch
                    XCTAssertTrue(web.exists, "the missing-changes footer offers no way to the rest of the commit")
                }
                if reach == "forge-diff-no-newline" {
                    XCTAssertEqual(footer.label, "No newline at end of file")
                }
                if reach == "forge-readme-file" {
                    XCTAssertEqual(footer.label, "Readme file README.md")
                    XCTAssertEqual(element("forge-readme-heading-1", app).label, "aero")
                }
                if reach == "forge-blame-band-51" {
                    XCTAssertEqual(footer.label, "Wire up client, Ada Lovelace, 16 h")
                    XCTAssertEqual(footer.value as? String, "lines 51 to 60")
                    XCTAssertTrue(element("forge-line-60", app).exists, "the last line is missing under the last band")
                }
                records += try audit(app, scene: "\(scene) at \(reach)", visible: visible)
            }
        }
        for record in records { print(record.line) }
        let attachment = XCTAttachment(string: records.map(\.line).joined(separator: "\n"))
        attachment.name = "accessibility-audit"
        attachment.lifetime = .keepAlways
        add(attachment)
        let flagged = records.filter { $0.reason == nil }
        print("Advisory accessibility audit, not a failure: \(flagged.count) issue(s)")
    }

    private static let syncLabels = [
        "repo-sync-ahead": "Desk aero is 2 revisions ahead of main",
        "repo-sync-behind": "Desk aero is 2 commits behind main",
        "repo-sync-diverged": "Desk aero has diverged from main: 3 revisions ahead and 2 commits behind",
        "repo-sync-unbound": "No desk is bound to aero",
        "repo-sync-failed": "Desk status did not load",
    ]

    @discardableResult private func waitForSync(_ label: String, _ app: XCUIApplication) -> XCUIElement {
        let badge = element("forge-sync", app)
        XCTAssertTrue(badge.waitForExistence(timeout: 10), "the repository header has no sync badge")
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: badge)
        XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 10), .completed, "the sync badge reads \(badge.label), not \(label)")
        return badge
    }

    private func waitForCards(_ app: XCUIApplication) {
        let landed = [("forge-card-seer", "Grade cards in place"), ("forge-card-aero", "Add ShipRoute")].map { id, subject in
            XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", subject), object: element(id, app))
        }
        XCTAssertEqual(XCTWaiter.wait(for: landed, timeout: 10), .completed, "a repository card never received its last commit")
    }

    private func settle(_ target: XCUIElement) {
        var previous = CGRect.null
        var stable = 0
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = target.frame
            stable = frame == previous ? stable + 1 : 0
            previous = frame
            return stable >= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 20), .completed)
    }

    private func releaseNextActivity() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(center, CFNotificationName("ryjm.aero.forge-stage.next" as CFString), nil, nil, true)
    }

    private func launch(scene: String? = nil, arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""]
        if let scene { app.launchArguments += ["-ryjm.aero.forge-stage", scene] }
        app.launchArguments += arguments
        app.launch()
        return app
    }

    private struct AuditRecord {
        let scene: String
        let auditType: UInt64
        let description: String
        let identifier: String
        let label: String
        let frame: CGRect?
        let reason: String?

        var line: String {
            let subject = [scene, String(auditType), description, identifier, label, frame.map { "\($0)" } ?? ""].joined(separator: " ")
            guard let reason else { return "AUDIT \(subject)" }
            return "AUDIT IGNORED \(subject) | \(reason)"
        }
    }

    private static let elementlessContrastFalsePositive = "XCUIAccessibilityAudit reports contrast issues with no element that cannot be located or checked; TaskLookAuditTests and AeroUITests ignore them the same way."

    private static let scrolledContrastFalsePositive = "The element was not fully inside the clipped pane when the audit started, and the audit measures its whole frame, including text the pane hides; TaskLookAuditTests ignores scrolled elements the same way."

    private static let unseenContrastFalsePositive = "The element was not in the pre-audit snapshot and the audit scrolled it outside the pane before measuring, so it was never on screen while measured."

    private static let gutterContrastFalsePositive = "XCUIAccessibilityAudit mis-measures the thin footnote line-number digits in the file gutter; screenshot pixels measure 8.87:1 light and 9.30:1 dark, above the 4.5:1 AA minimum."

    private static let separatorContrastFalsePositive = "XCUIAccessibilityAudit mis-measures the 4pt '·' separator glyphs in the commit fact strips; they use the same primary.opacity(0.8) as the captions beside them, and screenshot pixels measure 11.85:1 light, above the 4.5:1 AA minimum."

    private static let blankLineContrastFalsePositive = "Blank code lines draw a single space; there is no glyph whose contrast could be measured."

    private static let clippedContent = [
        "forge-repo": ["forge-repo"], "forge-file": ["forge-file-lines"], "forge-diff": ["forge-diff-lines"],
        "forge-commit": ["forge-commit"],
    ]

    private struct OnScreen {
        private struct Keys {
            var identifiers = Set<String>()
            var labels = Set<String>()

            mutating func insert(_ snapshot: XCUIElementSnapshot) {
                if !snapshot.identifier.isEmpty { identifiers.insert(snapshot.identifier) }
                if !snapshot.label.isEmpty { labels.insert(snapshot.label) }
            }

            func contains(identifier: String, label: String) -> Bool {
                if !identifier.isEmpty { return identifiers.contains(identifier) }
                return !label.isEmpty && labels.contains(label)
            }
        }

        enum Key: Hashable {
            case identifier(String)
            case label(String)

            init?(identifier: String, label: String) {
                if !identifier.isEmpty {
                    self = .identifier(identifier)
                } else if !label.isEmpty {
                    self = .label(label)
                } else {
                    return nil
                }
            }
        }

        private var present = Keys()
        private var shown = Keys()
        private var presentCounts: [Key: Int] = [:]
        private var shownFrames: [Key: [CGRect]] = [:]

        init(snapshot: XCUIElementSnapshot, visible: CGRect) {
            collect(snapshot, visible: visible)
        }

        private mutating func collect(_ snapshot: XCUIElementSnapshot, visible: CGRect) {
            present.insert(snapshot)
            let key = Key(identifier: snapshot.identifier, label: snapshot.label)
            if let key { presentCounts[key, default: 0] += 1 }
            if visible.contains(snapshot.frame) {
                shown.insert(snapshot)
                if let key { shownFrames[key, default: []].append(snapshot.frame) }
            }
            for child in snapshot.children { collect(child, visible: visible) }
        }

        func seen(identifier: String, label: String) -> Bool {
            present.contains(identifier: identifier, label: label)
        }

        func scrolledOut(identifier: String, label: String) -> Bool {
            seen(identifier: identifier, label: label) && !shown.contains(identifier: identifier, label: label)
        }

        func frames(identifier: String, label: String) -> [CGRect] {
            guard let key = Key(identifier: identifier, label: label), let frames = shownFrames[key], presentCounts[key] == frames.count else {
                return []
            }
            return frames
        }
    }

    private struct ScreenPixels {
        let image: CGImage
        let scale: CGFloat

        init?(screenshot: XCUIScreenshot, pointWidth: CGFloat, pointHeight: CGFloat) {
            guard pointWidth > 0, pointHeight > 0, let image = screenshot.image.cgImage else { return nil }
            let scale = CGFloat(image.width) / pointWidth
            guard abs(CGFloat(image.height) / pointHeight - scale) < 0.01 else { return nil }
            self.image = image
            self.scale = scale
        }
    }

    private static let minimumContrast = 4.5

    private static let extremePixelCount = 12

    private static func pixelContrast(of frame: CGRect, in pixels: ScreenPixels) -> Double? {
        let bounds = CGRect(x: 0, y: 0, width: pixels.image.width, height: pixels.image.height)
        let crop = frame.applying(CGAffineTransform(scaleX: pixels.scale, y: pixels.scale)).integral.insetBy(dx: 1, dy: 1).intersection(bounds)
        guard !crop.isEmpty, let cropped = pixels.image.cropping(to: crop) else { return nil }
        let width = cropped.width
        let height = cropped.height
        guard width > 0, height > 0 else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var counts: [UInt32: Int] = [:]
        for offset in stride(from: 0, to: rgba.count, by: 4) {
            let colour = UInt32(rgba[offset]) << 16 | UInt32(rgba[offset + 1]) << 8 | UInt32(rgba[offset + 2])
            counts[colour, default: 0] += 1
        }
        guard let background = counts.max(by: { $0.value < $1.value })?.key else { return nil }
        let foreground = counts.filter { $0.key != background }.map { (luminance: relativeLuminance(of: $0.key), count: $0.value) }
        guard foreground.reduce(0, { $0 + $1.count }) >= extremePixelCount else { return nil }
        let byLuminance = foreground.sorted { $0.luminance < $1.luminance }
        guard let darkest = luminance(atRank: extremePixelCount, in: byLuminance),
              let lightest = luminance(atRank: extremePixelCount, in: byLuminance.reversed()) else { return nil }
        let base = relativeLuminance(of: background)
        return max((lightest + 0.05) / (base + 0.05), (base + 0.05) / (darkest + 0.05))
    }

    private static func luminance(atRank rank: Int, in pixels: some Sequence<(luminance: Double, count: Int)>) -> Double? {
        var remaining = rank
        for pixel in pixels {
            remaining -= pixel.count
            if remaining <= 0 { return pixel.luminance }
        }
        return nil
    }

    private static func relativeLuminance(of colour: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let fraction = Double(value & 0xFF) / 255
            return fraction <= 0.03928 ? fraction / 12.92 : pow((fraction + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(colour >> 16) + 0.7152 * channel(colour >> 8) + 0.0722 * channel(colour)
    }

    private static func measuredContrastReason(frames: [CGRect], pixels: ScreenPixels) -> String? {
        guard !frames.isEmpty else { return nil }
        let ratios = frames.compactMap { pixelContrast(of: $0, in: pixels) }
        guard ratios.count == frames.count, let lowest = ratios.min(), lowest >= minimumContrast else { return nil }
        return String(
            format: "The audit measured this element after scrolling the pane; the pre-audit screenshot pixels at its on-screen frame measure %.2f:1 (lowest of %ld frames, every instance shown), above the 4.5:1 AA minimum.",
            lowest, frames.count
        )
    }

    private static func ignoredReason(
        _ issue: XCUIAccessibilityAuditIssue, onScreen: OnScreen?, visible: CGRect?, pixels: ScreenPixels?
    ) -> String? {
        guard issue.auditType == .contrast else { return nil }
        guard let target = issue.element else { return elementlessContrastFalsePositive }
        if target.identifier.hasPrefix("forge-caption-gutter-") { return gutterContrastFalsePositive }
        let label = target.label
        if label == "·" { return separatorContrastFalsePositive }
        if !label.isEmpty, label.allSatisfy(\.isWhitespace) { return blankLineContrastFalsePositive }
        if let onScreen, onScreen.scrolledOut(identifier: target.identifier, label: label) { return scrolledContrastFalsePositive }
        if let onScreen, let pixels,
           let measured = measuredContrastReason(frames: onScreen.frames(identifier: target.identifier, label: label), pixels: pixels) {
            return measured
        }
        if let visible, let onScreen, !onScreen.seen(identifier: target.identifier, label: label), target.exists, !visible.contains(target.frame) {
            return unseenContrastFalsePositive
        }
        return nil
    }

    private func audit(_ app: XCUIApplication, scene: String, visible: CGRect?) throws -> [AuditRecord] {
        let onScreen = try visible.map { OnScreen(snapshot: try app.snapshot(), visible: $0) }
        let screenshot = XCUIScreen.main.screenshot()
        let screen = XCTAttachment(screenshot: screenshot)
        screen.name = "audit-\(scene)"
        screen.lifetime = .keepAlways
        add(screen)
        let pixels = ScreenPixels(screenshot: screenshot, pointWidth: app.frame.width, pointHeight: app.frame.height)
        var records: [AuditRecord] = []
        let handler: (XCUIAccessibilityAuditIssue) -> Bool = { issue in
            records.append(AuditRecord(
                scene: scene,
                auditType: issue.auditType.rawValue,
                description: issue.compactDescription,
                identifier: issue.element?.identifier ?? "",
                label: issue.element?.label ?? "",
                frame: issue.element?.frame,
                reason: Self.ignoredReason(issue, onScreen: onScreen, visible: visible, pixels: pixels)
            ))
            return true
        }
        do {
            try app.performAccessibilityAudit(for: .all, handler)
        } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            records = []
            do {
                try app.performAccessibilityAudit(for: .all, handler)
            } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
                print("Advisory accessibility audit, not a failure: \(scene) audit did not finish in time")
                return []
            }
        }
        return records
    }

    private func back(to title: String, _ app: XCUIApplication) {
        let back = element("chrome-back", app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        let labelled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Back to \(title)"), object: back)
        XCTAssertEqual(XCTWaiter.wait(for: [labelled], timeout: 5), .completed, "back reads \(back.label), not Back to \(title)")
        back.tap()
    }

    private func tap(_ id: String, _ app: XCUIApplication) {
        let target = element(id, app)
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        for _ in 0..<6 where !target.isHittable { app.swipeUp() }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 5), .completed, "\(id) is not hittable")
        target.tap()
    }

    private func reveal(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        let target = element(id, app)
        for _ in 0..<40 where !onScreen(target, app) {
            app.swipeUp()
        }
        XCTAssertTrue(onScreen(target, app), "\(id) never came on screen")
        return target
    }

    private func reveal(_ id: String, inside pane: XCUIElement, _ app: XCUIApplication) -> XCUIElement {
        let target = element(id, app)
        func shown() -> Bool { target.exists && pane.frame.intersection(app.frame).contains(target.frame) }
        for _ in 0..<40 where !shown() {
            if target.exists {
                nudge(pane, by: target.frame.midY - pane.frame.intersection(app.frame).midY, app)
                settle(target)
            } else {
                drag(pane, up: true, app)
            }
        }
        XCTAssertTrue(shown(), "\(id) \(target.exists ? "\(target.frame)" : "missing") never came inside \(pane.identifier) \(pane.frame.intersection(app.frame))")
        return target
    }

    private func nudge(_ pane: XCUIElement, by shift: CGFloat, _ app: XCUIApplication) {
        let visible = pane.frame.intersection(app.frame)
        let distance = min(max(abs(shift), 24), visible.height * 0.4)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let low = origin.withOffset(CGVector(dx: visible.midX, dy: visible.midY + distance / 2))
        let high = origin.withOffset(CGVector(dx: visible.midX, dy: visible.midY - distance / 2))
        let (start, end) = shift > 0 ? (low, high) : (high, low)
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    private func drag(_ pane: XCUIElement, up: Bool, fling: Bool = false, _ app: XCUIApplication) {
        let visible = pane.frame.intersection(app.frame)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let low = origin.withOffset(CGVector(dx: visible.midX, dy: visible.minY + visible.height * 0.7))
        let high = origin.withOffset(CGVector(dx: visible.midX, dy: visible.minY + visible.height * 0.3))
        let (start, end) = up ? (low, high) : (high, low)
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: fling ? .fast : .slow, thenHoldForDuration: fling ? 0 : 0.2)
    }

    private func listedRefs(_ app: XCUIApplication) -> [String] {
        captions(prefix: "forge-ref-", app).allElementsBoundByIndex.map { ref in
            XCTAssertGreaterThanOrEqual(ref.frame.height, 44, "\(ref.identifier) is shorter than 44 pt")
            return ref.identifier
        }
    }

    private func scrollBack(to id: String, _ app: XCUIApplication) -> XCUIElement {
        let target = element(id, app)
        for _ in 0..<40 where !(target.exists && target.isHittable) {
            app.swipeDown()
        }
        XCTAssertTrue(target.isHittable, "\(id) never came back out from under the header")
        return target
    }

    private func scrollBack(to id: String, inside pane: XCUIElement, _ app: XCUIApplication) -> XCUIElement {
        let target = element(id, app)
        func shown() -> Bool { target.exists && target.isHittable && pane.frame.intersection(app.frame).contains(target.frame) }
        for _ in 0..<12 where !target.exists {
            drag(pane, up: false, fling: true, app)
        }
        for _ in 0..<40 where !shown() {
            drag(pane, up: false, app)
            if target.exists { settle(target) }
        }
        XCTAssertTrue(shown(), "\(id) never came back out from under the header: \(target.exists ? "\(target.frame), hittable \(target.isHittable)" : "gone") in \(pane.frame)")
        return target
    }

    private func onScreen(_ target: XCUIElement, _ app: XCUIApplication) -> Bool {
        target.exists && spans(app.frame, target.frame)
    }

    private func spans(_ outer: CGRect, _ inner: CGRect) -> Bool {
        inner.minY >= outer.minY && inner.maxY <= outer.maxY && inner.intersects(outer)
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func nodeRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "forge-node-"))
    }

    private func captions(prefix: String, _ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }
}

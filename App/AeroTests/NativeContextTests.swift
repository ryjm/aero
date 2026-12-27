import Foundation
import Testing
@preconcurrency import WebKit
@testable import Aero
@testable import AeroKit

@Test(.timeLimit(.minutes(1))) @MainActor func nativeReplaceEndsPreviousScope() async throws {
    let h = try await NativeHarness.ready()
    let first = try await h.openNative()
    let watch = try await first.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.shell.open(h.charge)
    let second = try h.context()
    #expect(await h.ship.events == ["unsubscribe"])
    await expectEnded(first)
    #expect(try await second.access.fetchJSON(path: ShipPath("/value")) == .null)
    #expect(h.ship.accessCalls.value == 2)
    withExtendedLifetime(watch) {}
    await h.shell.closeOpened()
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func openThatPublishesNothingKeepsCurrentScope(missingAuth: Bool) async throws {
    let h = try await NativeHarness.ready()
    let first = try await h.openNative()
    let watch = try await first.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.ship.configureWeb(auth: false)
    let unserved = try #require(Charge(desk: Term("unserved"), json: .object(["title": .string("Unserved")])))
    await h.shell.open(missingAuth ? h.charge : unserved)
    let current = try h.context()
    let currentID = ObjectIdentifier(current.access as AnyObject)
    let firstID = ObjectIdentifier(first.access as AnyObject)
    #expect(currentID == firstID)
    #expect(await h.ship.events == (missingAuth ? ["auth"] : []))
    #expect(try await first.access.fetchJSON(path: ShipPath("/value")) == .null)
    #expect(h.ship.accessCalls.value == 1)
    withExtendedLifetime(watch) {}
    await h.shell.closeOpened()
}

@Test(.timeLimit(.minutes(1))) @MainActor func pendingManifestKeepsCurrentScope() async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let first = try await h.openNative()
        let watch = try await first.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
        await h.ship.holdManifest()
        let replacing = Task { await h.shell.open(h.charge) }
        try await h.ship.manifestEntered.wait()
        let current = try h.context()
        let currentID = ObjectIdentifier(current.access as AnyObject)
        let firstID = ObjectIdentifier(first.access as AnyObject)
        #expect(currentID == firstID)
        #expect(await h.ship.events == [])
        await #expect(throws: Never.self) {
            _ = try await first.access.fetchJSON(path: ShipPath("/value"))
        }
        await h.ship.releaseManifest.open()
        await replacing.value
        #expect(await h.ship.events == ["unsubscribe"])
        withExtendedLifetime(watch) {}
        await h.shell.closeOpened()
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func webReplacementEndsScopeOnlyAfterPreparation() async throws {
    let h = try await NativeHarness.ready()
    let first = try await h.openNative()
    let watch = try await first.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.ship.configureWeb(auth: true)
    await h.shell.open(h.charge)
    #expect(try h.webSeed().url.absoluteString == "https://ship.example/apps/probe/")
    #expect(await h.ship.events == ["auth", "unsubscribe"])
    await expectEnded(first)
    #expect(h.ship.accessCalls.value == 1)
    withExtendedLifetime(watch) {}
}

@Test(.timeLimit(.minutes(1))) @MainActor func closeOpenedEndsScope() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.shell.closeOpened()
    #expect(h.shell.opened == nil)
    #expect(await h.ship.events == ["unsubscribe"])
    await expectEnded(context)
    withExtendedLifetime(watch) {}
}

@Test(.timeLimit(.minutes(1))) @MainActor func disconnectEndsScopeBeforeClosingSession() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.shell.disconnect()
    #expect(await h.ship.events == ["unsubscribe", "close"])
    #expect(h.shell.opened == nil)
    #expect(h.shell.connection == .signedOut)
    await expectEnded(context)
    await h.shell.disconnect()
    #expect(await h.ship.events == ["unsubscribe", "close"])
    withExtendedLifetime(watch) {}
}

@Test(.timeLimit(.minutes(1))) @MainActor func disconnectJoinsReplacementTeardown() async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
        await h.ship.holdUnsubscribe()
        let replacing = Task { await h.shell.open(h.charge) }
        try await h.ship.unsubscribeEntered.wait()
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let disconnecting = Task { @MainActor in
            signal.yield(())
            signal.finish()
            await h.shell.disconnect()
        }
        var entry = entered.makeAsyncIterator()
        _ = await entry.next()
        try Task.checkCancellation()
        await context.openWeb()
        #expect(await h.ship.events == ["unsubscribe-start"])
        await h.ship.releaseUnsubscribe.open()
        await replacing.value
        await disconnecting.value
        #expect(await h.ship.events == ["unsubscribe-start", "unsubscribe", "close"])
        #expect(await h.ship.cleanupCompletedBeforeClose == [true])
        #expect(h.shell.opened == nil)
        withExtendedLifetime(watch) {}
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func closeInterruptedByUnservedOpenClearsEndedScreen() async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
        let unserved = try #require(Charge(desk: Term("unserved"), json: .object(["title": .string("Unserved")])))
        await h.ship.holdUnsubscribe()
        let closing = Task { await h.shell.closeOpened() }
        try await h.ship.unsubscribeEntered.wait()
        await h.shell.open(unserved)
        await h.ship.releaseUnsubscribe.open()
        await closing.value
        #expect(h.shell.opened == nil)
        await expectEnded(context)
        await context.openWeb()
        #expect(h.shell.opened == nil)
        #expect(await h.ship.events == ["unsubscribe-start", "unsubscribe"])
        withExtendedLifetime(watch) {}
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func replacementInterruptedByUnservedOpenClearsEndedScreen() async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
        let unserved = try #require(Charge(desk: Term("unserved"), json: .object(["title": .string("Unserved")])))
        await h.ship.holdUnsubscribe()
        let replacing = Task { await h.shell.open(h.charge) }
        try await h.ship.unsubscribeEntered.wait()
        await h.shell.open(unserved)
        await h.ship.releaseUnsubscribe.open()
        await replacing.value
        #expect(h.shell.opened == nil)
        await expectEnded(context)
        await context.openWeb()
        #expect(h.shell.opened == nil)
        #expect(h.ship.accessCalls.value == 1)
        #expect(await h.ship.events == ["unsubscribe-start", "unsubscribe"])
        withExtendedLifetime(watch) {}
    }
}

@Test(.timeLimit(.minutes(1)), arguments: [nil, "settings", "stack/~nec/practice"] as [String?]) @MainActor
func openWebEndsScopeAndSeedsSameCharge(section: String?) async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    #expect(context.charge == h.charge)
    #expect(context.ship == Ship("~sampel-palnet"))
    let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await context.openWebPage(try ShipPath("/../other"))
    #expect(h.shell.openedCharge == h.charge)
    if let section {
        await context.openWebPage(try ShipPath("/" + section))
    } else {
        await context.openWeb()
    }
    let seed = try h.webSeed()
    #expect(seed.url.absoluteString == "https://ship.example/apps/probe/" + (section ?? ""))
    // A page the screen asked for keeps the screen and its scope until the page is ready.
    #expect(await h.ship.events == (section != nil ? ["auth", "unsubscribe"] : ["unsubscribe", "auth"]))
    let cookies = await seed.store.httpCookieStore.allCookies()
    #expect(cookies.contains { $0.name == "urbauth-~sampel-palnet" && $0.value == "test-cookie" })
    await expectEnded(context)
    withExtendedLifetime(watch) {}
}

/// Where a Seer Settings request is when the learner withdraws it.
enum SettingsWindow: CaseIterable, Sendable { case auth, seed }

/// How the learner withdraws a Seer Settings request, through the receipt-limit page and Seer's routes.
enum SettingsWithdrawal: CaseIterable, Sendable {
    /// Review current queue on the page that asked: it withdraws that page's request first.
    case reviewCurrentQueue
    /// The review page moves on before the view has re-rendered; only the page check can see it.
    case pageChanged
    /// The review screen's visit ended with the page unchanged; only the visit check can see it.
    case visitEnded
    /// Popping Review or opening the library.
    case routeChanged
}

/// The page Seer's review shows, and the visit of the review screen showing it, as a Settings request reads them.
@MainActor final class ShownPage {
    let presented: SeerReviewSession.Page
    let visit = UUID()
    var page: SeerReviewSession.Page
    var shownVisit: UUID?
    /// For each read, whether the learner had already withdrawn.
    private(set) var reads: [Bool] = []
    private(set) var withdrawn = false
    /// Runs once, inside the next read, after it is recorded.
    var onNextRead: (@MainActor () -> Void)?

    init() {
        presented = .receiptLimit(SeerReceipt(epoch: "1", operation: "0v1.op", action: "answer", status: "refused",
                                              reason: "receipt-limit", effect: "none"))
        page = presented
        shownVisit = visit
    }

    func read() -> SeerSettingsRequest.Shown {
        reads.append(withdrawn)
        if let hook = onNextRead {
            onNextRead = nil
            hook()
        }
        return (page, shownVisit)
    }

    func withdraw(_ withdrawal: SettingsWithdrawal, from settings: SeerSettingsRequest, visit: UUID) {
        withdrawn = true
        switch withdrawal {
        case .reviewCurrentQueue: settings.withdraw(from: presented, visit: visit)
        case .pageChanged: page = .loading
        case .visitEnded: shownVisit = nil
        case .routeChanged: settings.leaveRoute()
        }
    }
}

/// A Settings press from a page or visit no longer shown has no authority: it opens nothing and does not withdraw
/// the request the shown page made, which goes on to publish Settings. The stale press arrives while that request
/// is held at auth: an equal page from an ended visit, or another receipt page in this visit.
@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func staleSettingsPressLeavesTheShownPagesRequest(equalPage: Bool) async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
        let shown = ShownPage()
        let settings = SeerSettingsRequest(context: context, shown: { shown.read() })
        await h.ship.holdAuth()
        let request = try #require(settings.open(from: shown.presented, visit: shown.visit))
        try await h.ship.authEntered.wait()
        let other = SeerReviewSession.Page.receiptLimit(SeerReceipt(epoch: "1", operation: "0v2.op", action: "answer", status: "refused",
                                                                    reason: "receipt-limit", effect: "none"))
        #expect(settings.open(from: equalPage ? shown.presented : other, visit: equalPage ? UUID() : shown.visit) == nil)
        await h.ship.releaseAuth.open()
        await request.value
        #expect(try h.webSeed().url.absoluteString == "https://ship.example/apps/probe/settings")
        withExtendedLifetime(watch) {}
    }
}

/// The learner asks for Settings on the receipt-limit page, then withdraws while auth is pending or
/// while the cookie is being set. Auth and the seed both succeed afterwards; nothing is published and
/// the screen they stayed on keeps a working scope.
@Test(.timeLimit(.minutes(1)), arguments: SettingsWindow.allCases, SettingsWithdrawal.allCases) @MainActor
func withdrawnSettingsKeepsTheNativeScreenAndItsScope(window: SettingsWindow, withdrawal: SettingsWithdrawal) async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
        let shown = ShownPage()
        let visit = shown.visit
        let settings = SeerSettingsRequest(context: context, shown: { shown.read() })
        let request: Task<Void, Never>
        switch window {
        case .auth:
            await h.ship.holdAuth()
            request = try #require(settings.open(from: shown.presented, visit: visit))
            try await h.ship.authEntered.wait()
            #expect(await h.ship.events == ["auth"])
            shown.withdraw(withdrawal, from: settings, visit: visit)
            await h.ship.releaseAuth.open()
        case .seed:
            request = try #require(settings.open(from: shown.presented, visit: visit))
            // The check after auth passes and schedules the withdrawal on the main actor, where it runs
            // while the seed is under way, before the seed returns.
            shown.onNextRead = {
                Task { @MainActor in shown.withdraw(withdrawal, from: settings, visit: visit) }
            }
        }
        await request.value
        // The open's own read, the check after auth and, for the seed window, the check the returned seed meets. A
        // route change also reads the shown visit once, to retire it.
        var reads: [Bool] = window == .auth ? [false, true] : [false, false, true]
        if withdrawal == .routeChanged { reads.append(true) }
        #expect(shown.reads == reads)
        #expect(ObjectIdentifier(try h.context().access as AnyObject) == ObjectIdentifier(context.access as AnyObject))
        #expect(await h.ship.events == ["auth"])
        #expect(try await context.access.fetchJSON(path: ShipPath("/value")) == .null)
        withExtendedLifetime(watch) {}
    }
}

/// The route change retires the visit shown at that moment, in the same turn. Until the outgoing review screen
/// disappears its page and visit are still shown, but a press from it opens nothing and asks for no auth or seed. A
/// new review screen has a new visit and opens Settings normally.
@Test(.timeLimit(.minutes(1))) @MainActor
func settingsPressFromTheOutgoingRouteOpensNothing() async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
        let shown = ShownPage()
        let settings = SeerSettingsRequest(context: context, shown: { shown.read() })
        settings.leaveRoute()
        #expect(shown.shownVisit == shown.visit, "the outgoing screen has not disappeared yet")
        #expect(settings.open(from: shown.presented, visit: shown.visit) == nil)
        await Task.yield()
        #expect(await h.ship.events.isEmpty)
        #expect(ObjectIdentifier(try h.context().access as AnyObject) == ObjectIdentifier(context.access as AnyObject))
        let fresh = UUID()
        shown.shownVisit = fresh
        let request = try #require(settings.open(from: shown.presented, visit: fresh))
        await request.value
        #expect(try h.webSeed().url.absoluteString == "https://ship.example/apps/probe/settings")
        withExtendedLifetime(watch) {}
    }
}

/// A request held at auth when the route changes publishes nothing, and neither does a press from the outgoing
/// screen in the same window, though the ship answers both afterwards; the native screen keeps its scope.
@Test(.timeLimit(.minutes(1))) @MainActor
func settingsHeldAcrossARouteChangePublishesNothing() async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
        let shown = ShownPage()
        let settings = SeerSettingsRequest(context: context, shown: { shown.read() })
        await h.ship.holdAuth()
        let request = try #require(settings.open(from: shown.presented, visit: shown.visit))
        try await h.ship.authEntered.wait()
        settings.leaveRoute()
        let stale = settings.open(from: shown.presented, visit: shown.visit)
        #expect(stale == nil)
        await h.ship.releaseAuth.open()
        await request.value
        await stale?.value
        #expect(await h.ship.events == ["auth"])
        #expect(ObjectIdentifier(try h.context().access as AnyObject) == ObjectIdentifier(context.access as AnyObject))
        #expect(try await context.access.fetchJSON(path: ShipPath("/value")) == .null)
        withExtendedLifetime(watch) {}
    }
}

/// A withdrawal that arrives while the replaced screen's scope is still unsubscribing, such as popping
/// Review, comes after Settings was published: the page and the detached scope are one step, so no
/// native screen is left on display with a scope that is ending, and nothing undoes the page.
@Test(.timeLimit(.minutes(1)), arguments: SettingsWithdrawal.allCases) @MainActor
func settingsIsPublishedWithItsScopeDetachedBeforeTeardownEnds(withdrawal: SettingsWithdrawal) async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
        let shown = ShownPage()
        let visit = shown.visit
        let settings = SeerSettingsRequest(context: context, shown: { shown.read() })
        await h.ship.holdUnsubscribe()
        let request = try #require(settings.open(from: shown.presented, visit: visit))
        try await h.ship.unsubscribeEntered.wait()
        let seed = try h.webSeed()
        #expect(seed.url.absoluteString == "https://ship.example/apps/probe/settings")
        #expect(await h.ship.events == ["auth", "unsubscribe-start"])
        shown.withdraw(withdrawal, from: settings, visit: visit)
        await h.ship.releaseUnsubscribe.open()
        await request.value
        #expect(try h.webSeed().token == seed.token)
        #expect(await h.ship.events == ["auth", "unsubscribe-start", "unsubscribe"])
        await expectEnded(context)
        withExtendedLifetime(watch) {}
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func openWebStillWorksAfterALaterOpenFails() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    await h.ship.configureWeb(auth: false)
    await h.shell.open(h.charge)
    #expect(ObjectIdentifier(try h.context().access as AnyObject) == ObjectIdentifier(context.access as AnyObject))
    await h.ship.configureWeb(auth: true)
    await context.openWeb()
    let seed = try h.webSeed()
    #expect(seed.url.absoluteString == "https://ship.example/apps/probe/")
    #expect(h.shell.openedCharge == h.charge)
    await expectEnded(context)
}

@Test(.timeLimit(.minutes(1))) @MainActor func openWebKeepsNativeDisplayedWhileAuthIsPending() async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
        await h.ship.holdAuth()
        let fallback = Task { await context.openWeb() }
        try await h.ship.authEntered.wait()
        #expect(h.shell.opened != nil)
        let displayed = try h.context()
        let displayedID = ObjectIdentifier(displayed.access as AnyObject)
        let originalID = ObjectIdentifier(context.access as AnyObject)
        #expect(displayedID == originalID)
        #expect(await h.ship.events == ["unsubscribe", "auth"])
        await expectEnded(context)
        await h.ship.releaseAuth.open()
        await fallback.value
        #expect(try h.webSeed().url.absoluteString == "https://ship.example/apps/probe/")
        withExtendedLifetime(watch) {}
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func openWebWithoutAuthClearsEndedNativeDisplay() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.ship.configureWeb(auth: false)
    await context.openWeb()
    #expect(h.shell.opened == nil)
    #expect(await h.ship.events == ["unsubscribe", "auth"])
    await expectEnded(context)
    await context.openWeb()
    #expect(h.shell.opened == nil)
    #expect(await h.ship.events == ["unsubscribe", "auth"])
    withExtendedLifetime(watch) {}
}

@Test(.timeLimit(.minutes(1))) @MainActor func openWebAfterEndDoesNothing() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    await context.openWeb()
    let seed = try h.webSeed()
    await context.openWeb()
    #expect(try h.webSeed().token == seed.token)
    #expect(await h.ship.events == ["auth"])
}

@Test(.timeLimit(.minutes(1))) @MainActor func openWebAfterTokenMovesDoesNothing() async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        await h.ship.holdManifest()
        let replacing = Task { await h.shell.open(h.charge) }
        try await h.ship.manifestEntered.wait()
        await context.openWeb()
        #expect(await h.ship.events == [])
        await h.ship.releaseManifest.open()
        await replacing.value
        let replacement = try h.context()
        await context.openWeb()
        #expect(await h.ship.events == [])
        #expect(try await replacement.access.fetchJSON(path: ShipPath("/value")) == .null)
        await h.shell.closeOpened()
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func openWebAfterCloseDoesNotReopen() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    await h.shell.closeOpened()
    await context.openWeb()
    #expect(h.shell.opened == nil)
    #expect(await h.ship.events == [])
}

@Test(.timeLimit(.minutes(1))) @MainActor func webOpenBuildsNoScope() async throws {
    let h = try await NativeHarness.ready(manifest: nil)
    await h.shell.open(h.charge)
    #expect(try h.webSeed().url == h.charge.pageURL(on: URL(string: "https://ship.example")!))
    #expect(h.ship.accessCalls.value == 0)
    await h.shell.disconnect()
    #expect(await h.ship.events == ["auth", "close"])
}

@Test(.timeLimit(.minutes(1))) @MainActor func webOpensKeepOneSeededStoreForTheShip() async throws {
    let h = try await NativeHarness.ready(manifest: nil)
    await h.shell.open(h.charge)
    let first = try h.webSeed()
    await h.shell.closeOpened()
    await h.shell.open(h.charge)
    let second = try h.webSeed()
    #expect(second.token != first.token)
    #expect(second.store === first.store)
    #expect(first.store.isPersistent)
    let cookies = await second.store.httpCookieStore.allCookies()
    #expect(cookies.contains { $0.name == "urbauth-~sampel-palnet" && $0.value == "test-cookie" && $0.domain == "ship.example" })
    await h.shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor func eachShipKeepsItsOwnWebData() async throws {
    let h = try await NativeHarness.ready(manifest: nil)
    let ship = try await h.markWebData("aero-ship")
    await h.shell.connect(urlText: "https://other.example", codeText: "test-code")
    let other = try await h.markWebData("aero-other")
    #expect(await cookieNames(in: other) == ["aero-other"])
    await h.shell.connect(urlText: "https://ship.example", codeText: "test-code")
    await h.shell.open(h.charge)
    #expect(await cookieNames(in: try h.webSeed().store) == ["aero-ship"])
    await h.shell.connect(urlText: "https://other.example", codeText: "test-code")
    await h.shell.forget(ShipKey(try #require(ShipAddress("https://ship.example"))))
    #expect(await cookieNames(in: ship).isEmpty)
    #expect(await cookieNames(in: other) == ["aero-other"])
    await h.shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor func disconnectWipesTheShipsWebData() async throws {
    let h = try await NativeHarness.ready(manifest: nil)
    let store = try await h.markWebData("aero-kept")
    #expect(await cookieNames(in: store) == ["aero-kept"])
    await h.shell.disconnect()
    #expect(await cookieNames(in: store).isEmpty)
}

@MainActor private func cookieNames(in store: WKWebsiteDataStore) async -> Set<String> {
    Set(await store.httpCookieStore.allCookies().map(\.name).filter { $0.hasPrefix("aero-") })
}

extension NativeHarness {
    func markWebData(_ name: String) async throws -> WKWebsiteDataStore {
        await shell.open(charge)
        let seed = try webSeed()
        let host = try #require(seed.url.host())
        let marker = try #require(HTTPCookie(properties: [
            .name: name, .value: "1", .domain: host, .path: "/",
            .expires: Date().addingTimeInterval(3600),
        ]))
        await seed.store.httpCookieStore.setCookie(marker)
        return seed.store
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func minimumVersionFailureOpensWeb() async throws {
    let manifest = NativeManifest(module: try ModuleID("probe"), minVersion: try ModuleVersion("2.0.0"))
    let h = try await NativeHarness.ready(manifest: manifest)
    await h.shell.open(h.charge)
    #expect(h.ship.accessCalls.value == 0)
    #expect(try h.webSeed().url.absoluteString == "https://ship.example/apps/probe/")
}

@Test(.timeLimit(.minutes(1))) @MainActor func nonScreenModuleOpensWeb() async throws {
    let module = AccessOnlyModule(id: try ModuleID("probe"), version: try ModuleVersion("1.0.0"))
    let h = try await NativeHarness.ready(module: module)
    await h.shell.open(h.charge)
    #expect(try h.webSeed().url.absoluteString == "https://ship.example/apps/probe/")
    #expect(h.ship.accessCalls.value == 0)
}

@Test(.timeLimit(.minutes(1))) @MainActor func nativeOpenRequiresReadySession() async throws {
    let h = try NativeHarness()
    await h.shell.open(h.charge)
    #expect(h.shell.opened == nil)
    #expect(h.ship.accessCalls.value == 0)
}

@MainActor private func expectEnded(_ context: NativeContext) async {
    do {
        _ = try await context.access.fetchJSON(path: ShipPath("/value"))
        Issue.record("ended scope admitted a read")
    } catch {
        #expect(error as? AeroError == .closed)
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func pendingOpenWebCannotReplaceNewerNativeOpen() async throws {
    let h = try await NativeHarness.ready()
    try await h.withGates {
        let context = try await h.openNative()
        await h.ship.holdAuth()
        let fallback = Task { await context.openWeb() }
        try await h.ship.authEntered.wait()
        await h.shell.open(h.charge)
        let replacement = try h.context()
        await h.ship.releaseAuth.open()
        await fallback.value
        _ = try h.context()
        #expect(try await replacement.access.fetchJSON(path: ShipPath("/value")) == .null)
        #expect(h.ship.accessCalls.value == 2)
        await h.shell.closeOpened()
    }
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func gateCancellationUnblocksWait(beforeRegistration: Bool) async throws {
    let gate = ContextGate()
    let waiting = Task { try await gate.wait() }
    defer { waiting.cancel() }
    if !beforeRegistration {
        while await gate.waiterCount == 0 {
            try Task.checkCancellation()
            await Task.yield()
        }
    }
    waiting.cancel()
    await #expect(throws: CancellationError.self) {
        try await waiting.value
    }
    #expect(await gate.waiterCount == 0)
    await gate.open()
    try await gate.wait()
}

@Test(.timeLimit(.minutes(1))) @MainActor func cancellingGatedTestUnblocksShellTeardown() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.ship.holdUnsubscribe()
    let replacing = Task {
        try await h.withGates {
            let opening = Task { await h.shell.open(h.charge) }
            defer { opening.cancel() }
            await opening.value
        }
    }
    defer { replacing.cancel() }
    try await h.ship.unsubscribeEntered.wait()
    replacing.cancel()
    await #expect(throws: CancellationError.self) {
        try await replacing.value
    }
    #expect(await h.ship.releaseUnsubscribe.waiterCount == 0)
    await expectEnded(context)
    withExtendedLifetime(watch) {}
    await h.shell.closeOpened()
}

private struct AccessOnlyModule: NativeModule {
    let id: ModuleID
    let version: ModuleVersion
}

@MainActor struct NativeHarness {
    let shell: ShipShell
    let ship: ContextShip
    let charge: Charge
    let space = UUID().uuidString

    init(module: (any NativeModule)? = nil, manifest: NativeManifest? = NativeManifest(module: try! ModuleID("probe"), minVersion: try! ModuleVersion("1.0.0"))) throws {
        let probe = ProbeScreen(id: try ModuleID("probe"), version: try ModuleVersion("1.0.0"))
        ship = ContextShip(manifest: manifest)
        let ship = ship
        shell = ShipShell(registry: try NativeRegistry([module ?? probe]), codes: ContextCodes(), fleet: ContextFleet(), web: WebSpace(name: space), makeSession: { _ in ship })
        let raw = #"{"initial":{"probe":{"title":"Probe","info":"","color":"0x0","href":{"glob":{"base":"probe","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"glob":null}}}}"#
        let parsed = try charges(in: JSONValue.parse(Data(raw.utf8)))
        charge = try #require(parsed.first)
    }

    static func ready(module: (any NativeModule)? = nil, manifest: NativeManifest? = NativeManifest(module: try! ModuleID("probe"), minVersion: try! ModuleVersion("1.0.0"))) async throws -> Self {
        let h = try Self(module: module, manifest: manifest)
        await h.shell.connect(urlText: "https://ship.example", codeText: "test-code")
        return h
    }

    func openNative() async throws -> NativeContext {
        await shell.open(charge)
        return try context()
    }

    func context() throws -> NativeContext {
        guard case let .native(_, context) = shell.opened else {
            throw ContextTestError.notNative
        }
        return context
    }

    func webSeed() throws -> WebSeed {
        guard case let .web(seed) = shell.opened else { throw ContextTestError.notWeb }
        return seed
    }

    func withGates(_ operation: @MainActor () async throws -> Void) async throws {
        let ship = ship
        defer { Task { await ship.cancelGates() } }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await operation()
            try Task.checkCancellation()
        } onCancel: {
            Task { await ship.cancelGates() }
        }
    }
}

private enum ContextTestError: Error { case notNative, notWeb, unexpectedCall }

actor ContextGate {
    private var opened = false
    private var cancelled = false
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]

    var waiterCount: Int { waiters.count }

    func wait() async throws {
        try Task.checkCancellation()
        guard !cancelled else { throw CancellationError() }
        if opened { return }
        let token = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters[token] = continuation
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(token) }
        }
    }

    func open() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending.values { waiter.resume() }
    }

    func cancel() {
        cancelled = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending.values { waiter.resume(throwing: CancellationError()) }
    }

    private func cancelWaiter(_ token: UUID) {
        waiters.removeValue(forKey: token)?.resume(throwing: CancellationError())
    }
}

final class AccessCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

actor ContextShip: ShipSession, ShipAccess {
    nonisolated let accessCalls = AccessCounter()
    let subscriptionEntered = ContextGate()
    private(set) var subscriptions: [String] = []
    let unsubscribeEntered = ContextGate()
    let releaseUnsubscribe = ContextGate()
    let manifestEntered = ContextGate()
    let releaseManifest = ContextGate()
    let authEntered = ContextGate()
    let releaseAuth = ContextGate()
    private var manifest: NativeManifest?
    private var returnsAuth = true
    private var blockUnsubscribe = false
    private var blockManifest = false
    private var blockAuth = false
    private var streams: [UUID: AsyncThrowingStream<ChannelEvent, Error>.Continuation] = [:]
    private(set) var events: [String] = []
    private(set) var cleanupCompletedBeforeClose: [Bool] = []

    init(manifest: NativeManifest?) { self.manifest = manifest }
    var ship: Ship? { Ship("~sampel-palnet") }
    func login(code: String) async throws {}
    func charges() async throws -> [Charge] { [] }
    nonisolated func access() -> any ShipAccess {
        accessCalls.increment()
        return self
    }
    func close() async throws {
        cleanupCompletedBeforeClose.append(streams.isEmpty)
        #expect(streams.isEmpty)
        events.append("close")
    }
    func endFeeds() {
        for stream in streams.values { stream.finish() }
    }
    func holdUnsubscribe() { blockUnsubscribe = true }
    func holdManifest() { blockManifest = true }
    func holdAuth() { blockAuth = true }
    func configureWeb(auth: Bool) {
        manifest = nil
        returnsAuth = auth
    }
    func cancelGates() async {
        await unsubscribeEntered.cancel()
        await releaseUnsubscribe.cancel()
        await manifestEntered.cancel()
        await releaseManifest.cancel()
        await authEntered.cancel()
        await releaseAuth.cancel()
        let pending = streams
        streams.removeAll()
        for continuation in pending.values { continuation.finish() }
    }
    func nativeManifest(for charge: Charge) async throws -> NativeManifest? {
        if blockManifest {
            await manifestEntered.open()
            try await releaseManifest.wait()
        }
        return manifest
    }
    func urbauth() async -> Urbauth? {
        events.append("auth")
        if blockAuth {
            await authEntered.open()
            // The ship answers when released, whether or not the caller has withdrawn meanwhile.
            let release = releaseAuth
            do {
                try await Task { try await release.wait() }.value
            } catch {
                return nil
            }
        }
        guard returnsAuth else { return nil }
        return Urbauth(name: "urbauth-~sampel-palnet", value: "test-cookie")
    }
    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        Issue.record("Unexpected request call")
        throw ContextTestError.unexpectedCall
    }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { .null }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { .null }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        subscriptions.append("\(app.value) \(path.wire)")
        await subscriptionEntered.open()
        let token = UUID()
        let (stream, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        streams[token] = continuation
        return Subscription(events: stream, token: token)
    }
    func emit(_ event: ChannelEvent) {
        for continuation in streams.values { continuation.yield(event) }
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        if blockUnsubscribe {
            events.append("unsubscribe-start")
            await unsubscribeEntered.open()
            try await releaseUnsubscribe.wait()
        }
        events.append("unsubscribe")
        streams.removeValue(forKey: subscription.token)?.finish()
    }
}

private struct ContextCodes: CodeStoring {
    func read(account: String) -> String? { nil }
    func write(account: String, code: String) throws {}
    func delete(account: String) throws {}
}

private struct ContextFleet: FleetStoring {
    func load() -> Fleet { .empty }
    func save(_ fleet: Fleet) {}
}

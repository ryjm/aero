import Foundation
import Testing
@testable import Aero

private let page = URL(string: "http://127.0.0.1:8080/apps/weather")!

@Test func aPageIsLoadingFromTheMomentItIsOpened() {
    #expect(WebLoad().phase == .loading(0))
}

@Test func progressTracksTheLoadAndStopsOnceThePageShows() {
    var load = WebLoad()
    load.start()
    load.progress(0.4)
    #expect(load.phase == .loading(0.4))
    load.progress(1.7)
    #expect(load.phase == .loading(1))
    load.finish(url: page)
    #expect(load.phase == .shown)
    load.progress(0.1)
    #expect(load.phase == .shown)
}

@Test func aShipErrorStatusEndsInAFailureNamingTheStatus() {
    var load = WebLoad()
    load.start()
    load.respond(status: 404)
    load.finish(url: page)
    #expect(load.phase == .failed(WebFailure(reason: .status(404), url: page)))
    load.start()
    load.respond(status: 200)
    load.finish(url: page)
    #expect(load.phase == .shown)
}

@Test func aDroppedConnectionFailsAndAStartedRetryClearsIt() {
    var load = WebLoad()
    load.start()
    load.fail(URLError(.networkConnectionLost, userInfo: [NSURLErrorFailingURLErrorKey: page]))
    #expect(load.phase == .failed(WebFailure(reason: .unreachable, url: page)))
    load.start()
    #expect(load.phase == .loading(0))
}

@Test func aCancelledNavigationIsNotAFailure() {
    var load = WebLoad()
    load.start()
    load.progress(0.3)
    load.fail(URLError(.cancelled))
    load.fail(NSError(domain: "WebKitErrorDomain", code: 102))
    #expect(load.phase == .loading(0.3))
}

@Test func aNavigationCancelledOverAShownPageLeavesThatPageShown() {
    var load = WebLoad()
    load.start()
    load.finish(url: page)
    load.start()
    load.respond(status: 204)
    load.fail(NSError(domain: "WebKitErrorDomain", code: 102), showing: true)
    #expect(load.phase == .shown)
}

@Test func aLinkThatFailsOverAShownPageCanBeSetAsideToRevealThatPage() {
    let forecast = URL(string: "http://127.0.0.1:8080/apps/weather/forecast")!
    var load = WebLoad()
    load.start()
    load.finish(url: page)
    load.start()
    load.failBeforeCommit(URLError(.networkConnectionLost, userInfo: [NSURLErrorFailingURLErrorKey: forecast]), over: true)
    #expect(load.phase == .failed(WebFailure(reason: .unreachable, url: forecast)))
    #expect(load.covering)
    let first = load.uncover()
    #expect(first)
    #expect(load.phase == .shown)
    let again = load.uncover()
    #expect(!again)
}

@Test func aFailureWithNoPageUnderItCannotBeSetAside() {
    var load = WebLoad()
    var setAside: [Bool] = []
    load.start()
    load.failBeforeCommit(URLError(.networkConnectionLost, userInfo: [NSURLErrorFailingURLErrorKey: page]), over: false)
    setAside.append(load.uncover())
    load.start()
    load.respond(status: 404)
    load.finish(url: page)
    setAside.append(load.uncover())
    #expect(load.phase == .failed(WebFailure(reason: .status(404), url: page)))
    load.start()
    load.fail(URLError(.networkConnectionLost), showing: true)
    setAside.append(load.uncover())
    #expect(setAside == [false, false, false])
}

@Test func startingAnotherLoadEndsTheCover() {
    var load = WebLoad()
    load.start()
    load.finish(url: page)
    load.start()
    load.failBeforeCommit(URLError(.timedOut), over: true)
    load.start()
    #expect(!load.covering)
    #expect(load.phase == .loading(0))
}

@Test func failuresSayWhatWentWrongInPlainWords() {
    let offline = WebFailure(error: URLError(.notConnectedToInternet))
    let slow = WebFailure(error: URLError(.timedOut))
    let gone = WebFailure(error: URLError(.cannotConnectToHost))
    #expect(offline?.reason == .offline)
    #expect(slow?.reason == .timedOut)
    #expect(gone?.reason == .unreachable)
    let details = [offline, slow, gone].compactMap { $0?.detail }
        + [404, 403, 502].map { WebFailure(reason: .status($0), url: page).detail }
    #expect(Set(details).count == 6)
    #expect(WebFailure(reason: .status(404), url: page).detail.contains("404"))
    #expect(WebFailure(reason: .status(502), url: page).detail.contains("502"))
}

@Test func linksLeaveTheAppOnlyWhenTheyLeaveTheShip() {
    let leaves = { (link: String, mainFrame: Bool) in
        ShipPage.leavesShip(URL(string: link)!, home: page, mainFrame: mainFrame)
    }
    #expect(!leaves("http://127.0.0.1:8080/apps/weather/forecast", true))
    #expect(!leaves("HTTP://127.0.0.1:9090/apps/talk", true))
    #expect(leaves("https://urbit.org/", true))
    #expect(!leaves("https://www.youtube.com/embed/x", false))
    #expect(leaves("mailto:~zod@urbit.org", true))
    #expect(leaves("tel:+15555550100", false))
    #expect(!leaves("about:blank", true))
    #expect(!leaves("blob:http://127.0.0.1:8080/1", true))
}

@Test func aPageCanBeReadBeforeItsImagesArriveAndKeepsShowingProgress() {
    var load = WebLoad()
    #expect(load.opening)
    load.start()
    load.progress(0.5)
    load.respond(status: 200)
    load.commit(url: page)
    #expect(load.opening)
    load.ready()
    #expect(!load.opening)
    #expect(load.phase == .loading(0.5))
    load.finish(url: page)
    #expect(load.phase == .shown)
}

@Test func readinessBeforeTheNewDocumentCommitsIsIgnored() {
    var load = WebLoad()
    load.start()
    load.ready()
    #expect(load.opening)
}

@Test func anErrorStatusFailsAsSoonAsItsPageCommitsAndStaysFailed() {
    var load = WebLoad()
    load.start()
    load.respond(status: 404)
    load.commit(url: page)
    #expect(load.phase == .failed(WebFailure(reason: .status(404), url: page)))
    load.ready()
    load.finish(url: page)
    #expect(load.phase == .failed(WebFailure(reason: .status(404), url: page)))
}

@Test func progressNeverRunsBackwardWithinALoadAndResetsOnTheNext() {
    var load = WebLoad()
    load.start()
    load.progress(0.6)
    load.progress(0.3)
    #expect(load.phase == .loading(0.6))
    load.finish(url: page)
    load.start()
    #expect(load.phase == .loading(0))
}

@Test func theOpeningCoverReturnsAfterAFailedFirstLoadButNotOnceAPageHasShown() {
    var load = WebLoad()
    load.start()
    load.fail(URLError(.timedOut))
    #expect(!load.opening)
    load.start()
    #expect(load.opening)
    load.finish(url: page)
    load.start()
    #expect(!load.opening)
}

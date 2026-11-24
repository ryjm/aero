import Foundation
import Testing
@testable import AeroKit

@Test func requestPostsJSONAuthenticated() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let json: JSONValue = .object(["op": .string("files"), "count": .int(3)])
    let response = ShipResponse(status: 201, contentType: "application/json", body: Data("{}".utf8))
    fake.scriptRoute("/apps/obelisk/files", method: "POST", responses: [response])
    let access: any ShipAccess = session
    #expect(try await access.request(.postJSON(json), path: try ShipPath("/apps/obelisk/files")) == response)
    let sent = try #require(fake.requests().last)
    #expect(sent.path == "/apps/obelisk/files")
    #expect(sent.method == "POST")
    #expect(sent.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.1")
    #expect(sent.headers["content-type"] == "application/json")
    #expect(sent.bodyData == json.utf8())
    try await session.close()
}

@Test(arguments: [Data("digraph { a -> b }".utf8), Data([0, 255, 128, 13, 10])])
func requestPostsRawBytesAuthenticated(_ body: Data) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let response = ShipResponse(status: 200, contentType: nil, body: body)
    fake.scriptRoute("/render", method: "POST", responses: [response])
    #expect(try await session.request(.post(body, contentType: "text/vnd.graphviz; charset=binary"), path: try ShipPath("/render")) == response)
    let sent = try #require(fake.requests().last)
    #expect(sent.path == "/render")
    #expect(sent.method == "POST")
    #expect(sent.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.1")
    #expect(sent.headers["content-type"] == "text/vnd.graphviz; charset=binary")
    #expect(sent.bodyData == body)
    try await session.close()
}

@Test(arguments: [
    ShipResponse(status: 200, contentType: "application/json; charset=utf-8", body: Data("{invalid".utf8)),
    ShipResponse(status: 200, contentType: nil, body: Data([0, 255, 128])),
    ShipResponse(status: 204, contentType: nil, body: Data()),
])
func requestReturnsRawResponse(_ response: ShipResponse) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.scriptRoute("/download", method: "GET", responses: [response])
    #expect(try await session.request(.get, path: try ShipPath("/download")) == response)
    let sent = try #require(fake.requests().last)
    #expect(sent.method == "GET")
    #expect(sent.bodyData.isEmpty)
    #expect(sent.headers["content-type"] == nil)
    try await session.close()
}

@Test(arguments: [400, 404, 422, 500])
func requestReturnsApplicationErrors(_ status: Int) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let body = Data((#"{"ok":false,"error":""# + String(repeating: "denied", count: 4000) + #""}"#).utf8)
    let response = ShipResponse(status: status, contentType: "application/json", body: body)
    fake.scriptRoute("/render", method: "POST", responses: [response])
    #expect(try await session.request(.postJSON(.null), path: try ShipPath("/render")) == response)
    #expect(fake.requests().map(\.path) == ["/~/login", "/render"])
    try await session.close()
}

private let replayRequests: [ShipRequest] = [
    .get,
    .postJSON(.object(["op": .string("files")])),
    .post(Data([0, 255, 128]), contentType: "application/octet-stream"),
    .delete,
    .deleteJSON(.object(["force": .bool(true)])),
]

private func wireMethod(_ request: ShipRequest) -> String {
    switch request {
    case .get: "GET"
    case .postJSON, .post, .postOnce: "POST"
    case .delete, .deleteJSON: "DELETE"
    }
}

@Test(arguments: [401, 403], replayRequests)
func requestRefreshesAuthenticationOnce(_ status: Int, _ request: ShipRequest) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let method = wireMethod(request)
    let response = ShipResponse(status: 200, contentType: "text/plain", body: Data("done".utf8))
    fake.scriptRoute("/render", method: method, responses: [ShipResponse(status: status, contentType: nil, body: Data()), response])
    #expect(try await session.request(request, path: try ShipPath("/render")) == response)
    let sent = fake.requests().filter { $0.path == "/render" }
    #expect(sent.count == 2)
    #expect(sent.map(\.method) == [method, method])
    #expect(sent.first?.bodyData == sent.last?.bodyData)
    #expect(sent.first?.headers["content-type"] == sent.last?.headers["content-type"])
    #expect(sent.map { $0.headers["cookie"] } == ["urbauth-~sampel-palnet=0vsession.1", "urbauth-~sampel-palnet=0vsession.2"])
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    try await session.close()
}

/// A form whose first copy may have applied is not resent after signing in again: the caller
/// checks its receipt first. A later request still signs in again.
@Test(arguments: [401, 403])
func sendOnceRequestReportsAnExpiredSignInWithoutResending(_ status: Int) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let form = Data("answer=good&operation-id=aero-1".utf8)
    let saved = ShipResponse(status: 200, contentType: "text/html", body: Data("saved".utf8))
    fake.scriptRoute("/apps/seer/actions/answer", method: "POST", responses: [ShipResponse(status: status, contentType: nil, body: Data()), saved])
    let receipt = ShipResponse(status: 200, contentType: "application/json", body: Data("{}".utf8))
    fake.scriptRoute("/receipt", method: "GET", responses: [ShipResponse(status: 401, contentType: nil, body: Data()), receipt])
    await #expect(throws: status == 401 ? AeroError.unauthorized : AeroError.forbidden) {
        try await session.request(.postOnce(form, contentType: "application/x-www-form-urlencoded"), path: try ShipPath("/apps/seer/actions/answer"))
    }
    #expect(fake.requests().filter { $0.path == "/apps/seer/actions/answer" }.count == 1)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    #expect(try await session.request(.get, path: try ShipPath("/receipt")) == receipt)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    #expect(fake.requests().filter { $0.path == "/apps/seer/actions/answer" }.count == 1)
    try await session.close()
}

@Test func requestReturnsForbiddenAfterRefresh() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let watch = try await session.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    let denied = ShipResponse(status: 403, contentType: "application/json", body: Data(#"{"ok":false,"error":"readonly"}"#.utf8))
    fake.scriptRoute("/render", method: "POST", responses: [ShipResponse(status: 403, contentType: nil, body: Data()), denied])
    #expect(try await session.request(.postJSON(.null), path: try ShipPath("/render")) == denied)
    #expect(fake.requests().filter { $0.path == "/render" }.count == 2)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    fake.pushFact(.int(165))
    #expect(try await firstEvent(watch) == .fact(id: 1, json: .int(165), mark: nil))
    try await session.unsubscribe(watch)
    try await session.close()
}

@Test func requestRepeatedUnauthorizedThrows() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.scriptRoute("/render", method: "POST", responses: Array(repeating: ShipResponse(status: 401, contentType: nil, body: Data()), count: 3))
    await #expect(throws: AeroError.unauthorized) {
        try await session.request(.postJSON(.null), path: try ShipPath("/render"))
    }
    #expect(fake.requests().map(\.path) == ["/~/login", "/render", "/~/login", "/render"])
    try await session.close()
}

@Test func requestRefreshFailureThrows() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.failNextLogin(400)
    fake.scriptRoute("/render", method: "GET", responses: [ShipResponse(status: 401, contentType: nil, body: Data())])
    await #expect(throws: AeroError.loginRejected(status: 400)) {
        try await session.request(.get, path: try ShipPath("/render"))
    }
    #expect(fake.requests().map(\.path) == ["/~/login", "/render", "/~/login"])
    try await session.close()
}

enum LoginRedirectCase: CaseIterable, Sendable {
    case refreshed, repeated, sentOnce
}

@Test(arguments: [false, true], LoginRedirectCase.allCases)
func requestLoginRedirectRefreshesOnce(_ absolute: Bool, _ redirectCase: LoginRedirectCase) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let redirect = ShipResponse(status: 307, contentType: nil, body: Data("login".utf8))
    let response = ShipResponse(status: 200, contentType: nil, body: Data("done".utf8))
    let location = (absolute ? fake.url.absoluteString : "") + "/~/login?redirect=/render"
    let repeated = redirectCase == .repeated
    fake.scriptRoute("/render", method: "POST", responses: [redirect], location: location)
    fake.scriptRoute("/render", method: "POST", responses: [repeated ? redirect : response], location: repeated ? location : nil, append: true)
    switch redirectCase {
    case .refreshed:
        #expect(try await session.request(.postJSON(.null), path: try ShipPath("/render")) == response)
    case .repeated:
        await #expect(throws: AeroError.unauthorized) {
            try await session.request(.postJSON(.null), path: try ShipPath("/render"))
        }
    case .sentOnce:
        // The form was dispatched: it is reported as an expired sign-in, neither resent nor called unsent.
        await #expect(throws: AeroError.unauthorized) {
            try await session.request(.postOnce(Data("answer=good".utf8), contentType: "application/x-www-form-urlencoded"), path: try ShipPath("/render"))
        }
        #expect(fake.requests().map(\.path) == ["/~/login", "/render"])
        #expect(fake.requests().map(\.method) == ["POST", "POST"])
        try await session.close()
        return
    }
    #expect(fake.requests().map(\.path) == ["/~/login", "/render", "/~/login", "/render"])
    #expect(fake.requests().map(\.method) == ["POST", "POST", "POST", "POST"])
    try await session.close()
}

@Test(arguments: ["/destination", "http://127.0.0.1:1/~/login"])
func requestReturnsOtherRedirectsWithoutFollowing(_ location: String) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let response = ShipResponse(status: 302, contentType: "text/plain", body: Data("moved".utf8))
    fake.scriptRoute("/render", method: "GET", responses: [response], location: location)
    #expect(try await session.request(.get, path: try ShipPath("/render")).status == response.status)
    #expect(fake.requests().map(\.path) == ["/~/login", "/render"])
    try await session.close()
}

@Test func requestBeforeLoginOrAfterCloseSendsNothing() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    await #expect(throws: AeroError.notAuthenticated) {
        try await session.request(.get, path: try ShipPath("/render"))
    }
    #expect(fake.requests().isEmpty)
    try await fake.login(session)
    try await session.close()
    let before = fake.requests()
    await #expect(throws: AeroError.closed) {
        try await session.request(.get, path: try ShipPath("/render"))
    }
    #expect(fake.requests() == before)
}

/// A `.postOnce` refused before any URL request exists is reported as unsent, through a scope too.
@Test func sendOnceRefusedBeforeDispatchIsReportedUnsent() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    let scope = ModuleScope(session)
    let form = ShipRequest.postOnce(Data("answer=good&operation-id=aero-1".utf8), contentType: "application/x-www-form-urlencoded")
    let path = try ShipPath("/apps/seer/actions/answer")
    await #expect(throws: ShipRequestNotSent(reason: .refused(.notAuthenticated))) {
        try await session.request(form, path: path)
    }
    await #expect(throws: ShipRequestNotSent(reason: .refused(.notAuthenticated))) {
        try await scope.request(form, path: path)
    }
    #expect(fake.requests().isEmpty)
    try await fake.login(session)
    let signedIn = fake.requests()
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await session.request(form, path: path)
    }
    await #expect(throws: ShipRequestNotSent(reason: .cancelled)) { try await cancelled.value }
    await scope.end()
    await #expect(throws: ShipRequestNotSent(reason: .refused(.closed))) {
        try await scope.request(form, path: path)
    }
    try await session.close()
    await #expect(throws: ShipRequestNotSent(reason: .refused(.closed))) {
        try await session.request(form, path: path)
    }
    #expect(fake.requests() == signedIn)
}

@Test(arguments: replayRequests)
func shipAccessDispatchesRequestThroughScope(_ request: ShipRequest) async throws {
    let response = ShipResponse(status: 422, contentType: "text/plain", body: Data([0, 255]))
    let underlying = CountingShipAccess(requestResponse: response)
    let scope = ModuleScope(underlying)
    let access: any ShipAccess = scope
    let path = try ShipPath("/render")
    #expect(try await access.request(request, path: path) == response)
    #expect(await underlying.requests == [request])
    #expect(await underlying.requestRoutes == [ShipRoute(path)])
    await scope.end()
    let failing = CountingShipAccess(requestError: .unauthorized)
    let failingScope = ModuleScope(failing)
    await #expect(throws: AeroError.unauthorized) {
        try await failingScope.request(request, path: path)
    }
    await failingScope.end()
}

@Test func scopeForwardsRouteWithQuery() async throws {
    let response = ShipResponse(status: 200, contentType: nil, body: Data())
    let underlying = CountingShipAccess(requestResponse: response)
    let scope = ModuleScope(underlying)
    let route = try ShipRoute(try ShipPath("/apps/urgit/api")).appending("My Repo").adding(query: "ref", "main")
    #expect(try await scope.request(.delete, route: route) == response)
    #expect(await underlying.requests == [.delete])
    #expect(await underlying.requestRoutes == [route])
    await scope.end()
}

@Test func requestSendsTheEncodedRouteTarget() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let route = try ShipRoute(try ShipPath("/apps/urgit/api"))
        .appending(contentsOf: ["repository", "My Repo", "file", "docs", "Read Me.md"])
        .adding(query: "ref", "refs/heads/feat/x")
        .adding(query: "raw", "")
    let target = "/apps/urgit/api/repository/My%20Repo/file/docs/Read%20Me.md?ref=refs%2Fheads%2Ffeat%2Fx&raw="
    let response = ShipResponse(status: 200, contentType: "application/json", body: Data(#"{"ok":true}"#.utf8))
    fake.scriptRoute(target, method: "GET", responses: [response])
    #expect(try await session.request(.get, route: route) == response)
    let sent = try #require(fake.requests().last)
    #expect(sent.path == target)
    #expect(sent.method == "GET")
    #expect(sent.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.1")
    #expect(sent.bodyData.isEmpty)
    try await session.close()
}

@Test func requestDeleteWithoutBodySendsNoContentType() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let response = ShipResponse(status: 204, contentType: nil, body: Data())
    fake.scriptRoute("/apps/urgit/api/repository/demo", method: "DELETE", responses: [response])
    #expect(try await session.request(.delete, path: try ShipPath("/apps/urgit/api/repository/demo")) == response)
    let sent = try #require(fake.requests().last)
    #expect(sent.path == "/apps/urgit/api/repository/demo")
    #expect(sent.method == "DELETE")
    #expect(sent.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.1")
    #expect(sent.headers["content-type"] == nil)
    #expect(sent.bodyData.isEmpty)
    try await session.close()
}

@Test func requestDeleteJSONSendsMethodBodyAndContentType() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let json: JSONValue = .object(["force": .bool(true), "reason": .string("stale")])
    let response = ShipResponse(status: 200, contentType: "application/json", body: Data("{}".utf8))
    let route = try ShipRoute(try ShipPath("/apps/urgit/api/repository")).appending("demo").adding(query: "ref", "refs/heads/x")
    fake.scriptRoute("/apps/urgit/api/repository/demo?ref=refs%2Fheads%2Fx", method: "DELETE", responses: [response])
    #expect(try await session.request(.deleteJSON(json), route: route) == response)
    let sent = try #require(fake.requests().last)
    #expect(sent.path == "/apps/urgit/api/repository/demo?ref=refs%2Fheads%2Fx")
    #expect(sent.method == "DELETE")
    #expect(sent.headers["content-type"] == "application/json")
    #expect(sent.bodyData == json.utf8())
    try await session.close()
}

@Test(arguments: [false, true])
func requestLoginRedirectWithQueryIsUnauthorized(_ absolute: Bool) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let route = try ShipRoute(try ShipPath("/apps/urgit/api/repository")).appending("My Repo").adding(query: "ref", "feat/x")
    let target = "/apps/urgit/api/repository/My%20Repo?ref=feat%2Fx"
    let redirect = ShipResponse(status: 307, contentType: nil, body: Data("login".utf8))
    let location = (absolute ? fake.url.absoluteString : "") + "/~/login?redirect=" + target
    fake.scriptRoute(target, method: "GET", responses: [redirect, redirect], location: location)
    await #expect(throws: AeroError.unauthorized) {
        try await session.request(.get, route: route)
    }
    #expect(fake.requests().map(\.path) == ["/~/login", target, "/~/login", target])
    try await session.close()
}

@Test(arguments: [ShipRequest.get, .delete, .deleteJSON(.null)])
func requestUnauthorizedStatusOnRouteIsUnauthorized(_ request: ShipRequest) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let route = try ShipRoute(try ShipPath("/apps/urgit/api")).appending("Caps").adding(query: "q", "a b")
    let target = "/apps/urgit/api/Caps?q=a%20b"
    let denied = ShipResponse(status: 401, contentType: nil, body: Data())
    fake.scriptRoute(target, method: wireMethod(request), responses: [denied, denied])
    await #expect(throws: AeroError.unauthorized) {
        try await session.request(request, route: route)
    }
    #expect(fake.requests().map(\.path) == ["/~/login", target, "/~/login", target])
    #expect(fake.requests().map(\.method) == ["POST", wireMethod(request), "POST", wireMethod(request)])
    try await session.close()
}

@Test func endedScopeRejectsRequests() async throws {
    let underlying = CountingShipAccess()
    let scope = ModuleScope(underlying)
    await scope.end()
    await #expect(throws: AeroError.closed) {
        try await scope.request(.get, path: try ShipPath("/render"))
    }
    #expect(await underlying.requests.isEmpty)
}

@Test func requestCancellationBeforeSendingSendsNothing() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await session.request(.get, path: try ShipPath("/render"))
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(fake.requests().map(\.path) == ["/~/login"])
    try await session.close()
}

@Test func requestCancellationDuringRefreshStopsReplay() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.setHoldLogin(true)
    fake.scriptRoute("/render", method: "POST", responses: [ShipResponse(status: 401, contentType: nil, body: Data())])
    let task = Task {
        try await session.request(.postJSON(.null), path: try ShipPath("/render"))
    }
    defer { task.cancel() }
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
    task.cancel()
    fake.releaseLogin()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(fake.requests().map(\.path) == ["/~/login", "/render", "/~/login"])
    try await session.close()
}

@Test func requestSharesConcurrentRefresh() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.setHoldLogin(true)
    let response = ShipResponse(status: 200, contentType: nil, body: Data("done".utf8))
    for path in ["/first", "/second"] {
        fake.scriptRoute(path, method: "POST", responses: [ShipResponse(status: 401, contentType: nil, body: Data()), response])
    }
    let first = Task {
        try await session.request(.postJSON(.string("first")), path: try ShipPath("/first"))
    }
    defer { first.cancel() }
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
    let second = Task {
        try await session.request(.postJSON(.string("second")), path: try ShipPath("/second"))
    }
    defer { second.cancel() }
    try await waitFor { await session.sharedLogins == 1 }
    fake.releaseLogin()
    #expect(try await first.value == response)
    #expect(try await second.value == response)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    for path in ["/first", "/second"] {
        let sent = fake.requests().filter { $0.path == path }
        #expect(sent.count == 2)
        #expect(sent.first?.bodyData == sent.last?.bodyData)
        #expect(sent.map { $0.headers["cookie"] } == ["urbauth-~sampel-palnet=0vsession.1", "urbauth-~sampel-palnet=0vsession.2"])
    }
    try await session.close()
}

/// A form lost on the network may have arrived, so a `.postOnce` is not called unsent either.
@Test(arguments: [ShipRequest.postJSON(.null), .postOnce(Data("answer=good".utf8), contentType: "application/x-www-form-urlencoded")])
func requestTransportFailureDoesNotReplay(_ request: ShipRequest) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.dropRoute("/render", method: "POST")
    await #expect(throws: AeroError.http(status: 0, body: "")) {
        try await session.request(request, path: try ShipPath("/render"))
    }
    #expect(fake.requests().map(\.path) == ["/~/login", "/render"])
    try await session.close()
}

@Test func requestCancellationDuringHeldResponseStopsReplay() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.holdNextScrys(1)
    let task = Task {
        try await session.request(.get, path: try ShipPath("/~/scry/seer/held.json"))
    }
    defer { task.cancel() }
    try await waitFor { fake.heldScryCount() == 1 }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    fake.releaseHeldScrys(status: 401)
    #expect(fake.requests().map(\.path) == ["/~/login", "/~/scry/seer/held.json"])
    try await session.close()
}

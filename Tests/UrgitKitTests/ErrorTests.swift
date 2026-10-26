import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

private func thrown(_ fake: FakeAccess) async -> (any Error)? {
    do {
        _ = try await UrgitClient(fake).repository(try repo("aero"))
        return nil
    } catch {
        return error
    }
}

@Test func urgitErrorBodyMapsToRejected() async throws {
    let fake = FakeAccess(response: try Fixture.response("error-404.json", status: 404))
    let error = await thrown(fake) as? UrgitError
    #expect(error == .rejected(status: 404, message: "repository not found"))
}

@Test func otherStatusesWithUrgitBodiesKeepTheirStatus() async throws {
    let body = Data(#"{"error":"blame is available for text files up to 256 KiB and 10,000 lines"}"#.utf8)
    let fake = FakeAccess(response: ShipResponse(status: 422, contentType: "application/json; charset=utf-8", body: body))
    let error = await thrown(fake) as? UrgitError
    #expect(error == .rejected(status: 422, message: "blame is available for text files up to 256 KiB and 10,000 lines"))
}

@Test func eyreCrashPageMapsToUnexpectedStatus() async throws {
    let fake = FakeAccess(response: try Fixture.response("eyre-500.html", status: 500, contentType: "text/html"))
    let error = await thrown(fake) as? UrgitError
    #expect(error == .unexpectedStatus(500))
}

@Test func notFoundWithoutUrgitBodyMapsToUnexpectedStatus() async throws {
    let fake = FakeAccess(response: ShipResponse(status: 404, contentType: "text/html", body: Data("<h1>404</h1>".utf8)))
    #expect(await thrown(fake) as? UrgitError == .unexpectedStatus(404))
    let wrongShape = FakeAccess(response: ShipResponse(status: 404, contentType: nil, body: Data(#"{"error":7}"#.utf8)))
    #expect(await thrown(wrongShape) as? UrgitError == .unexpectedStatus(404))
}

@Test func unparsableSuccessBodyIsMalformedAtRoot() async throws {
    let fake = FakeAccess(response: ShipResponse(status: 200, contentType: "application/json", body: Data("{invalid".utf8)))
    guard case let .malformed(status, path, _)? = await thrown(fake) as? UrgitError else {
        Issue.record("expected malformed")
        return
    }
    #expect(status == 200)
    #expect(path == "$")
}

@Test func successBodyOfTheWrongShapeIsMalformedWithAPath() async throws {
    let fake = FakeAccess(response: ShipResponse(status: 200, contentType: "application/json", body: Data(#"{"name":"aero"}"#.utf8)))
    guard case let .malformed(status, path, _)? = await thrown(fake) as? UrgitError else {
        Issue.record("expected malformed")
        return
    }
    #expect(status == 200)
    #expect(path == "$.owner")
}

@Test func aeroErrorsPassThroughUntouched() async throws {
    let fake = FakeAccess(failure: AeroError.unauthorized)
    #expect(await thrown(fake) as? AeroError == .unauthorized)
    let closed = FakeAccess(failure: AeroError.closed)
    #expect(await thrown(closed) as? AeroError == .closed)
}

@Test func cancellationPassesThroughUntouched() async throws {
    let fake = FakeAccess(failure: CancellationError())
    #expect(await thrown(fake) is CancellationError)
}

@Test func urgitErrorDescribesItself() throws {
    #expect(UrgitError.rejected(status: 404, message: "ref not found").description.contains("404"))
    #expect(UrgitError.rejected(status: 404, message: "ref not found").description.contains("ref not found"))
    #expect(UrgitError.unexpectedStatus(500).description.contains("500"))
    let malformed = UrgitError.malformed(status: 200, path: "$.changes[3].oldContent", reason: "invalid base64")
    #expect(malformed.description.contains("$.changes[3].oldContent"))
    #expect(malformed.description.contains("invalid base64"))
    let wrong = UrgitError.wrongCommit(requested: .clay(try clay(1234)), received: .clay(try clay(1)))
    #expect(wrong.description.contains("r1234"))
    #expect(wrong.description.hasSuffix("r1"))
}

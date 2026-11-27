import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test func seerSettingsFormsMatchWebCommandsNotJustRouteNames() throws {
    let epoch = try #require(SeerEpoch("~2026.11.23"))
    let cases: [(SeerSettingsAction, String, String, [String:String], Bool)] = [
        (.requestLogin(.codex), "request-login", "request-login", ["provider":"codex", "return":"settings"], false),
        (.retryLogin(id:"login-codex"), "retry-login", "retry-login", ["login-id":"login-codex", "return":"settings"], false),
        (.cancelLogin(id:"login-codex"), "cancel-login", "cancel-login", ["login-id":"login-codex", "return":"settings"], false),
        (.submitLoginCode(id:"login-claude", code:""), "submit-login-code", "submit-login-code", ["login-id":"login-claude", "code":"", "return":"settings"], false),
        (.requestLogout(.claude), "request-logout", "clear-account", ["provider":"claude", "return":"settings"], true),
        (.refreshCatalog(.codex), "refresh-catalog", "refresh-catalog", ["provider":"codex", "return":"settings"], true),
        (.importAccount(.codex, credentials:""), "import-account", "import-account", ["provider":"codex", "credentials":"", "return":"settings"], false),
        (.archiveOrphanContexts, "archive-orphan-contexts", "archive-orphan-contexts", [:], true),
        (.collectRetained, "collect-retained", "collect-retained", [:], true),
        (.retireOperationEpoch, "retire-operation-epoch", "retire-operation-epoch", [:], false),
    ]
    for (action, route, semantic, fields, allowsNoChange) in cases {
        let envelope = try SeerEnvelope(action: .settings(action), epoch: epoch)
        let id = envelope.operation.rawValue
        #expect(envelope.postRoute.target == "/apps/seer/actions/" + route)
        #expect(SeerTestShip.decode(envelope.body) == fields.merging(["operation-id": id, "idempotency-epoch": epoch.rawValue]) { _, v in v })
        func receipt(_ action: String, _ reason: String = "ok", effect: String = "none") -> SeerReceipt {
            SeerReceipt(epoch: epoch.rawValue, operation: id, action: action, status: "ok", reason: reason, effect: effect)
        }
        let ok = receipt(semantic), unchanged = receipt(semantic, "no-change")
        #expect(ok.result(for: envelope) == .confirmed(ok))
        #expect(unchanged.result(for: envelope) == (allowsNoChange ? .confirmed(unchanged) : .unknown(nil)))
        #expect(receipt(semantic, effect: "committed").result(for: envelope) == .unknown(nil))
        if route != semantic { #expect(receipt(route).result(for: envelope) == .unknown(nil)) }
    }
}

@Test @MainActor func seerImportValidationPageIsNotAnAccountOrAnUncertainDelivery() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = SeerStore(client: SeerClient(access: ship, our: try #require(Ship("~zod"))), openWeb: {})
    await ship.drop(.htmlWithoutReceipt)
    let choice = try await SeerProviderChoice(epoch: store.client.currentEpoch(), provider: .codex, slot: nil, login: nil)
    let task = try #require(store.submit(.importAccount(.codex, credentials: ""), for: .account(choice)))
    guard case let .refused(reason) = await task.value else { Issue.record("A completed validation page and matching receipt miss did not apply the import"); return }
    #expect(reason.contains("credentials"))
    #expect(!store.mutationPending)
    #expect(store.contentRevision == 0)
    #expect(await ship.posts.map(\.route) == ["import-account"])
    #expect(await ship.receiptQueries.count == 1)
}

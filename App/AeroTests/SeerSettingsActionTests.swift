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

@Test @MainActor func seerSettingsLooksUpOnlyDispatchedFormsAndNeverRepostsAfterForbidden() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let owner = try #require(await ship.queue.first?.owner)
    let store = SeerStore(client: SeerClient(access: ship, our: owner), openWeb: {})
    let choice = try await SeerProviderChoice(epoch: store.client.currentEpoch(), provider: .codex, slot: nil, login: nil)
    await ship.drop(.notAdmitted)
    let unsent = try #require(store.submit(.requestLogin(.codex), for: .account(choice)))
    if case .notSent = await unsent.value {} else { Issue.record("A transport refusal before dispatch is not an unknown sign-in") }
    #expect(await ship.posts.isEmpty)
    #expect(await ship.receiptQueries.isEmpty)

    await ship.drop(.forbiddenResponse)
    let sent = try #require(store.submit(.requestLogin(.codex), for: .account(choice)))
    #expect(await sent.value == .unknown)
    #expect(store.submit(.requestLogin(.codex), for: .account(choice)) == nil)
    let check = try #require(store.checkMutation())
    #expect(await check.value == .unknown)
    let post = try #require(await ship.posts.first)
    let query = ["operation-id": try #require(post.form["operation-id"]), "idempotency-epoch": choice.epoch.rawValue]
    #expect(await ship.receiptQueries == [query, query])
    #expect(await ship.posts.map(\.route) == ["request-login"])
}

@Test func pastedSignInTextReachesTheFormUnchanged() throws {
    let epoch = try #require(SeerEpoch("~2026.11.23"))
    let pasted = "{\"token\": \"sample+value&more=1%20\",\n \"note\": \"naïve\"}"
    let account = try SeerEnvelope(action: .settings(.importAccount(.claude, credentials: pasted)), epoch: epoch)
    #expect(SeerTestShip.decode(account.body)["credentials"] == pasted)
    let login = try SeerEnvelope(action: .settings(.submitLoginCode(id: "login-claude", code: "sample#code+1")), epoch: epoch)
    #expect(SeerTestShip.decode(login.body)["code"] == "sample#code+1")
}

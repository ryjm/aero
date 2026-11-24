import Foundation
import Testing
@testable import Aero
@testable import AeroKit

private func profile() throws -> SeerModel {
    try SeerModel(SeerCursor(JSONValue.parse(Data(#"{"model_id":"mini","label":"Mini","role":"smol","provider":"codex"}"#.utf8))))
}

@Test @MainActor func seerFollowedAssistantCanAskButCannotRequestAnEdit() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = SeerStore(client: SeerClient(access: ship, our: try #require(Ship("~zod"))), openWeb: {})
    let card = try seerCard("~nec", "practice", "remote")
    let model = try profile()
    func ask(_ mode: String) -> SeerAction { .assistant(.askCard(card, mode: mode, model: model, question: "Why & when?", sources: ["ctx-one"], maxBytes: 32_768, excerptBytes: 8_192, origin: "review")) }
    let edit = try #require(store.submit(ask("edit")))
    guard case .notSent = await edit.value else { Issue.record("Cannot edit a followed card"); return }
    #expect(await ship.posts.isEmpty)
    await ship.drop(.beforeShip)
    let question = try #require(store.submit(ask("ask")))
    #expect(await question.value == .unknown)
    let post = try #require(await ship.posts.first)
    let id = try #require(post.form["operation-id"])
    #expect(post.route == "ask-card")
    #expect(post.form == ["owner":"~nec", "stack":"practice", "item":"remote", "return":"review", "mode":"ask", "model":"mini", "question":"Why & when?", "context-ctx-one":"1", "max-bytes":"32768", "excerpt-bytes":"8192", "operation-id":id, "idempotency-epoch":"~2026.11.23..21.00.00"])
    await ship.retire(to: "~2026.11.24")
    let check = try #require(store.checkMutation())
    #expect(await check.value == .unknown)
    #expect(store.submit(ask("ask")) == nil)
    #expect(await ship.posts.count == 1)
    #expect(await ship.receiptQueries.allSatisfy { $0["operation-id"] == id && $0["idempotency-epoch"] == "~2026.11.23..21.00.00" })
}

@Test func seerSourceFormsPreserveKindAndScope() throws {
    let epoch = try #require(SeerEpoch("~2026.11.23"))
    let scope = SeerSource.Scope.stack(owner:"~zod", stack:"practice", card:"remote")
    let source = try SeerSource(SeerCursor(JSONValue.parse(Data(#"{"context_id":"ctx-one","scope":{"kind":"stack","owner":"~zod","stack_id":"practice","card_id":"remote"},"kind":"note","label":"Notes","status":"ready","active":true}"#.utf8))))
    let existing = ["owner":"~zod", "stack":"practice", "context-id":"ctx-one"]
    let cases: [(SeerAssistantAction,String,[String:String])] = [
        (.addSource(.capture("draft"), .localFile(name:"notes.txt", text:"Hello + &"), label:"Local"),"add-context-source",["scope-kind":"capture","scope-id":"draft","return":"inbox","label":"Local","kind":"file","locator":"notes.txt","content":"Hello + &"]),
        (.addSource(scope, .webPage("https://example.org/notes"), label:"Web"),"add-context-source",["owner":"~zod","stack":"practice","card":"remote","label":"Web","kind":"web","web-locator":"https://example.org/notes"]),
        (.removeSource(source),"remove-context-source",existing), (.retrySource(source),"retry-context-source",existing), (.refreshSource(source),"refresh-context-source",existing),
        (.renameSource(source,label:"New"),"rename-context-source",existing.merging(["label":"New"]) { _,v in v }),
        (.shareSource(source,providers:[.claude]),"set-context-egress",existing.merging(["claude":"1"]) { _,v in v }),
    ]
    for (action, route, fields) in cases {
        let form = try SeerEnvelope(action:.assistant(action), epoch:epoch)
        #expect(form.postRoute.target == "/apps/seer/actions/" + route)
        #expect(SeerTestShip.decode(form.body) == fields.merging(["operation-id":form.operation.rawValue,"idempotency-epoch":epoch.rawValue]) { _,v in v })
        let receipt = SeerReceipt(epoch:epoch.rawValue, operation:form.operation.rawValue, action:route, status:"ok", reason:"ok", effect:"none")
        #expect(receipt.result(for:form) == .confirmed(receipt))
    }
}

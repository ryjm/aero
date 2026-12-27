import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test @MainActor func seerFollowedAssistantCanAskButCannotRequestAnEdit() async throws {
    let card = try seerCard("~nec", "remote", "reviewed")
    let rig = try await QuestionRig(card: card)
    let store = rig.store, ship = rig.ship
    let editChoice = try await rig.choice(mode: "edit")
    let edit = try #require(rig.submit(editChoice))
    guard case .notSent = await edit.value else { Issue.record("Cannot edit a followed card"); return }
    #expect(await ship.posts.isEmpty)
    await ship.drop(.beforeShip)
    let ask = try await rig.choice()
    let question = try #require(rig.submit(ask))
    #expect(await question.value == .unknown)
    let post = try #require(await ship.posts.first)
    let id = try #require(post.form["operation-id"])
    #expect(post.route == "ask-card")
    #expect(post.form == ["owner":"~nec", "stack":"remote", "item":"reviewed", "return":"stack", "mode":"ask", "model":"mini", "question":"Why & when?", "context-ctx-one":"1", "max-bytes":"32768", "excerpt-bytes":"8192", "operation-id":id, "idempotency-epoch":"~2026.11.23..21.00.00"])
    await ship.retire(to: "~2026.11.24")
    let check = try #require(store.checkMutation())
    #expect(await check.value == .unknown)
    #expect(rig.submit(ask) == nil)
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

@Test func anUnsavedSourceEditLastsUntilTheShipsOwnValuesChange() throws {
    func source(label: String = "Notes", status: String = "ready", snapshot: String = "0v1", updated: String = "~2026.11.23") throws -> SeerSource {
        try SeerSource(SeerCursor(JSONValue.parse(Data("""
        {"context_id":"ctx-one","scope":{"kind":"stack","owner":"~zod","stack_id":"practice","card_id":"remote"},"kind":"note",
         "label":"\(label)","status":"\(status)","active":true,"snapshot_ref":"\(snapshot)","updated_at":"\(updated)"}
        """.utf8))))
    }
    var draft = SeerSourceDraft()
    draft.observe(try source(status: "working"))
    #expect(draft.label == "Notes")
    draft.label = "Chart notes"
    draft.providers = [.codex]
    let edited = draft
    draft.observe(try source(status: "ready", updated: "~2026.11.24"))
    #expect(draft == edited)
    draft.observe(try source(snapshot: "0v2"))
    #expect(draft.label == "Notes")
    #expect(draft.providers.isEmpty)
    draft.label = "Chart notes"
    draft.observe(try source(label: "Renamed", snapshot: "0v2"))
    #expect(draft.label == "Renamed")
}

@Test func aPollRidesOutAFewLostReadsButNotARefusal() {
    var patience = SeerPollPatience()
    let answers = (0..<6).map { _ in patience.allowsAnotherRead(after: AeroError.http(status: 503, body: "")) }
    #expect(answers == [true, true, true, true, true, false])
    patience = SeerPollPatience()
    let others: [AeroError] = [.http(status: 0, body: ""), .http(status: 404, body: ""), .unauthorized]
    let verdicts = others.map { patience.allowsAnotherRead(after: $0) }
    #expect(verdicts == [true, false, false])
}

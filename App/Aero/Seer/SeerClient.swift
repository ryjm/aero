import Foundation
import AeroKit

/// Every POST for an intent uses its original encoded form, epoch and operation ID.
struct SeerClient: Sendable {
    let access: any ShipAccess
    let our: Ship

    /// Decoding thousands of cards takes longer than a frame, so it stays off the caller's actor, the main one.
    @concurrent func library() async throws -> SeerLibrary {
        try SeerLibrary(try await json("/seer/stacks.json"), our: our)
    }

    @concurrent func queue() async throws -> [CardKey] {
        try CardKey.queue(try await json("/seer/update-review.json"))
    }

    /// Decodes a long fact off the main actor. The store decodes a short one in the turn it arrives in, because a wait
    /// for another thread would let a reply that came after it be handled first.
    @concurrent func primaryFact(_ json: JSONValue) async throws -> SeerPrimaryFact {
        try SeerPrimaryFact(json)
    }

    func renderedHead() async throws -> SeerRenderedHead {
        try SeerRenderedHead.read(try await renderReview())
    }

    /// The review page, whose first render of the head records when it was shown (`stamp-shown`, A:1727–1745): the
    /// time an answer to that card logs. Where the ship checks answers, the page is read for that alone.
    @discardableResult
    func renderReview() async throws -> Data {
        let response = try await access.request(.get, path: ShipPath("/apps/seer/review"))
        if response.status == 401 { throw AeroError.unauthorized }
        if response.status == 403 { throw AeroError.forbidden }
        guard (200..<300).contains(response.status) else { throw AeroError.http(status: response.status, body: "") }
        guard response.contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() == "text/html" else {
            throw SeerDecodeError(path: "/apps/seer/review", reason: "expected HTML")
        }
        return response.body
    }

    /// Failure (including cancellation) here means no POST was dispatched.
    func prepare(_ action: SeerAction) async throws -> SeerEnvelope {
        try Task.checkCancellation()
        if case let .assistant(form) = action, !form.permits(our) { throw SeerFormError.notOwner }
        if case let .inbox(.cancelChange(_, owner)) = action, owner != our { throw SeerFormError.notOwner }
        if case let .rwkvPredictions(batch) = action {
            return try SeerEnvelope(action: action, epoch: batch.epoch)
        }
        let envelope = try await SeerEnvelope(action: action, epoch: currentEpoch())
        try Task.checkCancellation()
        return envelope
    }

    func currentEpoch() async throws -> SeerEpoch {
        try Self.epoch(in: await json("/~/scry/seer/agent-context.json"))
    }

    private static func epoch(in context: JSONValue) throws -> SeerEpoch {
        let raw = try SeerCursor(context).field("idempotency_epoch").string()
        guard let epoch = SeerEpoch(raw) else { throw SeerDecodeError(path: "idempotency_epoch", reason: "expected @da text") }
        return epoch
    }

    func settingsContext() async throws -> (epoch: SeerEpoch, accounts: [SeerProvider: SeerAccount]?) {
        let context = try await json("/~/scry/seer/agent-context.json")
        return (try Self.epoch(in: context), try? SeerAccount.all(context))
    }

    func logins() async throws -> [SeerLogin] {
        try await noun("/~/scry/seer/logins.noun", decode: SeerLogin.all)
    }

    func accountSlots() async throws -> [SeerProvider: SeerAccountSlot] {
        try await noun("/~/scry/seer/accounts.noun", decode: SeerAccountSlot.all)
    }

    private func noun<T>(_ path: String, decode: (SeerNoun) throws -> T) async throws -> T {
        let response = try await access.request(.get, path: ShipPath(path))
        guard (200..<300).contains(response.status) else { throw AeroError.http(status: response.status, body: "") }
        let type = response.contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased()
        guard type == "application/x-urb-jam" || type == "application/octet-stream" else {
            throw SeerDecodeError(path: path, reason: "expected a jammed map")
        }
        guard response.body.count <= SeerNoun.maximumJamBytes else {
            throw SeerDecodeError(path: path, reason: "read exceeded its byte limit")
        }
        do {
            return try decode(SeerNoun.cue(Array(response.body)))
        } catch {
            throw SeerDecodeError(path: path, reason: "invalid Settings data")
        }
    }

    func read(_ query: SeerReadQuery) async throws -> [SeerCursor] {
        var query = query
        var seen = Set([query.cursor].compactMap { $0 })
        var rows: [SeerCursor] = []
        for _ in 0..<64 {
            try Task.checkCancellation()
            let path = try query.path
            let page = try SeerReadPage(try await json("/~/scry/seer\(path.wire).json"), kind: query.kind)
            guard page.rows.count <= query.limit else { throw SeerDecodeError(path: "agent-read", reason: "row limit exceeded") }
            rows.append(contentsOf: page.rows)
            guard let next = page.nextCursor else { return rows }
            guard seen.insert(next).inserted else { throw SeerDecodeError(path: "agent-read", reason: "repeated cursor") }
            query.cursor = next
        }
        throw SeerDecodeError(path: "agent-read", reason: "page limit exceeded")
    }

    func models() async throws -> [SeerModel] {
        try await read(SeerReadQuery(kind: .model)).map(SeerModel.init)
    }

    func lookup(operation: String, epoch: SeerEpoch, digest: String?) async throws -> SeerActivityRecord {
        var route = try ShipRoute(ShipPath("/apps/seer/operation-result"))
            .adding(query: "idempotency-epoch", epoch.rawValue)
            .adding(query: "operation-id", operation)
        if let digest { route = try route.adding(query: "digest", digest) }
        let response = try await access.request(.get, route: route)
        guard (200..<300).contains(response.status) else { throw AeroError.http(status: response.status, body: "") }
        let record = try SeerActivityRecord(JSONValue.parse(response.body))
        let receipt = record.receipt
        guard receipt.epoch == epoch.rawValue, receipt.operation == operation else {
            throw SeerDecodeError(path: "/apps/seer/operation-result", reason: "receipt identity mismatch")
        }
        if let digest, receipt.action != "unknown", record.digest != digest {
            guard record.digest != nil, receipt.status == "conflict", receipt.reason == "operation-digest-conflict", receipt.effect == "none" else {
                throw SeerDecodeError(path: "/apps/seer/operation-result", reason: "request fingerprint mismatch")
            }
        }
        return record
    }

    /// `watch` fences every send of this form, first and replay: the session sends it only while that primary
    /// watch is live by what the session itself has read, in the turn that would send it.
    func perform(_ envelope: SeerEnvelope, whileLive watch: Subscription.ID,
                 stillCurrent: @Sendable () async -> Bool = { true }) async -> SeerWriteResult {
        guard !Task.isCancelled else { return .notSent }
        let status: Int
        do {
            // The transport refused this first send before any request existed: nothing to look up or replay.
            guard let answered = try await post(envelope, whileLive: watch) else { return .notSent }
            status = answered
        } catch AeroError.http(status: 0, body: _) {
            return await lookupAndReplayIfMissing(envelope, whileLive: watch, stillCurrent: stillCurrent)
        } catch {
            // Auth, network, cancellation after dispatch and other errors do not retract a dispatched form.
            return await lookup(envelope)
        }
        // A completed HTTP response, including an explanatory HTML page, never triggers an automatic replay.
        return await lookup(envelope, answered: status)
    }

    func retryMissing(_ envelope: SeerEnvelope, after receipt: SeerReceipt, whileLive watch: Subscription.ID,
                      stillCurrent: @Sendable () async -> Bool = { true }) async -> SeerWriteResult {
        guard envelope.canReplay(after: receipt) else { return await lookup(envelope) }
        return await lookupAndReplayIfMissing(envelope, whileLive: watch, stillCurrent: stillCurrent)
    }

    private func lookupAndReplayIfMissing(_ envelope: SeerEnvelope, whileLive watch: Subscription.ID,
                                          stillCurrent: @Sendable () async -> Bool) async -> SeerWriteResult {
        let result = await lookup(envelope)
        guard case let .unknown(receipt) = result, envelope.canReplay(after: receipt),
              !Task.isCancelled, await stillCurrent(), !Task.isCancelled else { return result }
        // A delayed first delivery can race this GET. The ship, not this check, deduplicates the two arrivals.
        // A replay refused unsent settles nothing: the lookup below still decides.
        let status = try? await post(envelope, whileLive: watch)
        return await lookup(envelope, answered: status)
    }

    /// Sends `envelope` once; every Seer form, grade, library or prediction batch, leaves the app here. The transport
    /// must not resend it after signing in again: only a grade's receipt and current-card checks may send the same bytes
    /// again, and a library form or prediction batch is never sent again. Every send uses the envelope's own route and
    /// bytes.
    ///
    /// Returns the ship's response, or nil when the form was refused before any request existed for it
    /// (`ShipRequestNotSent`, or this task was cancelled first), so the ship cannot have received it. Any error thrown
    /// may have followed dispatch: only the form's receipt decides its outcome. The caller's isolation is inherited, so
    /// a send follows the caller's last check without another actor hop.
    func send(_ envelope: SeerEnvelope, whileLive watch: Subscription.ID? = nil,
              isolation: isolated (any Actor)? = #isolation) async throws -> ShipResponse? {
        guard !Task.isCancelled else { return nil }
        do {
            return try await access.request(.postOnce(envelope.body, contentType: "application/x-www-form-urlencoded", whileLive: watch),
                                            route: envelope.postRoute)
        } catch is ShipRequestNotSent {
            return nil
        }
    }

    /// `send`, keeping the ship's HTTP status: a grade's or library form's page is not its outcome.
    func post(_ envelope: SeerEnvelope, whileLive watch: Subscription.ID? = nil,
              isolation: isolated (any Actor)? = #isolation) async throws -> Int? {
        try await send(envelope, whileLive: watch)?.status
    }

    /// The lookup after a delivery the ship answered with `status`. A desk without the route that checks answers
    /// answers it 404 and records nothing for that delivery (desk 9aa0d9d, `app/seer.hoon:1198–1211`). Only a matched
    /// receipt decides the outcome, whatever the 404 said. Anything else keeps it unknown and carries the 404 with it:
    /// another delivery of the same bytes may have reached a desk that had the route, and the route is gone now.
    private func lookup(_ envelope: SeerEnvelope, answered status: Int?) async -> SeerWriteResult {
        let result = await lookup(envelope)
        guard status == 404, envelope.action.headRevision != nil else { return result }
        switch result {
        case .lookupUnavailable, .unknown: return .checkLost(result)
        default: return result
        }
    }

    /// Sends the loader's batch once, then learns what the ship did with it; the batch is never sent again. The route
    /// answers with the batch's receipt, 200 when the ship took it and 409 when not, or 400 with a code when it refused the
    /// form before `apply-command` (desk `31c3f8f`, `app/seer.hoon:1213–1228`). Any other reply, or none, is unclear,
    /// and the original receipt is read at most twice: a miss settles the batch only after the route itself answered,
    /// since the desk records the receipt in the event that would apply it.
    func deliver(predictions envelope: SeerEnvelope, isolation: isolated (any Actor)? = #isolation) async -> SeerPredictionDelivery {
        var answered = false
        do {
            guard let response = try await send(envelope) else { return .notSent }
            answered = [200, 400, 409].contains(response.status)
            if let delivery = Self.delivery(of: response, for: envelope) { return delivery }
        } catch {
            // Lost on the way back, or an expired sign-in reported in place of a resend: only the receipt decides.
        }
        for attempt in 0..<2 {
            if attempt != 0 {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return .unknown(answered: answered) }
            }
            guard !Task.isCancelled else { return .unknown(answered: answered) }
            guard let result = try? await readReceipt(envelope) else { continue }
            if let delivery = Self.delivery(after: result, answered: answered) { return delivery }
        }
        return .unknown(answered: answered)
    }

    /// The route's own answer: the batch's receipt where the status agrees with it, or a validation code.
    private static func delivery(of response: ShipResponse, for envelope: SeerEnvelope) -> SeerPredictionDelivery? {
        guard let json = try? JSONValue.parse(response.body) else { return nil }
        if response.status == 400, case let .object(fields) = json,
           fields["code"] == .string("invalid-operation") || fields["code"] == .string("invalid-predictions") {
            return .settled
        }
        guard let receipt = try? SeerReceipt(json) else { return nil }
        switch (response.status, receipt.result(for: envelope)) {
        case (200, .confirmed): return .accepted
        case (409, .refused), (409, .receiptLimit): return .settled
        case let (409, .unknown(receipt?)) where receipt.isExpired: return .settled
        default: return nil
        }
    }

    /// What a receipt read says of a batch, or nil when it settles nothing. A retired epoch can no longer apply it.
    static func delivery(after result: SeerWriteResult, answered: Bool) -> SeerPredictionDelivery? {
        switch result {
        case .confirmed: .accepted
        case .refused, .receiptLimit: .settled
        case let .unknown(receipt?) where receipt.isExpired || (answered && receipt.isLookupMiss): .settled
        case .unknown, .notSent, .cardChanged, .cardNotGradable, .lookupUnavailable, .checkLost: nil
        }
    }

    /// A library form's or prediction batch's receipt. Transport and decode failures are thrown, distinct from the
    /// desk's synthetic lookup results; neither is ever sent again, whatever this returns.
    func readReceipt(_ envelope: SeerEnvelope) async throws -> SeerWriteResult {
        try await receipt(at: envelope.lookupRoute).result(for: envelope)
    }

    func receipt(at route: ShipRoute) async throws -> SeerReceipt {
        try Task.checkCancellation()
        let response = try await access.request(.get, route: route)
        try Task.checkCancellation()
        guard (200..<300).contains(response.status) else { throw AeroError.http(status: response.status, body: "") }
        guard let value = try? JSONValue.parse(response.body) else {
            throw SeerDecodeError(path: "/apps/seer/operation-result", reason: "expected a JSON receipt")
        }
        return try SeerReceipt(value)
    }

    func lookup(_ envelope: SeerEnvelope) async -> SeerWriteResult {
        guard !Task.isCancelled else { return .unknown(nil) }
        do {
            let response = try await access.request(.get, route: envelope.lookupRoute)
            guard !Task.isCancelled else { return .unknown(nil) }
            if Self.isTransient(response.status) { return .lookupUnavailable }
            guard (200..<300).contains(response.status) else { return .unknown(nil) }
            let receipt = try SeerReceipt(JSONValue.parse(response.body))
            return receipt.result(for: envelope)
        } catch let AeroError.http(status, _) where Self.isTransient(status) && !Task.isCancelled {
            return .lookupUnavailable
        } catch {
            return .unknown(nil)
        }
    }

    private static func isTransient(_ status: Int) -> Bool {
        status == 0 || status == 408 || status == 429 || (500..<600).contains(status)
    }

    private func json(_ path: String) async throws -> JSONValue {
        do {
            return try await access.fetchJSON(path: ShipPath(path))
        } catch AeroError.invalidJSON {
            throw SeerDecodeError(path: path, reason: "expected JSON")
        }
    }
}

extension SeerClient {
    /// The exact-key metadata page returns the entity version and epoch in one observation. Row equality alone
    /// cannot distinguish a card that was deleted and recreated while the watch was down.
    func assistantSubject(for chosen: SeerChoice) async throws -> SeerAssistantSubject {
        let owner = chosen.stack.owner, stack = chosen.stack.name.rawValue
        @Sendable func version(_ kind: SeerReadQuery.Kind, scope: String, id: String) async throws -> (SeerEpoch, Int, Int) {
            let query = SeerReadQuery(kind: kind, stack: kind == .card ? stack : nil, id: id, limit: 1, owner: owner)
            let data = try await json("/~/scry/seer\(query.path.wire).json")
            let page = try SeerReadPage(data, kind: query.kind)
            guard page.complete, page.rows.count == 1, let row = page.rows.first,
                  try row.field("owner").ship() == owner, try row.field("stack_id").string() == stack,
                  try row.optional("card_id")?.string() == (kind == .card ? id : nil) else {
                throw SeerDecodeError(path: "subject", reason: "expected the chosen stack or card")
            }
            let ref = try row.field("ref")
            guard try ref.field("kind").string() == kind.rawValue, try ref.field("owner").ship() == owner,
                  try ref.field("scope").string() == scope, try ref.field("id").string() == id,
                  try ref.field("present").bool() else { throw ref.error("expected a current subject") }
            return try (Self.epoch(in: data), ref.field("incarnation").count(), ref.field("content_revision").count())
        }
        async let stackVersion = version(.stack, scope: "root", id: stack)
        if let row = chosen.row {
            let card = try await version(.card, scope: stack, id: row.name.rawValue)
            let (epoch, stackLife, _) = try await stackVersion
            guard card.0 == epoch else { throw SeerDecodeError(path: "subject", reason: "history changed during the read") }
            return SeerAssistantSubject(epoch: epoch, stackIncarnation: stackLife, card: .init(incarnation: card.1, contentRevision: card.2))
        }
        let (epoch, stackLife, _) = try await stackVersion
        return SeerAssistantSubject(epoch: epoch, stackIncarnation: stackLife, card: nil)
    }

    func questions(about card: CardKey) async throws -> [SeerQuestion] {
        try Self.checkScopeIDs(card.stack.rawValue, card.item.rawValue)
        let rows = try await read(SeerReadQuery(kind: .question, stack: card.stack.rawValue, card: card.item.rawValue, detail: true))
        return try rows.map(SeerQuestion.init).filter {
            $0.owner == card.owner.name && $0.stack == card.stack.rawValue && $0.card == card.item.rawValue
        }.sorted {
            let a = $0.created ?? .distantPast, b = $1.created ?? .distantPast
            return a == b ? SeerAtomOrder.less($0.id, $1.id) : a < b
        }
    }

    func sources(for card: CardKey) async throws -> [SeerSource] {
        try await stackSources(card.stackKey, card: card.item)
    }

    func sources(for stack: StackKey) async throws -> [SeerSource] {
        try await stackSources(stack, card: nil)
    }

    private func stackSources(_ stack: StackKey, card: ItemName?) async throws -> [SeerSource] {
        try Self.checkScopeIDs(stack.name.rawValue)
        let rows = try await read(SeerReadQuery(kind: .context, stack: stack.name.rawValue, detail: true))
        return SeerSource.newestFirst(try rows.map(SeerSource.init).filter { source in
            guard case let .stack(owner, name, item) = source.scope else { return false }
            return source.active && owner == stack.owner.name && name == stack.name.rawValue && (item == nil || item == card?.rawValue)
        })
    }

    func sources(in scope: SeerReadQuery.Scope) async throws -> [SeerSource] {
        let expected: SeerSource.Scope
        switch scope {
        case let .capture(id):
            try Self.checkScopeIDs(id)
            expected = .capture(id)
        case let .change(id):
            try Self.checkScopeIDs(id)
            expected = .change(id)
        }
        let rows = try await read(SeerReadQuery(kind: .context, detail: true, scope: scope))
        return SeerSource.newestFirst(try rows.map(SeerSource.init).filter { $0.active && $0.scope == expected })
    }

    private static func checkScopeIDs(_ ids: String...) throws {
        for id in ids {
            guard id.utf8.count <= 1024 else { throw SeerDecodeError(path: "scope", reason: "scope identifier too long") }
            _ = try StackName(stored: id)
        }
    }

    func snapshot(_ ref: String) async throws -> SeerSnapshot {
        let path = try ShipPath("/~/scry/seer/evidence-snapshot/\(SeerEvidence.reference(ref))/0/32.768/65.536.json")
        return try SeerSnapshot(try await projection(path, maxBytes: 65_536), reference: ref)
    }

    func packet(_ ref: String) async throws -> SeerPacket {
        let path = try ShipPath("/~/scry/seer/context-packet/\(SeerEvidence.reference(ref))/262.144.json")
        return try SeerPacket(try await projection(path, maxBytes: 262_144), reference: ref)
    }

    static func learningQuery(card: CardKey, provider: SeerProvider) throws -> SeerNoun {
        try checkScopeIDs(card.stack.rawValue, card.item.rawValue)
        let scope = SeerNoun.tuple([.cord("stack"), .atom(card.owner.atomBytes), .cord(card.stack.rawValue), .unit(.cord(card.item.rawValue))])
        return .tuple([scope, .null, .cord(provider.rawValue), .number(16), .number(32_768), .tuple([.null, .null, .null]), .null])
    }

    func learning(for card: CardKey, provider: SeerProvider) async throws -> SeerLearning {
        let segment = try SeerAura.uv(Self.learningQuery(card: card, provider: provider).jam())
        guard segment.utf8.count <= 4096 else { throw SeerDecodeError(path: "learning", reason: "query too long") }
        let path = try ShipPath("/~/scry/seer/learning/\(segment).json")
        return try SeerLearning(try await projection(path, maxBytes: 32_768))
    }

    private func projection(_ path: ShipPath, maxBytes: Int) async throws -> JSONValue {
        try Task.checkCancellation()
        let response = try await access.request(.get, path: path)
        try Task.checkCancellation()
        guard (200..<300).contains(response.status) else { throw AeroError.http(status: response.status, body: "") }
        guard response.body.count <= maxBytes else { throw SeerDecodeError(path: "projection", reason: "projection exceeded its byte limit") }
        return try JSONValue.parse(response.body)
    }
}

extension SeerClient {
    func captures() async throws -> [SeerCapture] {
        try await read(SeerReadQuery(kind: .capture, detail: true)).map(SeerCapture.init)
    }

    func capture(_ id: String) async throws -> SeerCapture? {
        let rows = try await read(SeerReadQuery(kind: .capture, id: seerInboxID(id), detail: true))
        guard rows.count <= 1 else { throw SeerDecodeError(path: "captures", reason: "expected one draft") }
        guard let row = rows.first else { return nil }
        let result = try SeerCapture(row)
        guard result.id == id else { throw row.error("wrong draft") }
        return result
    }

    func proposals(capture: String) async throws -> [SeerProposal] {
        let rows = try await read(SeerReadQuery(kind: .proposal, stack: seerInboxID(capture), detail: true))
        var seen = Set<String>()
        return try rows.map { row in
            let proposal = try SeerProposal(row)
            let ref = try row.field("ref")
            guard try ref.field("kind").string() == "proposal", try ref.field("owner").ship() == our,
                  try ref.field("scope").string() == capture, try ref.field("id").string() == proposal.id,
                  seen.insert(proposal.id).inserted else { throw row.error("wrong or duplicate scoped proposal") }
            return proposal
        }
    }

    func changes() async throws -> [SeerChange] {
        try await read(SeerReadQuery(kind: .change, detail: true)).map(SeerChange.init)
            .sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
    }

    func change(_ id: String) async throws -> SeerChange? {
        let rows = try await read(SeerReadQuery(kind: .change, id: seerInboxID(id), detail: true))
        guard rows.count <= 1 else { throw SeerDecodeError(path: "changes", reason: "expected one change") }
        guard let row = rows.first else { return nil }
        let result = try SeerChange(row)
        guard result.id == id else { throw row.error("wrong change") }
        return result
    }

    func previewProposal(capture: String, proposal: String) async throws -> SeerPlanPreview {
        let path = try ShipPath("/~/scry/seer/preview-proposal/\(seerInboxID(capture))/\(seerInboxID(proposal))/262.144.json")
        return try SeerPlanPreview(try await projection(path, maxBytes: 262_144), owner: our)
    }

    func previewChange(_ id: String) async throws -> SeerPlanPreview {
        let path = try ShipPath("/~/scry/seer/preview-change/\(seerInboxID(id))/262.144.json")
        return try SeerPlanPreview(try await projection(path, maxBytes: 262_144), owner: our)
    }

    func inboxCount() async throws -> Int {
        async let captures = read(SeerReadQuery(kind: .capture))
        async let changes = read(SeerReadQuery(kind: .change))
        var count = try await changes.filter {
            !["applied", "rejected"].contains(try $0.field("status").string())
        }.count
        for row in try await captures {
            let (total, overflow) = count.addingReportingOverflow(try row.field("proposal_count").count())
            guard !overflow else { throw row.error("proposal count exceeds supported range") }
            count = total
        }
        return count
    }
}

import Foundation
import XCTest

/// The %seer agent behind `FakeSeerShip`: its JSON reads, the browser's form routes applied once per `[epoch operation]`, the receipts it keeps, and the review page render that stamps when the head card was shown.
final class FakeSeerAgent: @unchecked Sendable {
    struct Post: Equatable, Sendable {
        let route: String
        let fields: [String: String]
    }

    struct Grade: Sendable {
        let key: String
        let answer: String
        let shownAt: UInt64
        let answeredAt: UInt64
    }

    struct Reply {
        var status: Int
        let contentType: String
        let body: Data
        var tile: Int?
        var primary: [String] = []

        init(status: Int = 200, contentType: String, body: String) {
            self.init(status: status, contentType: contentType, data: Data(body.utf8))
        }

        init(status: Int = 200, contentType: String, data: Data) {
            self.status = status
            self.contentType = contentType
            self.body = data
        }
    }

    enum CopyOutcome: Equatable, Sendable {
        case added
        case refused(String)
    }

    private let lock = NSLock()
    private var root: [String: Any]
    private var incarnations: [String: Int] = [:]
    private var contentRevisions: [String: Int] = [:]
    /// Orders the SM-2 queue as the desk's map order would; its membership comes only from our own stacks' review items.
    private var order: [[String: String]]
    /// `rwkv-queue` (`desk/app/seer.hoon:142–159`) while predictions are fresh: the fixture's `review` as given, when it
    /// ranks an item of ours that is not a review item (`all-cards`, `:5558–5564`). The fake keeps no scores to rank
    /// again, so the predictions lapse at our first answer or review-item change, as an answer lapses them by moving
    /// the replay head (`live-predictions`, `:5498–5513`); the order is SM-2's after that.
    private var predicted: [[String: String]]?
    private var receipts: [String: [String: Any]] = [:]
    private var shown: [String: UInt64] = [:]
    private var grades: [Grade] = []
    private var copies: [(owner: String, stack: String, source: [String: Any])] = []
    private var queueAfterFailure: [String: String]?
    private var requestedImports: [String: Set<String>] = [:]
    private var lookupQueries: [[String: String]] = []
    private var mismatchedReceipt = false
    private var lookupPlanOverride: String?
    private var skipNextCommand = false
    private var changeHeadOnMiss = false
    private var retireAfterCommand = false
    private var fillBudgetOnCommand = false
    private var occupiedReceiptSlots = 0
    private var retirements = 0
    private let our: String
    private var posts: [Post] = []
    private var refusals: [String: (status: String, reason: String)] = [:]
    /// GETs of the review page since the last form POST. The POST's own reply renders the page too (`apply`), so only
    /// this counter proves the app read the head again independently of its answer.
    private var pageReadsAfterPost = 0
    private var rwkv: FakeRwkv?
    private var servedRwkvConfigs: [Data] = []
    private var ai = FakeSeerAI()
    private var currentEpoch = "~2026.11.23..21.00.00"
    var epoch: String { locked { currentEpoch } }
    /// The desk that checks answers (9aa0d9d): `/seer/stacks.json` and the review page return the head's
    /// `head-revision`, and `conditional-answer` grades only the head at that revision (`+answer-refusal`). Until
    /// `checkAnswers`, and again after `downgrade`, the older desk, which has neither the key nor that route (404,
    /// nothing recorded). On both, `answer` grades whatever card a form names and ignores the field.
    private var checksAnswers = false

    func checkAnswers() { locked { checksAnswers = true } }

    /// The ship goes back to the older desk, receipts and all.
    func downgrade() { locked { checksAnswers = false } }

    /// `+review-revision` (desk 9aa0d9d, `app/seer.hoon:5567–5591`): opaque, and changed by the idempotency epoch (a
    /// reinstall or an activity-history clear renews it), anything in the card's row, the title of the stack it is
    /// read from, and every answer logged. Reorders and stamps leave it alone.
    private func revision(of key: [String: String]) -> String {
        let stack = deck(owner: key["who"] ?? "", name: key["stack"] ?? "")
        let item = (stack?["items"] as? [String: Any])?[key["item"] ?? ""]
        var hasher = Hasher()
        hasher.combine(currentEpoch)
        hasher.combine(Self.id(key))
        hasher.combine(item.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) })
        hasher.combine((stack?["info"] as? [String: Any])?["title"] as? String)
        hasher.combine(grades.count)
        return "0v" + String(UInt64(bitPattern: Int64(hasher.finalize())), radix: 32)
    }

    /// The served head's revision: with fresh predictions the head is the card they rank first.
    private var headRevision: String? { ordered.first.map { revision(of: $0) } }

    /// `+answer-refusal` and its last check, `+misaddressed-grade` (desk 44815e8, `app/seer.hoon:1762–1776`,
    /// `lib/seer.hoon:442–466`): why a conditional answer citing `cited` may not grade the card it names, in the desk's
    /// order. An empty revision never matches; a row filed under another card's key is refused, since a grade writes
    /// the row under the name it holds; and so is one of our cards whose review slot, which its grade clears, the queue
    /// reads (`[author stack name]`) as another card.
    private func refusal(of fields: [String: String], citing cited: String) -> String? {
        let named = ["who": fields["owner"] ?? "", "stack": fields["stack"] ?? "", "item": fields["item"] ?? ""]
        guard ordered.first == named else { return "review-head-moved" }
        guard cited == revision(of: named) else { return "review-card-changed" }
        let row = item(owner: named["who"] ?? "", stack: named["stack"] ?? "", name: named["item"] ?? "")
        guard row?["name"] as? String == named["item"] else { return "review-card-misfiled" }
        let slots = (root["pubs"] as? [String: [String: Any]])?[named["stack"] ?? ""]?["review-items"] as? [String: [String: Any]]
        guard named["who"] == our, let slot = slots?[named["item"] ?? ""] else { return nil }
        let occupant = [(slot["content"] as? [String: Any])?["author"] as? String, slot["name"] as? String]
        return occupant == [named["who"], named["item"]] ? nil : "review-slot-taken"
    }

    /// A conditional answer gets a 409 whenever its operation's receipt is a conflict: the first delivery and every
    /// replay alike (desk 9aa0d9d, `app/seer.hoon:1657–1661`).
    private func refusedConditionally(_ route: String, _ fields: [String: String]) -> Bool {
        guard route == "conditional-answer", let operation = fields["operation-id"],
              let receipt = receipts[currentEpoch + "|" + operation] else { return false }
        return receipt["status"] as? String == "conflict"
    }

    /// Replaces the answer of one of our cards, in `items` and in its queued copy, with no fact pushed: as an edit
    /// whose update the app never receives would leave the ship.
    func editBackWithoutFact(stack name: String, item id: String, back: String) {
        locked {
            guard var pubs = root["pubs"] as? [String: [String: Any]], var stack = pubs[name] else {
                XCTFail("No stack \(name) of ours"); return
            }
            for map in ["items", "review-items"] {
                guard var cards = stack[map] as? [String: Any], var card = cards[id] as? [String: Any],
                      var content = card["content"] as? [String: Any] else { continue }
                content["back"] = back
                card["content"] = content
                cards[id] = card
                stack[map] = cards
            }
            pubs[name] = stack
            contentRevisions["\(our)/\(name)/\(id)", default: 1] += 1
            root["pubs"] = pubs
        }
    }

    /// Another ship's card of the same name takes the review slot of one of our cards, as a second copy of a followed
    /// stack puts it there (desk 44815e8, `test-conditional-answer-refuses-a-taken-review-slot`), with no fact pushed.
    /// Fresh predictions still rank our card first, so it stays the head at its revision, and theirs is due behind it.
    func takeReviewSlot(stack name: String, item id: String, by author: String) {
        locked {
            guard var pubs = root["pubs"] as? [String: [String: Any]], var stack = pubs[name],
                  var due = stack["review-items"] as? [String: Any], var card = due[id] as? [String: Any],
                  var content = card["content"] as? [String: Any] else {
                XCTFail("No review item \(id) in our \(name)"); return
            }
            content["author"] = author
            card["content"] = content
            due[id] = card
            stack["review-items"] = due
            pubs[name] = stack
            root["pubs"] = pubs
            let theirs = ["who": author, "stack": name, "item": id]
            order.append(theirs)
            predicted = [["who": our, "stack": name, "item": id], theirs]
        }
    }

    /// An edit of one of our cards' answers on the ship: its row takes the new answer, and its review slot takes the
    /// row, which puts the card back in that slot whoever held it. Returns the facts the edit pushes.
    func editBack(stack name: String, item id: String, back: String) -> [String] {
        locked {
            guard var pubs = root["pubs"] as? [String: [String: Any]], var stack = pubs[name],
                  var items = stack["items"] as? [String: Any], var card = items[id] as? [String: Any],
                  var content = card["content"] as? [String: Any] else {
                XCTFail("No card \(id) in our \(name)"); return []
            }
            content["back"] = back
            contentRevisions["\(our)/\(name)/\(id)", default: 1] += 1
            card["content"] = content
            items[id] = card
            stack["items"] = items
            var due = stack["review-items"] as? [String: Any] ?? [:]
            due[id] = card
            stack["review-items"] = due
            pubs[name] = stack
            root["pubs"] = pubs
            predicted = nil
            return [stackFact(owner: our, name: name, stack: stack), reviewFact()]
        }
    }

    /// Another device deletes one of our cards and makes a new one under its ID: `%delete-item`, then `%new-item`, which
    /// files the new row under the ID and puts it in the review slot there (`desk/app/seer.hoon:769–790,804–813`).
    /// Returns the facts both push.
    func replaceCard(stack name: String, with card: FakeSeerCard) -> [String] {
        locked {
            guard var pubs = root["pubs"] as? [String: [String: Any]], var stack = pubs[name],
                  var items = stack["items"] as? [String: Any], items[card.id] != nil else {
                XCTFail("No card \(card.id) in our \(name)"); return []
            }
            let row = card.encoded(owner: our)
            incarnations["\(our)/\(name)/\(card.id)", default: 1] += 1
            items[card.id] = row
            stack["items"] = items
            var due = stack["review-items"] as? [String: Any] ?? [:]
            due[card.id] = row
            stack["review-items"] = due
            pubs[name] = stack
            root["pubs"] = pubs
            predicted = nil
            let deleted = fact(["delete-item": ["who": our, "stack": name, "item": card.id]])
            return [deleted, stackFact(owner: our, name: name, stack: stack), reviewFact()]
        }
    }

    init(stacksJSON: String, our: String) {
        self.our = our
        let parsed = (try? JSONSerialization.jsonObject(with: Data(stacksJSON.utf8))) as? [String: Any] ?? [:]
        root = parsed
        order = (parsed["review"] as? [[String: String]]) ?? []
        var seen: Set<[String: String]> = []
        let repeated = order.filter { !seen.insert($0).inserted }
        if !repeated.isEmpty { XCTFail("The desk never queues a key twice: \(repeated)") }
        let due = Set(sm2)
        let scored = order.filter { !due.contains($0) }
        let unheld = scored.filter { !owns($0) }
        if !unheld.isEmpty { XCTFail("The desk cannot queue keys that are neither review items nor items of our own stacks by their authors: \(unheld)") }
        if !scored.isEmpty { predicted = order }
    }

    /// `all-reviews` (`desk/app/seer.hoon:5492–5496`): the predicted order while it is fresh, less keys no longer held.
    private var queue: [[String: String]] {
        guard let predicted else { return sm2 }
        let due = Set(sm2)
        return predicted.filter { due.contains($0) || owns($0) }
    }

    /// `sm2-reviews` (desk 31c3f8f, `app/seer.hoon:5710–5716`): every review item of our own stacks, keyed by its author.
    /// The desk keeps no queue position: `%raise-item` and `%review-stack` only fill the stack's `review-items` map
    /// (`:759–767,804–813`), and the queue lists our stacks, then each stack's review items, in map order. The fixture's
    /// `review` stands in for that order for the keys it names; any other due key follows them in the desk's order.
    private var sm2: [[String: String]] {
        var due: Set<[String: String]> = []
        for (name, stack) in root["pubs"] as? [String: [String: Any]] ?? [:] {
            for (id, item) in stack["review-items"] as? [String: [String: Any]] ?? [:] {
                guard let author = (item["content"] as? [String: Any])?["author"] as? String else { continue }
                due.insert(["who": author, "stack": name, "item": id])
            }
        }
        var seen: Set<[String: String]> = []
        let ordered = order.filter { due.contains($0) && seen.insert($0).inserted }
        return ordered + due.subtracting(ordered).sorted { a, b in
            let (s, t) = (a["stack"] ?? "", b["stack"] ?? "")
            return s != t ? Self.listsFirst(s, t) : Self.listsFirst(a["item"] ?? "", b["item"] ?? "")
        }
    }

    /// Whether `~(val by map)` lists key `a` before key `b`: by descending `mug` (`gor`), and for equal mugs the larger
    /// atom first (`dor`). A cord's atom is its UTF-8 bytes, least significant first.
    static func listsFirst(_ a: String, _ b: String) -> Bool {
        let (x, y) = (mug(a), mug(b))
        if x != y { return x > y }
        let (p, q) = (Array(a.utf8.reversed()), Array(b.utf8.reversed()))
        return p.count != q.count ? p.count > q.count : q.lexicographicallyPrecedes(p)
    }

    /// `mug` of a cord: 32-bit murmur3 of its bytes with seed 0xcafebabe, folded to 31 bits; a zero fold takes the next
    /// seed.
    static func mug(_ cord: String) -> UInt32 {
        let bytes = Array(cord.utf8)
        var seed: UInt32 = 0xcafe_babe
        for _ in 0..<8 {
            let hash = murmur3(bytes, seed: seed)
            let folded = (hash >> 31) ^ (hash & 0x7fff_ffff)
            if folded != 0 { return folded }
            seed &+= 1
        }
        return 0x7fff
    }

    private static func murmur3(_ bytes: [UInt8], seed: UInt32) -> UInt32 {
        func rotl(_ x: UInt32, _ r: UInt32) -> UInt32 { x << r | x >> (32 - r) }
        func scramble(_ k: UInt32) -> UInt32 { rotl(k &* 0xcc9e_2d51, 15) &* 0x1b87_3593 }
        var h = seed
        let whole = bytes.count / 4 * 4
        for i in stride(from: 0, to: whole, by: 4) {
            let k = UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
            h = rotl(h ^ scramble(k), 13) &* 5 &+ 0xe654_6b64
        }
        var tail: UInt32 = 0
        for (offset, byte) in bytes[whole...].enumerated() { tail |= UInt32(byte) << (8 * UInt32(offset)) }
        if whole < bytes.count { h ^= scramble(tail) }
        h ^= UInt32(truncatingIfNeeded: bytes.count)
        h ^= h >> 16
        h = h &* 0x85eb_ca6b
        h ^= h >> 13
        h = h &* 0xc2b2_ae35
        return h ^ h >> 16
    }

    /// An item of our own stack keyed by its author, as `all-cards` keys it (`desk/app/seer.hoon:5558–5564`).
    private func owns(_ key: [String: String]) -> Bool {
        guard let stack = key["stack"], let id = key["item"],
              let item = ((root["pubs"] as? [String: [String: Any]])?[stack]?["items"] as? [String: Any])?[id] as? [String: Any]
        else { return false }
        return (item["content"] as? [String: Any])?["author"] as? String == key["who"]
    }

    private static func id(_ key: [String: String]) -> String {
        "\(key["who"] ?? "")|\(key["stack"] ?? "")|\(key["item"] ?? "")"
    }

    var formPosts: [Post] { locked { posts } }
    var queueCount: Int { locked { ordered.count } }
    var acceptedPredictions: Int { locked { rwkv?.accepted ?? 0 } }
    var rwkvConfigs: [Data] { locked { servedRwkvConfigs } }

    func enableRwkv(_ model: FakeRwkv) { locked { rwkv = model } }
    func assistant(_ change: (inout FakeSeerAI) -> Void) { locked { change(&ai) } }
    var revlog: [Grade] { locked { grades } }
    func shownAt(_ key: String) -> UInt64? { locked { shown[key] } }
    var lookupOperations: [String] { locked { lookupQueries.map { $0["operation-id"] ?? "" } } }
    var lookupEpochs: [String] { locked { lookupQueries.map { $0["idempotency-epoch"] ?? "" } } }
    func receipt(for post: Post) -> [String: Any] {
        locked { lookup(post.fields.filter { $0.key == "idempotency-epoch" || $0.key == "operation-id" }) }
    }

    func makeDue(stack name: String, item id: String) -> [String] {
        locked {
            let key = ["who": our, "stack": name, "item": id]
            guard owns(key), !ordered.contains(key) else {
                XCTFail("Expected an owned card outside the queue: \(name)/\(id)"); return []
            }
            requeue(key)
            guard let stack = deck(owner: our, name: name) else { return [] }
            return [stackFact(owner: our, name: name, stack: stack), reviewFact()]
        }
    }

    /// The next ordered read fails; by the one after, this owned card is due again, with no fact pushed.
    func returnAfterFailedPoll(owner: String, stack: String, item: String) {
        locked {
            let pubs = root["pubs"] as? [String: [String: Any]]
            let content = ((pubs?[stack]?["items"] as? [String: Any])?[item] as? [String: Any])?["content"] as? [String: Any]
            XCTAssertEqual(content?["author"] as? String, owner, "Only a card in our own \(stack) authored by \(owner) can be due as that key")
            queueAfterFailure = ["who": owner, "stack": stack, "item": item]
        }
    }
    /// Deliberately impossible on the desk, which writes the receipt before it renders the reply: the receipt names
    /// another operation. Exercises the client's operation match only.
    func mismatchReceipt(_ enabled: Bool) { locked { mismatchedReceipt = enabled } }
    func overrideLookupPlan(_ digest: String?) { locked { lookupPlanOverride = digest } }

    /// A later provider callback, not the receipt for `ask-card`. Deliver the returned
    /// stack fact through FakeSeerShip's existing primary subscription.
    func finishQuestion(_ id: String, attempt: Int = 1) -> (published: Bool, stackFact: String?) {
        locked {
            guard let q = ai.questions.first(where: { $0.id == id }) else { return (false, nil) }
            let current = cardText(owner: q.owner, stack: q.stack, name: q.card)
            guard let finished = ai.finishQuestion(id, currentCard: current, attempt: attempt) else { return (false, nil) }
            guard let edit = finished.after else { return (finished.status == "answered", nil) }
            guard q.owner == our, let fact = editCard(q.card, in: q.stack, to: edit) else { preconditionFailure("Edit lost its owned card") }
            return (true, fact)
        }
    }

    private func editCard(_ card: String, in stack: String, to edit: FakeSeerAI.CardText) -> String? {
        guard var pubs = root["pubs"] as? [String: [String: Any]], var deck = pubs[stack],
              var items = deck["items"] as? [String: [String: Any]], var item = items[card],
              var content = item["content"] as? [String: Any] else { return nil }
        content["title"] = edit.title
        content["front"] = edit.front
        content["back"] = edit.back
        content["snippet"] = edit.front
        content["last-edit"] = Int64(Date().timeIntervalSince1970 * 1_000)
        item["content"] = content
        items[card] = item
        deck["items"] = items
        if var due = deck["review-items"] as? [String: [String: Any]], due[card] != nil {
            due[card] = item
            deck["review-items"] = due
        }
        pubs[stack] = deck
        contentRevisions["\(our)/\(stack)/\(card)", default: 1] += 1
        root["pubs"] = pubs
        return stackFact(owner: our, name: stack, stack: deck)
    }

    /// Deliberately impossible injection: the next form gets a 200 page with no receipt and no effect, standing in for
    /// a reply whose command never reached the agent.
    func returnFormWithoutReceipt() { locked { skipNextCommand = true } }

    /// Deliberately impossible injection: as `returnFormWithoutReceipt`, and the head leaves the queue at that moment,
    /// standing in for an answer from elsewhere racing the lost command.
    func missNextCommandChangingHead() { locked { changeHeadOnMiss = true } }
    var reviewPageReadsSinceLastPost: Int { locked { pageReadsAfterPost } }
    func expireNextCommand() { locked { retireAfterCommand = true } }
    func exhaustNextCommand() { locked { fillBudgetOnCommand = true } }

    func deleteStack(named name: String) -> [String] {
        locked {
            var pubs = root["pubs"] as! [String: [String: Any]]
            pubs.removeValue(forKey: name)
            root["pubs"] = pubs
            return [fact(["delete-stack": ["who": our, "stack": name]]), reviewFact()]
        }
    }

    /// Another device deletes one of our stacks and makes another under its name: `%delete-stack`, then `%new-stack`
    /// and the new stack's cards (`desk/app/seer.hoon:702–747`). Returns the facts both push.
    func remakeStack(_ deck: FakeSeerDeck) -> [String] {
        locked {
            var pubs = root["pubs"] as! [String: [String: Any]]
            let stack = deck.encoded()
            pubs[deck.name] = stack
            incarnations["\(our)/\(deck.name)", default: 1] += 1
            root["pubs"] = pubs
            return [fact(["delete-stack": ["who": our, "stack": deck.name]]),
                    fact(["add-stack": [our: [deck.name: stack]]]), reviewFact()]
        }
    }

    /// Install a concurrent writer's destination without advancing the UI's last snapshot.
    func createLocalDestination(_ deck: FakeSeerDeck) {
        locked {
            var pubs = root["pubs"] as! [String: [String: Any]]
            precondition(deck.owner == our && pubs[deck.name] == nil && deck.queuedIDs.isEmpty)
            pubs[deck.name] = deck.encoded()
            root["pubs"] = pubs
        }
    }

    /// The import POST only sends a watch. This separate peer fact supplies the publication.
    func receivePublication(_ deck: FakeSeerDeck) -> String? {
        locked {
            guard requestedImports[deck.owner]?.remove(deck.name) != nil else { return nil }
            var subs = root["subs"] as? [String: [String: [String: Any]]] ?? [:]
            let peer = String(deck.owner.dropFirst())
            guard subs[peer]?[deck.name] == nil else { return nil }
            let stack = deck.encoded()
            subs[peer, default: [:]][deck.name] = stack
            root["subs"] = subs
            return fact(["add-stack": [deck.owner: [deck.name: stack]]])
        }
    }

    /// Our own stack of that name exactly as `/seer/stacks.json` serves it.
    func ownStack(_ name: String) -> String? {
        locked {
            guard let stack = (root["pubs"] as? [String: Any])?[name],
                  let data = try? JSONSerialization.data(withJSONObject: stack, options: [.sortedKeys]) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// The later local %new-item poke a followed grade emits, separate from its answer receipt (`desk/app/seer.hoon:
    /// 2864–2892`). Like the desk, it fails `card-id-in-use` with no change and no facts when our stack of that name
    /// already has the item id (`:2758–2761`), which it always does for a due followed key: that key is due only
    /// because our fork holds the item.
    func deliverCopy() -> (outcome: CopyOutcome, facts: [String])? {
        locked {
            guard let copy = copies.first else { return nil }
            copies.removeFirst()
            return add(copyOf: copy.owner, stack: copy.stack, from: copy.source)
        }
    }

    /// A direct %new-item command copying `owner`'s followed card into our stack of that name, not through a rendered
    /// due head. The desk's positive copy test is different: it answers the followed card (`%answered-item`) and
    /// delivers the copy poke that answer emits (`desk/tests/seer.hoon:2276–2290`). This command succeeds only for an
    /// item id our stack lacks, which a due followed key never is.
    func copyFollowed(owner: String, stack: String, item name: String) -> (outcome: CopyOutcome, facts: [String])? {
        locked {
            guard let source = item(owner: owner, stack: stack, name: name) else { return nil }
            return add(copyOf: owner, stack: stack, from: source)
        }
    }

    /// `%new-item` (`desk/app/seer.hoon:2758–2777`) naming the followed item's `name` (`:2868–2877`): refused with no
    /// change and no facts when our stack of that name already has the id; otherwise the poking ship, us, gets a rebuilt
    /// item (`newItem`). Our stack of that name takes it through `add-item` (`:777–787,801–810`): `items`, then
    /// `review-items`, then the queue. With no such stack, `create-stack` makes one from the followed stack's info,
    /// owned by us and holding only the copy, and `add-stack` (`:699–710`) neither adds a review item nor rereads the
    /// queue.
    private func add(copyOf owner: String, stack stackName: String, from source: [String: Any]) -> (outcome: CopyOutcome, facts: [String])? {
        guard var pubs = root["pubs"] as? [String: [String: Any]], let name = source["name"] as? String,
              let content = source["content"] as? [String: Any], let title = content["title"] as? String,
              let front = content["front"] as? String, let back = content["back"] as? String else { return nil }
        let held = pubs[stackName]
        if (held?["items"] as? [String: Any])?[name] != nil { return (outcome: CopyOutcome.refused("card-id-in-use"), facts: [String]()) }
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let item = Self.newItem(name, title: title, front: front, back: back, by: our, at: now)
        guard var stack = held else {
            guard var info = deck(owner: owner, name: stackName)?["info"] as? [String: Any] else { return nil }
            info["owner"] = our
            let created: [String: Any] = [
                "info": info, "items": [name: item], "review-items": [String: Any](),
                // The bunt: `?(%white %black)` defaults to its last member.
                "contributors": ["mod": "black", "who": [String]()] as [String: Any], "subscribers": [String](),
                "last-update": info["last-modified"] ?? NSNull(),
            ]
            pubs[stackName] = created
            root["pubs"] = pubs
            return (outcome: CopyOutcome.added, facts: [fact(["add-stack": [our: [stackName: created]]])])
        }
        var items = stack["items"] as? [String: Any] ?? [:]
        items[name] = item
        stack["items"] = items
        let added = stackFact(owner: our, name: stackName, stack: stack)
        var due = stack["review-items"] as? [String: Any] ?? [:]
        due[name] = item
        stack["review-items"] = due
        pubs[stackName] = stack
        root["pubs"] = pubs
        predicted = nil
        order.append(["who": our, "stack": stackName, "item": name])
        return (outcome: CopyOutcome.added, facts: [
            fact(["add-item": [our: [stackName: item]]]), added,
            stackFact(owner: our, name: stackName, stack: stack), reviewFact()
        ])
    }

    /// `create-item` (`desk/lib/seer-effects.hoon:13–35`) as `item-to-json` serves it: `%new-item` rebuilds the item
    /// rather than cloning the publisher's. Both sides get our front matter in place of any they had, both dates are
    /// `now`, the snippet is the front's first body line, comments are empty and learn starts fresh.
    private static func newItem(_ name: String, title: String, front: String, back: String, by actor: String, at now: Date) -> [String: Any] {
        let stamp = SeerDa.text(now)
        // `front-to-wain` lists the map in `tap:by` order, descending `mug` of each key.
        let matter = [("author", actor), ("last-modified", stamp), ("title", title), ("date-created", stamp)]
        let header = ([":-  :~"] + matter.map { "  [%\($0.0) \(cord($0.1))]" } + ["    =="]).joined(separator: "\n")
        // `add-front-matter`: the text from its first `;>`, else a body opened before all of it.
        func dressed(_ udon: String) -> String {
            let bytes = Array(udon.utf8)
            let marker = bytes.indices.first { bytes[$0] == UInt8(ascii: ";") && $0 + 1 < bytes.count && bytes[$0 + 1] == UInt8(ascii: ">") }
            return header + "\n" + (marker.map { String(decoding: bytes[$0...], as: UTF8.self) } ?? ";>\n" + udon)
        }
        let face = dressed(front)
        // `form-snippet`: the first line of the front's body.
        let snippet = String(decoding: bodyText(face).utf8.prefix { $0 != UInt8(ascii: "\n") }, as: UTF8.self)
        let content: [String: Any] = [
            "note-id": name, "author": actor, "title": title, "date-created": Int64(now.timeIntervalSince1970 * 1_000),
            "snippet": snippet, "front": face, "back": dressed(back), "num-comments": 0, "comments": [Any](),
            "read": true, "pending": false,
        ]
        return ["name": name, "content": content, "last-review": NSNull(), "learn": ["ease": ".2.5", "interval": "~s0", "box": "0"]]
    }

    /// A cord as `<…>` prints it (`dash`): quoted, with `'` and `\` escaped and control bytes as `\` and two hex digits.
    private static func cord(_ text: String) -> String {
        var bytes = [UInt8(ascii: "'")]
        for byte in text.utf8 {
            if byte == UInt8(ascii: "'") || byte == UInt8(ascii: "\\") {
                bytes += [UInt8(ascii: "\\"), byte]
            } else if byte >= 0x20 {
                bytes.append(byte)
            } else {
                bytes += [UInt8(ascii: "\\")] + Array(String(format: "%02x", byte).utf8)
            }
        }
        bytes.append(UInt8(ascii: "'"))
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Takes `key` out of our own stack's review items, as an answer from elsewhere would.
    private func dropReview(_ key: [String: String]) {
        guard let name = key["stack"], let id = key["item"], var pubs = root["pubs"] as? [String: [String: Any]],
              var stack = pubs[name], var due = stack["review-items"] as? [String: Any] else { return }
        due.removeValue(forKey: id)
        stack["review-items"] = due
        pubs[name] = stack
        root["pubs"] = pubs
        predicted = nil
    }

    /// `add-review-item` on our own stack.
    private func requeue(_ key: [String: String]) {
        guard let name = key["stack"], let id = key["item"], var pubs = root["pubs"] as? [String: [String: Any]],
              var stack = pubs[name], let item = (stack["items"] as? [String: Any])?[id] else { return }
        var due = stack["review-items"] as? [String: Any] ?? [:]
        due[id] = item
        stack["review-items"] = due
        pubs[name] = stack
        root["pubs"] = pubs
        predicted = nil
        order.insert(key, at: 0)
    }

    private func reviewFact() -> String { fact(["update-review": Array(ordered.reversed())]) }

    private func stackFact(owner: String, name: String, stack: [String: Any]) -> String {
        fact(["update-stack": [owner: [name: stack]]])
    }

    func refuse(_ route: String, status: String, reason: String) {
        locked { refusals[route] = (status, reason) }
    }

    func allow(_ route: String) {
        locked { refusals[route] = nil }
    }

    /// Answers a %seer route, or nil when the path is not one.
    func handle(method: String, target: String, body: Data) -> Reply? {
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(parts[0])
        let query = parts.count > 1 ? Self.form(String(parts[1])) : [:]
        return locked {
            switch (method, path) {
            case ("GET", "/seer/stacks.json"):
                var library = root
                library["review"] = ordered
                if library["subs"] == nil { library["subs"] = [String: Any]() }
                // The key's presence is the capability; null when nothing is due (desk 9aa0d9d, `app/seer.hoon:5527`).
                library["head-revision"] = checksAnswers ? (headRevision.map { $0 as Any } ?? NSNull()) : nil
                return json(library)
            case ("GET", "/seer/update-review.json"):
                if let next = queueAfterFailure {
                    queueAfterFailure = nil
                    requeue(next)
                    return Reply(status: 500, contentType: "text/plain", body: "Queue unavailable")
                }
                return json(ordered)
            case ("GET", "/apps/seer/review"):
                pageReadsAfterPost += 1
                return render()
            case ("GET", "/~/scry/seer/agent-context.json"):
                return json(["schema_version": 3, "status": "ok", "idempotency_epoch": currentEpoch, "work": [Any](), "providers": ai.providers])
            case ("GET", "/~/scry/seer/accounts.noun"):
                return Reply(contentType: "application/x-urb-jam", data: ai.accountsJam)
            case ("GET", "/~/scry/seer/logins.noun"):
                return Reply(contentType: "application/x-urb-jam", data: ai.loginsJam)
            case ("GET", _) where path.hasPrefix("/~/scry/seer/agent-read/"):
                guard let page = ai.read(path, epoch: currentEpoch, subject: subject(owner:stack:item:)) else { return json(["status": "invalid-query"]) }
                return json(page)
            case ("GET", _) where path.hasPrefix("/~/scry/seer/preview-proposal/") || path.hasPrefix("/~/scry/seer/preview-change/"):
                guard let preview = ai.inbox.preview(path, owner: our) else { return json(["status": "missing"], status: 404) }
                return json(preview)
            case ("GET", _) where path.hasPrefix("/~/scry/seer/evidence-snapshot/"):
                let parts = path.split(separator: "/").map(String.init)
                guard parts.count == 8, Array(parts.suffix(3)) == ["0", "32.768", "65.536.json"] else {
                    return json(["status": "invalid"], status: 400)
                }
                return json(ai.snapshot(parts[4], at: currentEpoch))
            case ("GET", _) where path.hasPrefix("/~/scry/seer/context-packet/"):
                let parts = path.split(separator: "/")
                guard parts.count == 6, parts.last == "262.144.json", let packet = ai.packet(String(parts[4])) else {
                    return json(["status": "missing"], status: 404)
                }
                return json(packet)
            case ("GET", _) where path.hasPrefix("/~/scry/seer/learning/"):
                let raw = path.dropFirst("/~/scry/seer/learning/".count)
                guard raw.hasSuffix(".json"), let page = ai.learning(String(raw.dropLast(5)), currentCard: cardText(owner:stack:name:)) else {
                    return json(["status": "invalid-query"], status: 400)
                }
                return json(page)
            case ("GET", "/~/scry/seer/rwkv.json"):
                let reply = json(rwkv?.config(epoch: currentEpoch) ?? [
                    "enabled": false, "target_ppm": 900_000, "max_daily": 200, "min_daily": 20,
                    "artifact_url": NSNull(), "artifact_hash": NSNull(), "head": NSNull(), "fresh": false,
                    "idempotency_epoch": currentEpoch, "now_ms": 0, "revlog": [],
                ])
                if rwkv != nil { servedRwkvConfigs.append(reply.body) }
                return reply
            case ("GET", "/apps/seer/rwkv-loader.js"):
                guard let loader = Self.loader else { return Reply(status: 404, contentType: "text/plain", body: "Missing loader fixture") }
                return Reply(contentType: "text/javascript", data: loader)
            case ("GET", _) where path.hasPrefix("/apps/seer/rwkv/"):
                guard let blob = rwkv?.files[String(path.dropFirst("/apps/seer/rwkv/".count))] else {
                    return Reply(status: 404, contentType: "text/plain", body: "Not in the store")
                }
                return Reply(contentType: "application/octet-stream", data: blob)
            case ("GET", "/apps/seer/operation-result"):
                lookupQueries.append(query)
                var receipt = lookup(query)
                if mismatchedReceipt { receipt["operation_id"] = "another-operation" }
                if let lookupPlanOverride { receipt["plan_digest"] = lookupPlanOverride }
                return json(receipt)
            case ("POST", _) where path.hasPrefix("/apps/seer/actions/"):
                let fields = Self.form(String(decoding: body, as: UTF8.self))
                let route = String(path.dropFirst("/apps/seer/actions/".count))
                guard route != "conditional-answer" || checksAnswers else {
                    // Eyre's answer for a route the agent lacks (`not-found:gen`): nothing is recorded.
                    posts.append(Post(route: route, fields: fields))
                    pageReadsAfterPost = 0
                    return Reply(status: 404, contentType: "text/plain", body: "Not found")
                }
                var reply = apply(route, fields: fields)
                guard refusedConditionally(route, fields) else { return reply }
                reply.status = 409
                return reply
            default:
                return nil
            }
        }
    }

    private func deck(owner: String, name: String) -> [String: Any]? {
        let stacks: [String: [String: Any]]?
        if owner == our {
            stacks = root["pubs"] as? [String: [String: Any]]
        } else {
            let subs = root["subs"] as? [String: [String: [String: Any]]]
            stacks = subs?[String(owner.dropFirst())]
        }
        return stacks?[name]
    }

    private func item(owner: String, stack: String, name: String) -> [String: Any]? {
        (deck(owner: owner, name: stack)?["items"] as? [String: [String: Any]])?[name]
    }

    private func subject(owner: String, stack: String, item id: String?) -> [String: Any]? {
        guard let deck = deck(owner: owner, name: stack) else { return nil }
        let key = owner + "/" + stack + (id.map { "/" + $0 } ?? "")
        var row: [String: Any] = ["owner": owner, "stack_id": stack]
        if let id {
            guard (deck["items"] as? [String: Any])?[id] != nil else { return nil }
            row["card_id"] = id
        }
        row["ref"] = ["kind": id == nil ? "stack" : "card", "owner": owner, "scope": id == nil ? "root" : stack,
                      "id": id ?? stack, "present": true, "incarnation": incarnations[key, default: 1],
                      "content_revision": contentRevisions[key, default: 1]]
        return row
    }

    private func cardText(owner: String, stack: String, name: String) -> FakeSeerAI.CardText? {
        guard let content = item(owner: owner, stack: stack, name: name)?["content"] as? [String: Any],
              let title = content["title"] as? String, let front = content["front"] as? String, let back = content["back"] as? String else { return nil }
        return .init(title: title, front: front, back: back)
    }

    private var ordered: [[String: String]] {
        guard let rwkv, rwkv.fresh, let pubs = root["pubs"] as? [String: [String: Any]] else { return queue }
        var cards: [[String: String]] = []
        for (name, stack) in pubs {
            guard let items = stack["items"] as? [String: [String: Any]] else { continue }
            for (id, item) in items {
                let content = item["content"] as! [String: Any]
                cards.append(["who": content["author"] as! String, "stack": name, "item": id])
            }
        }
        return rwkv.order(due: queue, cards: cards)
    }

    private func render() -> Reply {
        let queue = ordered
        var card: SeerReviewDocument.Card?
        if let head = queue.first, let owner = head["who"], let stack = head["stack"], let name = head["item"] {
            let key = "\(owner)|\(stack)|\(name)"
            if shown[key] == nil { shown[key] = DispatchTime.now().uptimeNanoseconds }
            if let deck = deck(owner: owner, name: stack), let items = deck["items"] as? [String: [String: Any]],
               let item = items[name], let content = item["content"] as? [String: Any],
               let title = content["title"] as? String, let front = content["front"] as? String, let back = content["back"] as? String,
               let box = (item["learn"] as? [String: Any])?["box"] as? String {
                let stackTitle = (deck["info"] as? [String: Any])?["title"] as? String ?? stack
                // `review-card` prints `body-text` of the head item's current front and back (`desk/app/seer/index.hoon:
                // 4766,4774`); `SeerReviewDocument` escapes them, and the title in `aria-label`, as Sail does.
                card = .init(owner: owner, stack: stack, item: name, title: title,
                             origin: owner == our ? stackTitle : "\(stackTitle) · \(owner)",
                             front: Self.bodyText(front), back: Self.bodyText(back), box: box)
            }
        }
        let stacks = (root["pubs"] as? [String: Any])?.count ?? 0
        let followed = (root["subs"] as? [String: [String: Any]])?.values.reduce(0) { $0 + $1.count } ?? 0
        return Reply(status: 200, contentType: "text/html", body: SeerReviewDocument.render(
            remaining: queue.count, card: card, our: our, epoch: currentEpoch, stacks: stacks, followed: followed,
            headRevision: checksAnswers ? headRevision : nil
        ))
    }

    private func apply(_ route: String, fields: [String: String]) -> Reply {
        let settings = FakeSeerAI.Form(rawValue: route)
        let assistant = FakeSeerAI.AssistantForm(rawValue: route)
        let inbox = FakeSeerInbox.Form(rawValue: route)
        let recorded = fields.filter { $0.key != "credentials" && $0.key != "code" }
        posts.append(Post(route: route, fields: recorded))
        pageReadsAfterPost = 0
        if route == "answer", fields["head-revision"] != nil {
            XCTFail("A form citing head-revision went to the plain answer route, which grades it whatever its card is now")
        }
        guard settings != nil || assistant != nil || inbox != nil || ["answer", "conditional-answer", "new-stack", "new-item", "delete-stack", "delete-item",
                                  "raise-item", "review-stack", "import", "copy-stack", "rwkv-predictions"].contains(route) else {
            return Reply(status: 404, contentType: "text/plain", body: "Unknown action")
        }
        var importMethod: String?
        if settings == .importAccount {
            importMethod = FakeSeerAI.importMethod(fields["credentials"] ?? "", provider: fields["provider"] ?? "codex")
            guard importMethod != nil else {
                return Reply(contentType: "text/html", body: "<p>Seer could not read those credentials.</p>")
            }
        }
        if (assistant == .ask || inbox == .request), !ai.models.contains(where: { $0["model_id"] == fields["model"] }) {
            return Reply(contentType: "text/html", body: "<p>That assistant model is unavailable.</p>")
        }
        let prediction = route == "rwkv-predictions" ? FakeRwkv.Batch(fields) : nil
        if route == "rwkv-predictions", prediction == nil {
            return json(["code": "invalid-predictions", "field": "predictions"], status: 400)
        }
        if skipNextCommand {
            skipNextCommand = false
            return Reply(status: 200, contentType: "text/html", body: "<p>No operation was applied.</p>")
        }
        func landingPage() -> Reply {
            if prediction != nil {
                let receipt = lookup(fields)
                return json(receipt, status: (receipt["status"] as? String) == "ok" ? 200 : 409)
            }
            if route == "answer" || route == "conditional-answer" || route == "review-stack" { return render() }
            return Reply(status: 200, contentType: "text/html", body: "<!doctype html><title>Seer</title>")
        }
        if prediction != nil, fields["idempotency-epoch", default: ""].isEmpty || fields["operation-id", default: ""].isEmpty {
            return json(["code": "invalid-operation", "field": "operation"], status: 400)
        }
        guard let operation = fields["operation-id"], !operation.isEmpty, fields["idempotency-epoch"] == currentEpoch else { return landingPage() }
        let key = currentEpoch + "|" + operation
        guard receipts[key] == nil else { return landingPage() }
        if fillBudgetOnCommand {
            fillBudgetOnCommand = false
            occupiedReceiptSlots = 4_096 - receipts.count
        }
        guard settings == .retire || receipts.count + occupiedReceiptSlots < 4_096 else { return landingPage() }
        if changeHeadOnMiss {
            changeHeadOnMiss = false
            if let head = queue.first { dropReview(head) }
            var reply = landingPage()
            reply.primary = [reviewFact()]
            reply.tile = ordered.count
            return reply
        }
        var status = "ok"
        var reason = "ok"
        var effect = "committed"
        var primary: [String] = []
        var sendsTile = false
        let assistantKey = assistant.map { _ in FakeSeerAI.formKey(fields) }
        let work = assistant.flatMap { form in assistantKey.map { form.work(fields, key: $0) } }
        if let refusal = refusals[route] {
            // The refusal is global and precedes any key check, so a form naming another card would be refused all the
            // same. Hold the refused form to the head the page renders (`render`), like the accepted path's lookup.
            if route == "answer" || route == "conditional-answer" {
                let named = [fields["owner"], fields["stack"], fields["item"]]
                let head = ordered.first.map { [$0["who"], $0["stack"], $0["item"]] }
                let graded = ["again", "hard", "good", "easy"].contains(fields["answer"] ?? "")
                if named != head || !graded {
                    XCTFail("A refused answer names \(named) \(fields["answer"] ?? "nil"), not the rendered head \(head ?? [])")
                }
            }
            status = refusal.status
            reason = refusal.reason
            effect = "none"
        } else if let inbox {
            let mutation = applyInbox(inbox, fields)
            (status, reason, effect) = (mutation.status, mutation.reason, mutation.effect)
            primary = mutation.facts
            sendsTile = mutation.updatesReview
        } else if let settings {
            (status, reason) = ai.apply(settings, fields, importMethod: importMethod) { owner, stack, card in
                if let card { return self.item(owner: owner, stack: stack, name: card) != nil }
                return self.deck(owner: owner, name: stack) != nil
            }
            effect = "none"
        } else if let assistant, let work, let assistantKey {
            let owner = fields["owner"] ?? "", stack = fields["stack"] ?? ""
            let text = cardText(owner: owner, stack: stack, name: fields["item"] ?? fields["card"] ?? "")
            let exists = deck(owner: owner, name: stack) != nil
            (status, reason) = ai.assist(assistant, fields: fields, id: work.id, key: assistantKey,
                                         our: our, cardText: text, stackExists: exists)
            // Queueing an edit has not touched any card/stack key.
            effect = "none"
        } else if let prediction {
            (status, reason) = rwkv?.apply(prediction) ?? ("conflict", "stale-predictions")
            effect = "none"
            if status == "ok" {
                primary = [reviewFact()]
                sendsTile = true
            }
        } else if route == "conditional-answer", let refused = refusal(of: fields, citing: fields["head-revision"] ?? "") {
            // The first statement of `%answered-item` (desk 9aa0d9d, `app/seer.hoon:2889–2893`): nothing is logged,
            // no shown time is consumed, nothing is learned or copied. A missing field is an empty one, which matches none.
            status = "conflict"
            reason = refused
            effect = "none"
        } else if route == "answer" || route == "conditional-answer", let owner = fields["owner"], let stack = fields["stack"],
                  let name = fields["item"], let answer = fields["answer"], ["again", "hard", "good", "easy"].contains(answer),
                  let source = item(owner: owner, stack: stack, name: name) {
            let card = "\(owner)|\(stack)|\(name)"
            let now = DispatchTime.now().uptimeNanoseconds
            grades.append(Grade(key: card, answer: answer, shownAt: shown.removeValue(forKey: card) ?? now, answeredAt: now))
            if owner == our {
                // Only the owner branch publishes facts, and only then does the desk send a tile.
                sendsTile = true
                rwkv?.answer(owner: owner, stack: stack, item: name, grade: answer,
                             kind: source["last-review"] is NSNull ? "learn" : "review")
                var pubs = root["pubs"] as! [String: [String: Any]]
                var deck = pubs[stack]!
                var due = deck["review-items"] as! [String: Any]
                due.removeValue(forKey: name)
                deck["review-items"] = due
                pubs[stack] = deck
                root["pubs"] = pubs
                predicted = nil
                primary = [stackFact(owner: owner, name: stack, stack: deck), reviewFact()]
                var updated = source
                let learn = source["learn"] as! [String: String]
                updated["learn"] = SeerGradeFixture.learn(after: answer, box: learn["box"]!, ease: learn["ease"]!, interval: learn["interval"]!)
                updated["last-review"] = Int64(Date().timeIntervalSince1970 * 1_000)
                var items = deck["items"] as! [String: Any]
                items[name] = updated
                deck["items"] = items
                pubs[stack] = deck
                root["pubs"] = pubs
                primary.append(stackFact(owner: owner, name: stack, stack: deck))
            } else {
                // Only the owner branch calls `update-learn` (`%answered-item`): a followed grade logs the review,
                // leaves our review items and queue alone, and later pokes a separate local %new-item copy.
                copies.append((owner, stack, source))
                effect = "none"
            }
        } else {
            let mutation = applyLibrary(route, fields)
            status = mutation.status
            reason = mutation.reason
            effect = mutation.effect
            primary = mutation.facts
            sendsTile = mutation.updatesReview
        }
        receipts[key] = [
            "schema_version": 3, "idempotency_epoch": currentEpoch, "operation_id": operation, "payload_digest": "0x1",
            "submission": "0x2", "action": settings?.action ?? (route.hasSuffix("answer") ? "answered-item" : route), "status": status, "reason": reason,
            "effect": effect, "authority": "operator", "revision": receipts.count + 1, "observed_at": currentEpoch,
        ]
        if let inbox {
            if let id = inbox.changeID(fields) {
                receipts[key]?["work_ref"] = ["kind": "change", "owner": our, "scope": "root", "id": id]
                receipts[key]?["attempt"] = ai.inbox.changes[id]?["attempt"] ?? NSNull()
            } else {
                receipts[key]?["work_ref"] = NSNull()
            }
            receipts[key]?["plan_digest"] = inbox == .approve || inbox == .apply ? fields["digest"] as Any? ?? NSNull() : NSNull()
        }
        if prediction != nil {
            receipts[key]?.merge([
                "before": [], "after": [], "before_count": 0, "after_count": 0, "complete": true, "omissions": [],
                "work_ref": NSNull(), "attempt": NSNull(), "plan_digest": NSNull(), "retry_authorized": false,
                "legal_next_actions": ["seer/get-operation-result", "seer/agent-context"],
            ]) { _, value in value }
        }
        if let work {
            receipts[key]?["work_ref"] = ["kind": work.kind, "owner": assistant == .cancel ? fields["work-owner"] ?? our : our,
                                          "scope": "root", "id": work.id]
            let attempt: Int?
            if work.kind == "question", let q = ai.questions.first(where: { $0.id == work.id }) {
                // The operator receipt precedes dispatch of the new provider attempt.
                attempt = status == "ok" && (assistant == .ask || assistant == .retry) ? max(0, q.attempt - 1) : q.attempt
            } else if work.kind == "change" {
                attempt = ai.inbox.changes[work.id]?["attempt"] as? Int
            } else { attempt = ai.notes.first { $0.id == work.id && $0.active }.map { _ in 0 } }
            receipts[key]?["attempt"] = attempt as Any? ?? NSNull()
            receipts[key]?["plan_digest"] = NSNull()
        }
        if let settings {
            let loginID: String? = switch settings {
            case .start: fields["provider"].map { "login-\($0)" }
            case .retry, .submit, .cancel: fields["login-id"]
            default: nil
            }
            if let loginID {
                receipts[key]?["work_ref"] = ["kind": "login", "owner": our, "scope": "root", "id": loginID]
            } else {
                receipts[key]?["work_ref"] = NSNull()
            }
            receipts[key]?["plan_digest"] = NSNull()
            receipts[key]?["attempt"] = loginID.flatMap { ai.attempt(for: $0) } as Any? ?? NSNull()
        }
        if retireAfterCommand || (settings == .retire && status == "ok") {
            retireAfterCommand = false
            retirements += 1
            currentEpoch = "~\(2026 + retirements).11.23..21.00.00"
            // Retirement clears the table *before* retaining its own old-epoch receipt.
            let acknowledgement = settings == .retire && status == "ok" ? receipts[key] : nil
            receipts.removeAll()
            receipts[key] = acknowledgement
            occupiedReceiptSlots = 0
        }
        var reply = landingPage()
        reply.primary = primary
        if sendsTile { reply.tile = ordered.count }
        return reply
    }

    private func applyInbox(_ form: FakeSeerInbox.Form, _ fields: [String: String]) -> LibraryMutation {
        if form == .approve, let changed = ai.inbox.proposalDigestAtNextApproval {
            ai.inbox.currentProposalDigest = changed
            ai.inbox.proposalDigestAtNextApproval = nil
        }
        var next = ai.inbox
        let model = ai.models.first { $0["model_id"] == fields["model"] }
        let (status, reason) = next.perform(form, fields: fields, model: model, notes: ai.notes)
        guard status == "ok" else { return .refused(reason, status: status) }
        let mutation: LibraryMutation
        switch form {
        case .approve:
            var item = FakeSeerInbox.suggested
            item["stack"] = "hoon-runes"
            item["name"] = "gate-call"
            mutation = applyLibrary("new-item", item)
        case .apply:
            let original = FakeSeerInbox.original, edit = FakeSeerInbox.edited
            guard cardText(owner: our, stack: "hoon-runes", name: "bartis") == .init(title: original["title"]!, front: original["front"]!, back: original["back"]!),
                  let fact = editCard("bartis", in: "hoon-runes", to: .init(title: edit["title"]!, front: edit["front"]!, back: edit["back"]!)) else {
                return .refused("stale-subject", status: "conflict")
            }
            mutation = LibraryMutation(facts: [fact])
        default:
            mutation = LibraryMutation(effect: "none")
        }
        guard mutation.status == "ok" else { return mutation }
        ai.inbox = next
        let archive: FakeSeerAI.Source.Scope? = switch form {
        case .deleteCapture: fields["capture"].map(FakeSeerAI.Source.Scope.capture)
        case .deleteChange: fields["change-id"].map(FakeSeerAI.Source.Scope.change)
        default: nil
        }
        if let archive {
            for i in ai.notes.indices where ai.notes[i].active && ai.notes[i].scope == archive {
                ai.notes[i].active = false
                ai.notes[i].generation += 1
            }
        }
        return mutation
    }

    private struct LibraryMutation {
        var status = "ok"
        var reason = "ok"
        var effect = "committed"
        var facts: [String] = []
        var updatesReview = false

        static func refused(_ reason: String, status: String = "invalid") -> Self {
            Self(status: status, reason: reason, effect: "none")
        }
    }

    private func applyLibrary(_ route: String, _ fields: [String: String]) -> LibraryMutation {
        var pubs = root["pubs"] as? [String: [String: Any]] ?? [:]
        if route == "new-stack", let name = fields["name"], let title = fields["title"] {
            guard pubs[name] == nil else { return .refused("stack-id-in-use", status: "conflict") }
            let stack = FakeSeerDeck(owner: our, name: name, title: title, cards: []).encoded()
            pubs[name] = stack
            root["pubs"] = pubs
            return LibraryMutation(facts: [fact(["add-stack": [our: [name: stack]]])])
        }
        guard let name = fields["stack"] else { return .refused("invalid-command") }
        if route == "import", let owner = fields["ship"] {
            requestedImports[owner, default: []].insert(name)
            return LibraryMutation(effect: "none")
        }
        if route == "copy-stack", let owner = fields["owner"] {
            guard var copy = deck(owner: owner, name: name), owner != our,
                  var info = copy["info"] as? [String: Any],
                  var items = copy["items"] as? [String: [String: Any]] else { return .refused("action-trapped") }
            info["owner"] = our
            for (id, item) in items {
                var content = item["content"] as! [String: Any]
                content["author"] = our
                items[id]?["content"] = content
            }
            copy["info"] = info
            copy["items"] = items
            // update-owner replaces an existing destination before add-stack reads it.
            let previous = pubs.updateValue(copy, forKey: name)
            root["pubs"] = pubs
            let update = stackFact(owner: our, name: name, stack: copy)
            return LibraryMutation(facts: previous != nil ? [update, update] : [fact(["add-stack": [our: [name: copy]]])])
        }
        guard var stack = pubs[name] else {
            return route == "new-item" ? .refused("action-not-applicable", status: "blocked") : .refused("action-trapped")
        }
        if route == "delete-stack" {
            pubs[name] = nil
            root["pubs"] = pubs
            return LibraryMutation(facts: [fact(["delete-stack": ["who": our, "stack": name]]), reviewFact()], updatesReview: true)
        }
        var items = stack["items"] as! [String: [String: Any]]
        var due = stack["review-items"] as! [String: [String: Any]]
        var facts: [String] = []
        var changed = true
        switch route {
        case "new-item":
            guard let id = fields["name"], let title = fields["title"], let front = fields["front"], let back = fields["back"]
            else { return .refused("invalid-command") }
            guard items[id] == nil else { return .refused("card-id-in-use", status: "conflict") }
            let item = FakeSeerCard(id: id, title: title, front: front, back: back).encoded(owner: our)
            items[id] = item
            stack["items"] = items
            facts = [fact(["add-item": [our: [name: item]]]), stackFact(owner: our, name: name, stack: stack)]
            due[id] = item
        case "raise-item":
            guard let id = fields["item"], let item = items[id] else { return .refused("action-trapped") }
            changed = due[id] == nil
            due[id] = item
        case "review-stack":
            changed = Set(due.keys) != Set(items.keys)
            due = items
        case "delete-item":
            guard let id = fields["item"] else { return .refused("invalid-command") }
            let removed = items.removeValue(forKey: id) != nil
            due[id] = nil
            stack["items"] = items
            stack["review-items"] = due
            pubs[name] = stack
            root["pubs"] = pubs
            // No update-review or tile accompanies delete-item.
            let deleted = fact(["delete-item": ["who": our, "stack": name, "item": id]])
            return LibraryMutation(effect: removed ? "committed" : "none", facts: [deleted, stackFact(owner: our, name: name, stack: stack)])
        default:
            return .refused("invalid-command")
        }
        stack["review-items"] = due
        pubs[name] = stack
        root["pubs"] = pubs
        facts += [stackFact(owner: our, name: name, stack: stack), reviewFact()]
        return LibraryMutation(effect: changed ? "committed" : "none", facts: facts, updatesReview: true)
    }

    private func lookup(_ query: [String: String]) -> [String: Any] {
        let asked = query["idempotency-epoch"] ?? ""
        let operation = query["operation-id"] ?? ""
        if var receipt = receipts[asked + "|" + operation],
           asked == currentEpoch || receipt["action"] as? String == "retire-operation-epoch" {
            if let expected = query["digest"], expected != receipt["payload_digest"] as? String {
                receipt["status"] = "conflict"
                receipt["reason"] = "operation-digest-conflict"
                receipt["effect"] = "none"
            }
            return receipt
        }
        let (status, reason, effect): (String, String, String)
        if asked != currentEpoch {
            (status, reason, effect) = ("replay-expired", "operation-epoch-expired", "unknown")
        } else if receipts.count + occupiedReceiptSlots >= 4_096 {
            (status, reason, effect) = ("budget-exhausted", "receipt-limit", "none")
        } else {
            (status, reason, effect) = ("outcome-unknown", "receipt-not-found", "unknown")
        }
        return [
            "idempotency_epoch": asked, "operation_id": operation, "action": "unknown", "status": status,
            "reason": reason, "effect": effect, "authority": "operator", "revision": 0,
        ]
    }

    private func fact(_ value: Any) -> String {
        String(decoding: json(value).body, as: UTF8.self)
    }

    private static let loader: Data? = {
        let bundle = Bundle(for: FakeSeerAgent.self)
        let url = bundle.url(forResource: "seer-rwkv-loader", withExtension: "js", subdirectory: "Fixtures")
            ?? bundle.url(forResource: "seer-rwkv-loader", withExtension: "js")
        return url.flatMap { try? Data(contentsOf: $0) }
    }()

    private func json(_ value: Any, status: Int = 200) -> Reply {
        let data = try! JSONSerialization.data(withJSONObject: value)
        return Reply(status: status, contentType: "application/json", data: data)
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// `body-text` (`desk/app/seer/index.hoon:6661–6667`): the bytes after the first `;>` and the one byte after it,
    /// else the whole text.
    static func bodyText(_ raw: String) -> String {
        let bytes = Array(raw.utf8)
        guard let marker = bytes.indices.first(where: {
            bytes[$0] == UInt8(ascii: ";") && $0 + 1 < bytes.count && bytes[$0 + 1] == UInt8(ascii: ">")
        }) else { return raw }
        return String(decoding: bytes[min(marker + 3, bytes.count)...], as: UTF8.self)
    }

    static func form(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in text.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(parts[0]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
            let value = parts.count > 1 ? (String(parts[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "") : ""
            fields[name] = value
        }
        return fields
    }
}

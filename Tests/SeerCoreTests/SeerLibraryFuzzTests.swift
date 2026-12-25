import AeroKit
import Foundation
import FuzzSupport
import Testing
@testable import SeerCore

@Suite(.enabled(if: Fuzz.enabled)) struct SeerLibraryFuzzTests {
    @Test func factsLeaveWhatTheShipWouldServe() {
        let report = Fuzz.run("library-facts", cases: 6_000) { random in
            var model = ShipModel(&random)
            var library = try SeerLibrary(model.json(headRevision: random.oneIn(2)), our: SeerSamples.our)
            for _ in 0..<(1 + random.below(12)) {
                let checked = library.headRevision.checksAnswers
                let fact = model.change(&random)
                let applied: Bool
                do { applied = try library.apply(SeerPrimaryFact(fact.json)) == nil } catch { applied = false }
                try checkEqual(applied, fact.applies, "fact \(fact.json.jsonText())")
                try checkEqual(library.headRevision, checked ? .unknown : .unsupported, "head revision after a fact")
                let served = try SeerLibrary(model.json(headRevision: false), our: SeerSamples.our)
                try checkEqual(library.own, served.own, "our stacks after \(fact.json.jsonText())")
                try checkEqual(library.followed.filter { !$0.value.cards.isEmpty }, served.followed.filter { !$0.value.cards.isEmpty }, "followed stacks")
                try agrees(library)

                var changed = library
                if let broken = try? SeerPrimaryFact(random.mutated(fact.json, edits: 2)) {
                    do { try changed.apply(broken) } catch { try checkEqual(changed.own, library.own, "our stacks after \(error)") }
                    try agrees(changed)
                }
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func mutatedLibrariesDecodeOrThrow() {
        let report = Fuzz.run("library-decode", cases: 20_000) { random in
            let json = random.mutated(random.oneIn(4) ? SeerSamples.masterLibrary : SeerSamples.library, edits: 4)
            guard let library = try? SeerLibrary(json, our: SeerSamples.our) else { return }
            try agrees(library)
            for stack in library.ownStacks + library.followedStacks {
                _ = library.reviewAdditions(in: stack)
                for card in stack.cards {
                    if let next = card.nextReview { _ = next.formatted(date: .abbreviated, time: .shortened) + SeerTime.display(next) }
                    _ = card.lastReview.map(SeerTime.display)
                    for grade in [SeerGrade.again, .hard, .good, .easy] {
                        _ = SeerGradePreview.preview(grade, card.learn, rwkv: SeerRwkvStatus(enabled: random.oneIn(2), fresh: random.oneIn(2)))
                    }
                }
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func learningTextFollowsHoon() {
        let report = Fuzz.run("learn-text", cases: 60_000) { random in
            var expected = 0.0
            var parts: [String] = []
            for (unit, scale) in [("d", 86_400.0), ("h", 3_600), ("m", 60), ("s", 1)] where random.oneIn(2) || (unit == "s" && parts.isEmpty) {
                let amount = random.below(random.pick([2, 60, 100_000]))
                parts.append(unit + String(amount))
                expected += Double(amount) * scale
            }
            var interval = "~" + parts.joined(separator: ".")
            if random.oneIn(2) {
                let words = (0..<(1 + random.below(4))).map { _ in random.below(65_536) }
                interval += ".." + words.map { String(format: "%04x", $0) }.joined(separator: ".")
                expected += words.reversed().reduce(0.0) { ($0 + Double($1)) / 65_536 }
            }
            let box = random.below(random.pick([4, 5_000, .max]))
            let learn = try decode(ease: ".2.5", interval: interval, box: SeerAura.ud(box))
            try check(abs(learn.intervalSeconds - expected) <= max(1e-9, expected * 1e-12), "\(interval): \(learn.intervalSeconds) for \(expected)")
            try check(learn.box == box && learn.ease == 2.5, "box \(box)")

            let edits = ["..", ".", "~", "d", "-", "+", "e", "E", "0", "٣", "\u{301}", "\n", "1", "abcd", "000"]
            let broken = random.mutated(interval, tokens: edits)
            try checkEqual(try? decode(interval: broken).intervalSeconds, FoundationLearn.interval(broken), "interval \(broken.debugDescription)")
            let digits = random.mutated(SeerAura.ud(box), tokens: edits)
            try checkEqual(try? decode(box: digits).box, FoundationLearn.box(digits), "box \(digits.debugDescription)")
            let ease = random.mutated(random.pick([".2.5", ".-1", ".2.5e-3", ".1e+7"]), tokens: edits)
            try checkEqual(try? decode(ease: ease).ease, FoundationLearn.ease(ease), "ease \(ease.debugDescription)")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func receiptsNeverSettleAnotherOperation() {
        let report = Fuzz.run("receipts", cases: 80_000) { random in
            let epoch = SeerEpoch("~2026.11.23")!, operation = SeerOperationID(rwkvID: "rwkv-1-2", head: "1")!
            let actions = ["answered-item", "apply-change", "ask-card", "unknown", "new-item"]
            let expected = random.pick(actions.filter { $0 != "unknown" })
            let digest: String? = expected == "apply-change" ? "0x1" : nil
            let receipt = SeerReceipt(
                epoch: random.oneIn(4) ? "~2026.11.24" : epoch.rawValue, operation: random.oneIn(4) ? "rwkv-1-3" : operation.rawValue,
                action: random.oneIn(2) ? expected : random.pick(actions),
                status: random.pick(["ok", "invalid", "blocked", "conflict", "unauthorized", "budget-exhausted", "outcome-unknown", "replay-expired", ""]),
                reason: random.pick(["ok", "no-change", "review-head-moved", "review-card-changed", "review-card-misfiled", "review-slot-taken", "action-trapped",
                                     "affected-limit", "receipt-limit", "receipt-not-found", "operation-epoch-expired", "outcome-unknown", "operation-digest-conflict", ""]),
                effect: random.pick(["none", "committed", "staged", "unknown"]), plan: random.pick([nil, "0x1", "0x2"])
            )
            _ = receipt.title + receipt.outcome + receipt.state
            let result = receipt.result(forAction: expected, epoch: epoch, operation: operation, approvalDigest: digest) { $0 == "ok" && $1 != "unknown" }
            let addressed = receipt.epoch == epoch.rawValue && receipt.operation == operation.rawValue
            switch result {
            case .confirmed:
                try check(addressed && receipt.action == expected && receipt.isOK && (digest == nil || receipt.plan == digest), "confirmed \(receipt)")
            case .refused, .cardChanged, .cardNotGradable:
                try check(addressed && receipt.action == expected && !receipt.isOK && receipt.effect == "none" && !receipt.isMissing, "refused \(receipt)")
            case .receiptLimit: try check(addressed && receipt.effect == "none", "limit \(receipt)")
            case let .unknown(kept): try check(kept == nil || addressed, "kept \(receipt)")
            case .notSent, .lookupUnavailable, .checkLost: throw FuzzFailure("unexpected \(result)")
            }
        }
        #expect(report.failures.isEmpty)
    }

    private func decode(ease: String = ".2.5", interval: String = "~s0", box: String = "0") throws -> SeerLearn {
        try SeerLearn(SeerCursor(.object(["ease": .string(ease), "interval": .string(interval), "box": .string(box)])))
    }

    private func agrees(_ library: SeerLibrary) throws {
        var dates: [Date] = []
        for stack in Array(library.own.values) + library.followed.values {
            let names = stack.cards.map(\.name.rawValue)
            try checkEqual(names, Set(names).sorted(), "card order")
            for card in stack.cards { try check(stack.item(named: card.name) == card, "lookup of \(card.name.rawValue)") }
            try checkEqual(library.stack(stack.key), stack, "stack lookup")
            if stack.key.owner == library.our { dates += stack.cards.compactMap(\.nextReview) }
        }
        try checkEqual(library.ownStacks.map(\.key), library.own.values.sorted { $0.key.name > $1.key.name }.sorted(by: SeerStack.displayOrder).map(\.key), "display order")
        for now in dates.prefix(4) + [.distantPast, Date(timeIntervalSince1970: 1_700_000_000)] {
            let want = dates.filter { $0 > now }.min()
            try checkEqual(library.nextReview(after: now), want, "next review")
        }
        let queued = Dictionary(grouping: library.queue, by: \.stackKey)
        for key in library.own.values.map(\.key) { try checkEqual(library.due(in: key), queued[key]?.count ?? 0, "due") }
    }
}

/// Learning text read with regular expressions and Foundation's splitting, slowly, to check the byte scanner against.
private enum FoundationLearn {
    static func ease(_ text: String) -> Double? {
        guard matches(text, #"\.-?[0-9]+(?:\.[0-9]+)?(?:e[+-]?[0-9]+)?"#), let value = Double(text.dropFirst()), value.isFinite else { return nil }
        return value
    }

    static func box(_ text: String) -> Int? {
        matches(text, #"(?:[0-9]+|[0-9]{1,3}(?:\.[0-9]{3})+)"#) ? Int(text.replacingOccurrences(of: ".", with: "")) : nil
    }

    static func interval(_ text: String) -> Double? {
        guard matches(text, #"~(?!\.)(?:\.?d[0-9]+)?(?:\.?h[0-9]+)?(?:\.?m[0-9]+)?(?:\.?s[0-9]+)?(?:\.(?:\.[0-9a-f]{4}){1,4})?"#) else { return nil }
        let parts = text.dropFirst().components(separatedBy: "..")
        let units = parts[0].components(separatedBy: ".")
        guard units.allSatisfy({ $0.count > 1 }), units.count == parts[0].filter(\.isLetter).count else { return nil }
        let scales: [Character: Double] = ["d": 86_400, "h": 3_600, "m": 60, "s": 1]
        var seconds = 0.0
        for unit in units { seconds += (Double(unit.dropFirst()) ?? .infinity) * (scales[unit.first!] ?? .infinity) }
        var scale = 1.0
        for word in parts.count > 1 ? parts[1].components(separatedBy: ".") : [] {
            scale /= 65_536
            seconds += Double(UInt16(word, radix: 16) ?? 0) * scale
        }
        return seconds.isFinite ? seconds : nil
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: #"\A"# + pattern + #"\z"#, options: .regularExpression) != nil
    }
}

/// The stacks as the ship holds them, in the JSON it would serve.
private struct ShipModel {
    struct Stack {
        var items: JSONObject
        var slots: JSONObject
        var base: JSONValue
        var json: JSONValue {
            guard case var .object(fields) = base else { return base }
            fields["items"] = .object(items)
            fields["review-items"] = .object(slots)
            return .object(fields)
        }
    }

    private var stacks: [Ship: [String: Stack]] = [:]

    init(_ random: inout FuzzRandom) {
        for _ in 0..<random.below(6) {
            let owner = random.pick(SeerSamples.ships)
            let name = random.stored()
            stacks[owner, default: [:]][name] = Self.stack(owner, &random)
        }
    }

    private static func stack(_ owner: Ship, _ random: inout FuzzRandom) -> Stack {
        var items = JSONObject(), slots = JSONObject()
        for _ in 0..<random.below(6) {
            let name = random.stored()
            items[name] = item(random.oneIn(6) ? random.stored() : name, owner, &random)
            if random.oneIn(2) { slots[name] = item(name, owner, &random) }
        }
        return Stack(items: items, slots: slots, base: random.stackJSON(owner: owner, items: [:]))
    }

    /// One card in eight is due in the far future, up to 5e16 years away.
    private static func item(_ name: String, _ owner: Ship, _ random: inout FuzzRandom) -> JSONValue {
        let json = random.itemJSON(name, owner: owner)
        guard random.oneIn(8), case var .object(fields) = json, case var .object(learn)? = fields["learn"] else { return json }
        learn["interval"] = .string("~d\(random.next() >> UInt64(random.below(48)))")
        fields["learn"] = .object(learn)
        return .object(fields)
    }

    func json(headRevision: Bool) -> JSONValue {
        var subs = JSONObject()
        for (owner, held) in stacks where owner != SeerSamples.our { subs[String(owner.name.dropFirst())] = .object(JSONObject(held.mapValues(\.json))) }
        var root: JSONObject = ["pubs": .object(JSONObject((stacks[SeerSamples.our] ?? [:]).mapValues(\.json))), "subs": .object(subs), "review": .array([])]
        if headRevision { root["head-revision"] = .null }
        return .object(root)
    }

    mutating func change(_ random: inout FuzzRandom) -> (json: JSONValue, applies: Bool) {
        let owner = random.pick(SeerSamples.ships), name = random.stored(), item = random.stored()
        let who = JSONValue.string(owner.name)
        func filed(_ tag: String, _ value: JSONValue) -> JSONValue { .object([tag: .object([owner.name: .object([name: value])])]) }
        switch random.below(5) {
        case 0, 1:
            let stack = Self.stack(owner, &random)
            stacks[owner, default: [:]][name] = stack
            return (filed(random.pick(["add-stack", "update-stack"]), stack.json), true)
        case 2:
            let value = Self.item(item, owner, &random)
            guard stacks[owner]?[name] != nil else { return (filed("add-item", value), false) }
            stacks[owner]?[name]?.items[item] = value
            return (filed("add-item", value), true)
        case 3:
            stacks[owner]?[name] = nil
            return (.object(["delete-stack": .object(["who": who, "stack": .string(name)])]), true)
        default:
            let fact = JSONValue.object(["delete-item": .object(["who": who, "stack": .string(name), "item": .string(item)])])
            guard stacks[owner]?[name] != nil else { return (fact, false) }
            stacks[owner]?[name]?.items[item] = nil
            stacks[owner]?[name]?.slots[item] = nil
            return (fact, true)
        }
    }
}

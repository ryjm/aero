import AeroKit
import Foundation
import FuzzSupport
import Testing
@testable import SeerCore

@Suite(.enabled(if: Fuzz.enabled)) struct SeerReadFuzzTests {
    @Test func seerAnswersDecodeOrThrow() {
        let samples = [SeerSamples.capture, SeerSamples.proposal, SeerSamples.change, SeerSamples.preview, SeerSamples.question,
                       SeerSamples.source, SeerSamples.snapshot, SeerSamples.receipt, SeerSamples.accounts, SeerSamples.model]
        let report = Fuzz.run("seer-answers", cases: 60_000) { random in
            let json = random.mutated(random.pick(samples), edits: 4)
            let row = SeerCursor(json)
            let created = [(try? SeerCapture(row))?.created, (try? SeerChange(row))?.updated, (try? SeerQuestion(row))?.created,
                           (try? SeerSource(row))?.updated, (try? SeerSnapshot(json, reference: "0x2"))?.retrieved]
            for date in created.compactMap({ $0 }) { _ = SeerTime.display(date) }
            _ = try? SeerProposal(row)
            _ = try? SeerActivityRecord(json)
            _ = try? SeerAccount.all(json)
            _ = try? SeerModel(row)
            _ = try? SeerSource.metadata(row)
            _ = try? SeerTile(json)
            if let plan = try? SeerPlanPreview(json, owner: SeerSamples.our) {
                _ = plan.problem
                if let change = try? SeerChange(SeerCursor(SeerSamples.change)) { _ = plan.matches(change) }
                if plan.approvable { try check(!plan.diffs.isEmpty && plan.digest != "0x0", "approvable plan without effects") }
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func samplesDecodeUnchanged() throws {
        _ = try SeerCapture(SeerCursor(SeerSamples.capture))
        let proposal = try SeerProposal(SeerCursor(SeerSamples.proposal))
        #expect(try SeerPlanPreview(SeerSamples.preview, owner: SeerSamples.our).matches(proposal))
        _ = try SeerChange(SeerCursor(SeerSamples.change))
        _ = try SeerQuestion(SeerCursor(SeerSamples.question))
        #expect(try SeerSource(SeerCursor(SeerSamples.source)).hasDetailVersion(ownedBy: SeerSamples.our))
        _ = try SeerSnapshot(SeerSamples.snapshot, reference: "0x2")
        _ = try SeerActivityRecord(SeerSamples.receipt)
        _ = try SeerAccount.all(SeerSamples.accounts)
        _ = try SeerModel(SeerCursor(SeerSamples.model))
        _ = try SeerLibrary(SeerSamples.library, our: SeerSamples.our)
        _ = try SeerLibrary(SeerSamples.masterLibrary, our: SeerSamples.our)
    }

    @Test func datesFollowTheCalendar() {
        let report = Fuzz.run("seer-dates", cases: 80_000) { random in
            let year = 1 + random.below(random.pick([600, 2_100, 9_999])), month = 1 + random.below(13), day = 1 + random.below(32)
            let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
            let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
            let padded = random.oneIn(2)
            let midnight = padded ? String(format: "~%d.%02d.%02d", year, month, day) : "~\(year).\(month).\(day)"
            var raw = midnight, valid = month <= 12 && day <= lengths[min(month, 12) - 1], clock = (0, 0, 0), fraction = 0.0
            if random.oneIn(2) {
                clock = (random.below(25), random.below(61), random.below(61))
                raw += String(format: "..%02d.%02d.%02d", clock.0, clock.1, clock.2)
                let words = (0..<random.below(5)).map { _ in random.oneIn(6) ? 0 : random.below(65_536) }
                if !words.isEmpty { raw += ".." + words.map { String(format: "%04x", $0) }.joined(separator: ".") }
                valid = valid && clock.0 < 24 && clock.1 < 60 && clock.2 < 60 && words.last != 0 && (clock != (0, 0, 0) || !words.isEmpty)
                fraction = words.reversed().reduce(0.0) { ($0 + Double($1)) / 65_536 }
            }
            try checkEqual(SeerEpoch(raw) != nil, valid, raw)
            if valid {
                guard let date = SeerTime.date(raw), let start = SeerTime.date(midnight) else { throw FuzzFailure("unread date \(raw)") }
                let seconds = Double(clock.0 * 3_600 + clock.1 * 60 + clock.2)
                try check(abs(date.timeIntervalSince(start) - seconds - fraction) < 1e-3, "\(raw): \(date.timeIntervalSince(start)) s after midnight")
                let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
                let shown = "\(day) \(months[month - 1]) \(year), " + String(format: "%02d:%02d UTC", clock.0, clock.1)
                try checkEqual(SeerTime.display(start.addingTimeInterval(seconds)), shown, "display of \(raw)")
            }
            let broken = random.mutated(raw, tokens: ["..", ".", "~", "-", "\u{301}", "\u{FE0F}\u{20E3}", "٣", "0000", "A", "\n", "\u{200D}", "9999999999999999999999"])
            _ = SeerTime.date(broken)
            if SeerEpoch(broken) != nil { try check(broken.utf8.allSatisfy("~.-0123456789abcdef".utf8.contains), "accepted \(broken.debugDescription)") }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func referencesStayInTheirAlphabet() {
        let report = Fuzz.run("seer-references", cases: 80_000) { random in
            let marks = ["\u{301}", "\u{FE0F}\u{20E3}", "\u{200D}", "٣", ".", "0", "Ａ", "\n", "0x"]
            let evidence = random.mutated("0x1234.abcd.0099", tokens: marks)
            if let read = try? SeerEvidence.reference(evidence) {
                try check(read.utf8.allSatisfy("x.0123456789abcdef".utf8.contains), "accepted \(evidence.debugDescription)")
                _ = try ShipPath("/evidence/\(read)")
            }
            let cursor = random.mutated("0v3.abcde.00vv1", tokens: marks)
            let page = JSONValue.object(["status": .string("ok"), "cards": .array([]), "complete": .bool(false), "next_cursor": .string(cursor)])
            if let read = try? SeerReadPage(page, kind: .card).nextCursor {
                try check(read.utf8.allSatisfy("v.0123456789abcdefghijklmnopqrstu".utf8.contains), "accepted \(cursor.debugDescription)")
            }
            for raw in [random.mutated("gate-2", tokens: marks)] {
                if let name = try? StackName(stored: raw) { try check(name.rawValue.utf8.allSatisfy { $0 < 128 }, raw) }
                if let name = try? ItemName(stored: raw) { try check(name.rawValue.utf8.allSatisfy { $0 < 128 }, raw) }
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func formsAndQueriesKeepTheirText() {
        let report = Fuzz.run("seer-forms", cases: 60_000) { random in
            let pairs = (0..<random.below(5)).map { _ in (random.text(upTo: 6), random.text()) }
            let encoded = String(decoding: SeerForm(pairs).encoded(), as: UTF8.self)
            let decoded = pairs.isEmpty ? [] : encoded.split(separator: "&", omittingEmptySubsequences: false).map { pair -> [String?] in
                pair.split(separator: "=", omittingEmptySubsequences: false).map { String($0).removingPercentEncoding }
            }
            try checkEqual(decoded.map { $0.map { Array(($0 ?? "?").utf8) } }, pairs.map { [Array($0.0.utf8), Array($0.1.utf8)] }, encoded)

            let slug = SeerSlug.make(from: random.text(upTo: 80), fallback: "card")
            try check((try? Term(slug)) != nil && slug.utf8.count <= 60, "slug \(slug.debugDescription)")

            var query = SeerReadQuery(kind: random.pick([.stack, .card, .question, .context]))
            if random.oneIn(2) { query.stack = random.stored() }
            if random.oneIn(2) { query.cursor = random.text() }
            if random.oneIn(2) { query.owner = random.pick(SeerSamples.ships) }
            if random.oneIn(2) { query.scope = .capture(random.stored()) }
            try checkEqual(try SeerNoun.cue(query.noun.jam()), query.noun, "query noun")
            _ = try query.path
        }
        #expect(report.failures.isEmpty)
    }

    @Test func predictionBatchesKeepTheirBytes() {
        let report = Fuzz.run("prediction-batch", cases: 40_000) { random in
            let head = String(random.below(1_000_000))
            var cards = Set<String>()
            for _ in 0..<random.below(6) { cards.insert(#"{"owner":"~zod","stack":"\#(random.stored())","item":"\#(random.stored())"}"#) }
            let rows = "[" + cards.sorted().joined(separator: ",") + "]"
            let form = String(decoding: SeerForm([
                ("idempotency-epoch", "~2026.11.23..21.00.00"), ("head", head), ("operation-id", "rwkv-\(head)-7"),
                ("artifact", String(repeating: "a1", count: 32)), ("predictions", rows),
            ]).encoded(), as: UTF8.self)
            let batch = try SeerPredictionBatch(rwkvForm: form)
            try check(batch.body == Data(form.utf8) && batch.cards.count == cards.count && String(batch.head) == head, form)
            let broken = random.mutated(form, tokens: ["&", "=", "%", "%00", "+", "&head=1", "&action=x", "\u{301}", "-"])
            if let batch = try? SeerPredictionBatch(rwkvForm: broken) { try check(batch.body == Data(broken.utf8) && batch.head >= 0, broken) }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func modelOrderIgnoresArrival() {
        let report = Fuzz.run("seer-order", cases: 20_000) { random in
            let models = try (0..<random.below(9)).map { index in
                try SeerModel(SeerCursor(.object([
                    "model_id": .string(random.stored() + String(index)), "provider": .string(random.pick(["codex", "claude"])),
                    "model": .string(random.pick(["gpt-6.3-astra", "other"])), "role": .string(random.pick(["smol", "default", "slow"])), "label": .string(random.text(upTo: 4)),
                ])))
            }
            let signedIn = random.oneIn(2)
            try checkEqual(SeerModel.ordered(models.shuffled(using: &random), codexSignedIn: signedIn).map(\.id),
                           SeerModel.ordered(models, codexSignedIn: signedIn).map(\.id), "model order")
        }
        #expect(report.failures.isEmpty)
    }
}

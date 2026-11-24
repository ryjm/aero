import CryptoKit
import Foundation

/// A content-addressed manifest, wasm engine and weights for the desk loader. The fake ship's
/// clock advances one second per answer; operation ids never depend on the simulator's clock.
struct FakeRwkv {
    struct Row {
        let owner: String
        let stack: String
        let item: String
        let recall: Double
    }

    struct Batch {
        let head: Int
        let artifact: String
        let scores: [[String: String]: Int]

        init?(_ form: [String: String]) {
            struct Score: Decodable { let owner: String; let stack: String; let item: String; let ppm: UInt }
            guard let head = form["head"].flatMap(Int.init), head >= 0,
                  let artifact = form["artifact"], artifact.count == 64, artifact.allSatisfy(\.isHexDigit),
                  let encoded = form["predictions"], let rows = try? JSONDecoder().decode([Score].self, from: Data(encoded.utf8))
            else { return nil }
            var scores: [[String: String]: Int] = [:]
            for row in rows {
                let key = ["who": row.owner, "stack": row.stack, "item": row.item]
                guard let ppm = Int(exactly: row.ppm), scores.updateValue(ppm, forKey: key) == nil else { return nil }
            }
            self.head = head
            self.artifact = artifact
            self.scores = scores
        }
    }

    let files: [String: Data]
    let manifest: String
    private var log: [[String: Any]]
    private var batch: Batch?
    private(set) var accepted = 0
    private var head: Int { log.count }
    private var now: Int { 1_800_000_000_000 + (head - 1) * 1_000 }
    var fresh: Bool { batch?.head == head }

    init(predicting rows: [Row]) {
        let output = "[" + rows.map { #"{"owner":"\#($0.owner)","stack":"\#($0.stack)","item":"\#($0.item)","r":\#($0.recall)}"# }.joined(separator: ",") + "]"
        let engine = FakeRwkvEngine.module(predicting: output)
        let weights = Data("fake weights".utf8)
        let engineHash = Self.sha256(engine)
        let weightsHash = Self.sha256(weights)
        let manifest = Data(#"{"engine":{"sha256":"\#(engineHash)","url":"engine.wasm"},"weights":{"sha256":"\#(weightsHash)","url":"weights.bin"}}"#.utf8)
        self.manifest = Self.sha256(manifest)
        files = [engineHash: engine, weightsHash: weights, self.manifest: manifest]
        log = [["id": 1, "owner": "~zod", "stack": "hoon-runes", "item": "barcen", "grade": "good", "kind": "review",
                "shown_at": 1_799_999_940_000, "answered_at": 1_799_999_950_000]]
    }

    mutating func answer(owner: String, stack: String, item: String, grade: String, kind: String) {
        let event: [String: Any] = ["id": head + 1, "owner": owner, "stack": stack, "item": item, "grade": grade,
                                    "kind": kind, "shown_at": now, "answered_at": now + 1_000]
        log.append(event)
    }

    func config(epoch: String) -> [String: Any] {
        ["enabled": true, "target_ppm": 900_000, "max_daily": 200, "min_daily": 20,
         "artifact_url": "/apps/seer/rwkv/\(manifest)", "artifact_hash": manifest,
         "head": head, "fresh": fresh, "idempotency_epoch": epoch, "now_ms": now, "revlog": log]
    }

    mutating func apply(_ next: Batch) -> (status: String, reason: String) {
        guard next.scores.values.allSatisfy({ $0 <= 1_000_000 }) else { return ("invalid", "invalid-predictions") }
        guard next.head == head else { return ("conflict", "stale-predictions") }
        guard next.artifact == manifest else { return ("conflict", "stale-artifact") }
        batch = next
        accepted += 1
        return ("ok", "ok")
    }

    /// `+rwkv-queue` scores all owned cards, not just the SM-2 queue. Unscored due cards
    /// keep their SM-2 order, followed by any above-target cards needed to meet min_daily.
    func order(due: [[String: String]], cards: [[String: String]]) -> [[String: String]] {
        guard fresh, let scores = batch?.scores else { return due }
        let scored = cards.compactMap { card in scores[card].map { (card, $0) } }.sorted { $0.1 < $1.1 }
        var queue = scored.filter { $0.1 < 900_000 }.map(\.0)
        queue += due.filter { scores[$0] == nil }
        queue += scored.lazy.filter { $0.1 >= 900_000 }.prefix(max(0, 20 - queue.count)).map(\.0)
        return Array(queue.prefix(200))
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

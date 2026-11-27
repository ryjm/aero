import Foundation

/// The loader has already bound its head, ship time and epoch. Keep its bytes;
/// decoding and re-encoding URLSearchParams would change the request on the wire.
struct SeerPredictionBatch: Equatable, Sendable {
    struct InvalidForm: Error {}

    struct Card: Decodable, Hashable, Sendable {
        let owner: String
        let stack: String
        let item: String
    }

    let operation: SeerOperationID
    let epoch: SeerEpoch
    let head: Int64
    let artifact: String
    let cards: Set<Card>
    let body: Data

    init(rwkvForm: String) throws {
        var fields: [String: Substring] = [:]
        for pair in rwkvForm.split(separator: "&") {
            let separator = pair.firstIndex(of: "=") ?? pair.endIndex
            guard let name = pair[..<separator].removingPercentEncoding else { throw InvalidForm() }
            switch name {
            case "idempotency-epoch", "head", "operation-id", "artifact", "predictions":
                guard separator != pair.endIndex else { throw InvalidForm() }
                let value = pair[pair.index(after: separator)...]
                guard !value.isEmpty, fields.updateValue(value, forKey: name) == nil else { throw InvalidForm() }
            case "action": throw InvalidForm()
            default: continue
            }
        }
        guard let rawEpoch = fields["idempotency-epoch"]?.removingPercentEncoding,
              let epoch = SeerEpoch(rawEpoch), let head = fields["head"], let sequence = Int64(head),
              let id = fields["operation-id"], let operation = SeerOperationID(rwkvID: id, head: head),
              let hash = fields["artifact"],
              hash.utf8.count == 64, hash.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let json = fields["predictions"]?.replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
              let rows = try? JSONDecoder().decode([Card].self, from: Data(json.utf8)) else { throw InvalidForm() }
        cards = Set(rows)
        guard cards.count == rows.count else { throw InvalidForm() }
        artifact = String(hash)
        self.epoch = epoch
        self.operation = operation
        self.head = sequence
        body = Data(rwkvForm.utf8)
    }
}

/// Only a form refused before dispatch is `notSent`. For a dispatched form, `answered` says the route itself
/// answered, so a later receipt miss settles it.
enum SeerPredictionDelivery: Equatable, Sendable {
    case notSent, accepted, settled
    case unknown(answered: Bool)
}

import Foundation

/// The loader has already bound its head, ship time and epoch. Keep its bytes;
/// decoding and re-encoding URLSearchParams would change the request on the wire.
struct SeerPredictionBatch: Equatable, Sendable {
    struct InvalidForm: Error {}

    let operation: SeerOperationID
    let epoch: SeerEpoch
    let body: Data

    init(rwkvForm: String) throws {
        var fields: [Substring: Substring] = [:]
        for pair in rwkvForm.split(separator: "&", maxSplits: 5, omittingEmptySubsequences: false) {
            guard let separator = pair.firstIndex(of: "=") else { throw InvalidForm() }
            let name = pair[..<separator], value = pair[pair.index(after: separator)...]
            guard !value.isEmpty, fields.updateValue(value, forKey: name) == nil else { throw InvalidForm() }
        }
        guard fields.count == 5, let rawEpoch = fields["idempotency-epoch"]?.removingPercentEncoding,
              let epoch = SeerEpoch(rawEpoch), let head = fields["head"], let id = fields["operation-id"],
              let operation = SeerOperationID(rwkvID: id, head: head), let hash = fields["artifact"],
              hash.utf8.count == 64, hash.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              fields["predictions"] != nil else { throw InvalidForm() }
        self.epoch = epoch
        self.operation = operation
        body = Data(rwkvForm.utf8)
    }
}

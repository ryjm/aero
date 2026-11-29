import AeroKit

extension SeerPlanPreview {
    func changes(_ card: CardKey) -> Bool {
        diffs.contains { $0.stack == card.stack.rawValue && ($0.card == card.item.rawValue || $0.operation == "delete-stack") }
    }

    /// The desk applies a plan to filing keys. Its before/after text does not identify the occupant of a review slot.
    /// Check those keys against the ordered library before an approval leaves the app.
    @MainActor func canApply(in library: SeerLibrary) -> Bool {
        var newStacks = Set<StackName>()
        for (index, diff) in diffs.enumerated() {
            guard let name = try? StackName(stored: diff.stack) else { return false }
            if diff.operation == "create-stack" {
                guard library.own[name] == nil else { return false }
                newStacks.insert(name)
                continue
            }
            // A coherent plan can create a stack and then add cards to that empty stack.
            if newStacks.contains(name) {
                guard diff.operation == "create-card" else { return false }
                continue
            }
            guard let stack = library.own[name], case let .built(info) = stack.header, info.owner == library.our else { return false }
            if diff.card.isEmpty {
                guard diff.before?.title == info.title else { return false }
                if diff.operation == "delete-stack" {
                    let displayed = diffs[(index + 1)...].prefix { $0.stack == diff.stack && $0.operation == "delete-card" }
                    guard displayed.count == stack.cards.count,
                          diff.reviewEffect == (stack.slots.isEmpty ? "unchanged" : "removed"),
                          stack.slots.allSatisfy({ id, slot in
                              slot == CardKey(owner: library.our, stack: name, item: id) && stack.item(named: id) != nil
                          }) else { return false }
                }
                continue
            }
            guard let id = try? ItemName(stored: diff.card) else { return false }
            let card = CardKey(owner: library.our, stack: name, item: id)
            let slot = stack.slots[id]
            guard slot == nil || slot == card else { return false }
            let row = stack.item(named: id)
            if diff.operation == "create-card" {
                guard row == nil, let face = diff.after,
                      SeerLibraryMutations.refusal(of: .newItem(stack: name, id: id, title: face.title, front: face.front, back: face.back),
                                                   shown: nil, in: library) == nil else { return false }
                continue
            }
            guard let row, stack.queueKey(of: row) == card, let before = diff.before,
                  before.title == row.content.title, before.front == row.content.frontText, before.back == row.content.backText else { return false }
            if diff.operation == "delete-card", diff.reviewEffect != (slot == nil ? "unchanged" : "removed") { return false }
            if diff.operation == "queue-card", diff.reviewEffect != (slot == nil ? "queued" : "unchanged") { return false }
        }
        return true
    }
}

import AeroKit
import Foundation
import Observation

/// A stack of ours, and for a card command its row as the library showed it, as the learner chose them, with the
/// lifetimes the store had seen them in at that moment (`SeerLineage`). A library command stands for this choice alone.
struct SeerChoice: Equatable, Sendable, Identifiable {
    let stack: StackName
    let row: SeerItem?
    fileprivate let stackLife: Int
    fileprivate let rowLife: Int

    var id: String { "\(stack.rawValue)/\(row?.name.rawValue ?? "")#\(stackLife).\(rowLife)" }
}

/// What the store has seen of our stacks and their cards since Seer opened, in every library it read and every primary
/// fact it heard, applied or not. A stack's lifetime moves on each time it is seen to appear or go, or with another
/// creation date: an edit within it, to its title or a card, leaves it alone. A card's moves on each time the row filed
/// under its ID is seen to appear, go or change. The desk acts on whatever is filed under a name when a form arrives
/// (desk `31c3f8f`, `app/seer.hoon:727–813`), so a choice made in one lifetime does not stand for a stack or row seen
/// gone or replaced since, even once an equal one is back.
@MainActor @Observable
final class SeerLineage {
    @ObservationIgnored private var last: SeerLibrary?
    private var stacks: [StackName: Int] = [:]
    private var rows: [StackName: [ItemName: Int]] = [:]

    func observe(_ library: SeerLibrary) {
        defer { last = library }
        guard let previous = last?.own else { return }
        for (name, stack) in library.own {
            guard let before = previous[name] else {
                stacks[name, default: 0] += 1
                continue
            }
            if let was = before.created, let now = stack.created, was != now {
                stacks[name, default: 0] += 1
            } else if before.cards != stack.cards {
                changedRows(in: name, from: before.cards, to: stack.cards)
            }
        }
        for name in previous.keys where library.own[name] == nil {
            stacks[name, default: 0] += 1
        }
    }

    /// A fact the store did not apply, because a full read was due, still says what changed: it is applied to the last
    /// library seen.
    func hear(_ delta: JSONValue) {
        guard var next = last else { return }
        do { try next.apply(delta) } catch { return }
        observe(next)
    }

    func choice(of stack: StackName, row: SeerItem?) -> SeerChoice {
        SeerChoice(stack: stack, row: row, stackLife: stacks[stack] ?? 0, rowLife: row.flatMap { rows[stack]?[$0.name] } ?? 0)
    }

    /// Why `choice` no longer stands for what the learner chose, or nil.
    func problem(with choice: SeerChoice) -> String? {
        if stacks[choice.stack] ?? 0 != choice.stackLife {
            return last?.own[choice.stack] == nil
                ? "This stack is no longer in your library." : "This stack was deleted and made again since you chose it."
        }
        if let row = choice.row, rows[choice.stack]?[row.name] ?? 0 != choice.rowLife {
            return "This card changed since you chose it."
        }
        return nil
    }

    /// Both lists are sorted by ID, so one pass finds every row that appeared, went or changed.
    private func changedRows(in stack: StackName, from before: [SeerItem], to after: [SeerItem]) {
        var lives = rows[stack] ?? [:]
        var old = before.startIndex, new = after.startIndex
        while old < before.endIndex || new < after.endIndex {
            if new == after.endIndex || (old < before.endIndex && before[old].name < after[new].name) {
                lives[before[old].name, default: 0] += 1
                old += 1
            } else if old == before.endIndex || after[new].name < before[old].name {
                lives[after[new].name, default: 0] += 1
                new += 1
            } else {
                if before[old] != after[new] { lives[before[old].name, default: 0] += 1 }
                old += 1
                new += 1
            }
        }
        rows[stack] = lives
    }
}

private extension SeerStack {
    var created: Date? {
        if case let .built(info) = header { return info.created }
        return nil
    }
}

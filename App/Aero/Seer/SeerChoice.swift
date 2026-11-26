import AeroKit
import Foundation
import Observation

/// A stack, ours or one we follow, and for a card command its row as the library showed it, as the learner chose them,
/// with the lifetimes the library the page showed had them in (`SeerLineage`). A library command stands for this choice
/// alone.
struct SeerChoice: Equatable, Sendable, Identifiable {
    let stack: StackKey
    let row: SeerItem?
    fileprivate let stackLife: Int
    fileprivate let rowLife: Int

    var id: String { "\(stack.address)/\(row?.name.rawValue ?? "")#\(stackLife).\(rowLife)" }
}

/// What the store has seen of our stacks and their cards, and of the stacks we follow, since Seer opened, in every
/// library it read and every primary fact it heard, applied or not. A stack's lifetime moves on each time it is seen to
/// appear or go, or with another creation date: an edit within it, to its title or a card, leaves it alone. A card's
/// moves on each time the row filed under its ID in one of our stacks is seen to appear, go or change. The desk acts on
/// whatever is filed under a name when a form arrives (desk `31c3f8f`, `app/seer.hoon:727–813`), and copies whatever
/// publication it follows under a name (`:2888–2901`), so a choice made in one lifetime does not stand for a stack or
/// row seen gone or replaced since, even once an equal one is back.
///
/// A page shows the library the store last published, and its commands stand for what it shows: a choice takes the
/// lifetimes that library had (`publish`), not those of facts heard since, which a page shows only once a read publishes
/// them.
@MainActor @Observable
final class SeerLineage {
    @ObservationIgnored private var last: SeerLibrary?
    private var stacks: [StackKey: Int] = [:]
    private var rows: [StackKey: [ItemName: Int]] = [:]
    private var shownStacks: [StackKey: Int] = [:]
    private var shownRows: [StackKey: [ItemName: Int]] = [:]

    func observe(_ library: SeerLibrary) {
        defer { last = library }
        guard let previous = last else { return }
        for (name, stack) in library.own { observe(stack, was: previous.own[name], rows: true) }
        for (key, stack) in library.followed { observe(stack, was: previous.followed[key], rows: false) }
        for (name, stack) in previous.own where library.own[name] == nil { stacks[stack.key, default: 0] += 1 }
        for (key, _) in previous.followed where library.followed[key] == nil { stacks[key, default: 0] += 1 }
    }

    /// A fact the store did not apply, because a full read was due, still says what changed: it is applied to the last
    /// library seen.
    func hear(_ delta: JSONValue) {
        guard var next = last else { return }
        do { try next.apply(delta) } catch { return }
        observe(next)
    }

    /// The store published the library it observed last: pages show it now, in the lifetimes seen so far.
    func publish() {
        shownStacks = stacks
        shownRows = rows
    }

    /// The stack, and the row in it, in the lifetimes of the library last published.
    func choice(of stack: StackKey, row: SeerItem?) -> SeerChoice {
        SeerChoice(stack: stack, row: row, stackLife: shownStacks[stack] ?? 0,
                   rowLife: row.flatMap { shownRows[stack]?[$0.name] } ?? 0)
    }

    /// Why `choice` no longer stands for what the learner chose, or nil.
    func problem(with choice: SeerChoice) -> String? {
        if stacks[choice.stack] ?? 0 != choice.stackLife {
            if last?.stack(choice.stack) != nil { return "This stack was deleted and made again since you chose it." }
            return choice.stack.owner == last?.our ? "This stack is no longer in your library." : "This followed stack is unavailable."
        }
        if let row = choice.row, rows[choice.stack]?[row.name] ?? 0 != choice.rowLife {
            return "This card changed since you chose it."
        }
        return nil
    }

    /// Our stacks' cards are tracked too; a followed stack's only as a whole.
    private func observe(_ stack: SeerStack, was before: SeerStack?, rows tracked: Bool) {
        guard let before else {
            stacks[stack.key, default: 0] += 1
            return
        }
        if let was = before.created, let now = stack.created, was != now {
            stacks[stack.key, default: 0] += 1
        } else if tracked, before.cards != stack.cards {
            changedRows(in: stack.key, from: before.cards, to: stack.cards)
        }
    }

    /// Both lists are sorted by ID, so one pass finds every row that appeared, went or changed.
    private func changedRows(in stack: StackKey, from before: [SeerItem], to after: [SeerItem]) {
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

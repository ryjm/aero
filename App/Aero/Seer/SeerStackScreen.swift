import AeroKit
import SwiftUI

/// The stack page: who owns it, how many cards, and each card's front and back, sorted by card id as the web lists them.
struct SeerStackScreen: View {
    let store: SeerStore
    let key: StackKey
    let open: (SeerRoute) -> Void
    @State private var expanded: Set<ItemName> = []

    var body: some View {
        Group {
            if let library = store.library.value {
                if let stack = library.stack(key) {
                    content(stack, library: library)
                } else {
                    ContentUnavailableView(
                        "Stack unavailable",
                        systemImage: "rectangle.stack.badge.minus",
                        description: Text("This stack is missing or the link is invalid.")
                    )
                    .accessibilityIdentifier("seer-stack-missing")
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityIdentifier("seer-stack-page")
    }

    private func content(_ stack: SeerStack, library: SeerLibrary) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(stack.title)
                        .font(.system(.title2, design: .serif).weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(SeerHome.cards(stack.items.count)) · owned by \(stack.key.owner.name)")
                        .font(.subheadline)
                        .monospacedDigit()
                    if case let .failed(lines) = stack.header {
                        Text(lines.joined(separator: "\n"))
                            .font(.footnote.monospaced())
                            .foregroundStyle(SeerTone.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("seer-stack-header")
            }
            Section("Cards") {
                if stack.items.isEmpty {
                    Text("This stack has no cards.")
                        .accessibilityIdentifier("seer-stack-empty")
                } else {
                    ForEach(stack.cards, id: \.name) { item in
                        SeerCardRow(item: item, stackName: stack.key.name.rawValue, queued: library.queue.contains(CardKey(owner: stack.key.owner, stack: stack.key.name, item: item.name)), expanded: Binding(
                            get: { expanded.contains(item.name) },
                            set: { if $0 { expanded.insert(item.name) } else { expanded.remove(item.name) } }
                        ))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await store.refreshLibrary() }
    }
}

struct SeerCardRow: View {
    let item: SeerItem
    let stackName: String
    let queued: Bool
    @Binding var expanded: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 14) {
                face("Front", SeerNote(item.content.front))
                face("Back", SeerNote(item.content.back))
                Text(learning)
                    .font(.footnote)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.content.title)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(queued ? "/\(item.name.rawValue) · due" : "/\(item.name.rawValue)")
                    .font(.footnote.monospaced())
            }
            .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("seer-card-\(item.name.rawValue)")
    }

    private func face(_ title: String, _ note: SeerNote) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
            SeerNoteText(note: note, font: .body)
        }
        .accessibilityElement(children: .combine)
    }

    private var learning: String {
        var facts = ["Box \(item.learn.box)"]
        if let last = item.lastReview {
            facts.append("last reviewed \(last.formatted(date: .abbreviated, time: .omitted))")
        } else {
            facts.append("not reviewed yet")
        }
        return facts.joined(separator: " · ")
    }
}

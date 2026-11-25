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
                    SeerStateScroll {
                        SeerStateHeading(title: "Stack unavailable", id: "seer-stack-missing")
                        SeerStateDescription(text: "This stack is missing or the link is invalid.", id: "seer-stack-missing-description")
                    }
                }
            } else {
                SeerStateScroll { ProgressView() }
            }
        }
        .accessibilityIdentifier("seer-stack-page")
    }

    /// One scrolling column laid out like the review's card page: the header, the Cards heading, then the cards on one
    /// sheet of paper. It stops short of the navigation bar and the home indicator. Neither resting screen cuts a row
    /// (`SeerCardPageLayout`), and a row scrolled wholly out of the page moves just past the window's edge instead of
    /// keeping a frame under the bar or over the home indicator (`SeerOffTheWindowWhenHidden`).
    private func content(_ stack: SeerStack, library: SeerLibrary) -> some View {
        GeometryReader { viewport in
            ScrollView {
                SeerCardPageLayout(viewport: viewport.size.height) {
                    Group { page(stack, library: library) }.modifier(SeerOffTheWindowWhenHidden())
                }
                .padding(.horizontal, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            .refreshable { await store.reload() }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private func page(_ stack: SeerStack, library: SeerLibrary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("seer-stack-header")
        Text("Cards")
            .font(.headline)
            .foregroundStyle(Color(uiColor: .label))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("seer-cards-heading")
        RoundedRectangle(cornerRadius: 14)
            .fill(Color(uiColor: .secondarySystemGroupedBackground))
            .accessibilityHidden(true)
            .layoutValue(key: SeerCardPageRole.self, value: .paper)
        if stack.items.isEmpty {
            Text("This stack has no cards.")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("seer-stack-empty")
                .layoutValue(key: SeerCardPageRole.self, value: .section)
        } else {
            ForEach(stack.cards, id: \.name) { item in
                SeerCardRow(item: item, stackName: stack.key.name.rawValue, queued: library.queue.contains(CardKey(owner: stack.key.owner, stack: stack.key.name, item: item.name)), expanded: Binding(
                    get: { expanded.contains(item.name) },
                    set: { if $0 { expanded.insert(item.name) } else { expanded.remove(item.name) } }
                ))
                .layoutValue(key: SeerCardPageRole.self, value: .section)
            }
        }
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
                // Proportional: in the monospaced face, text recognition read the slash of `/second` as an `i`.
                Text(queued ? "/\(item.name.rawValue) · due" : "/\(item.name.rawValue)")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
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

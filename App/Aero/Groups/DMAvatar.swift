import AeroKit
import SwiftUI

struct DMAvatar: View {
    let summary: DMSummary
    let me: Ship?
    let size: CGFloat

    var body: some View {
        Group {
            switch summary.peer {
            case let .ship(ship):
                ShipAvatar(author: Author(ship: ship), size: size)
            case let .club(id, metadata):
                AvatarImage(url: metadata.image) {
                    members(id)
                }
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.22))
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func members(_ id: ClubID) -> some View {
        let people = Array(summary.members(excluding: me).prefix(3))
        if people.isEmpty {
            GroupGlyph(seed: id.uv, size: size, cornerRadius: size * 0.22)
        } else {
            let side = people.count == 1 ? size : size * 0.62
            ZStack {
                ForEach(people.indices, id: \.self) { index in
                    ShipAvatar(author: Author(ship: people[index]), size: side)
                        .overlay {
                            RoundedRectangle(cornerRadius: min(side * 0.26, GroupsStyle.Radius.avatar))
                                .strokeBorder(Color(.systemBackground), lineWidth: 1.5)
                        }
                        .frame(width: size, height: size, alignment: alignment(index, count: people.count))
                        .zIndex(-Double(index))
                }
            }
        }
    }

    private func alignment(_ index: Int, count: Int) -> Alignment {
        if index == 0 { return .topLeading }
        if count == 2 { return .bottomTrailing }
        return index == 1 ? .trailing : .bottom
    }
}

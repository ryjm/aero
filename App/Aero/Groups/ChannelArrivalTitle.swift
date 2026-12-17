import SwiftUI

struct ChannelArrivalTitle: View {
    let group: GroupSummary
    let channel: GroupChannel
    let arrival: ChannelArrival?
    let showingCount: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSize

    private let pillWidth: CGFloat = 56

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.85)
    }

    private var countMotion: Animation {
        showingCount ? motion : .easeOut(duration: 0.18)
    }

    private var pillTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.86, anchor: .trailing))
    }

    var body: some View {
        let compact = verticalSize == .compact
        let side: CGFloat = compact ? 26 : GroupsStyle.chatAvatarSize
        let label = "\(channel.displayTitle), \(group.displayTitle)"
        ZStack(alignment: .topTrailing) {
            HStack(spacing: 0) {
                glyph(side: side)
                    .animation(motion, value: arrival?.id)
                VStack(alignment: .leading, spacing: 0) {
                    groupLine
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, GroupsStyle.Space.hairline)
                    Text(verbatim: GroupChannel.hashtag(channel.displayTitle))
                        .font(.headline)
                        .foregroundStyle(.primary)
                }
                .lineLimit(1)
                .allowsTightening(true)
                .minimumScaleFactor(0.85)
                .contentTransition(.identity)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel(label)
            .accessibilityIdentifier("groups-arrival")
            .accessibilityShowsLargeContentViewer { Text(label) }

            if let arrival {
                ZStack {
                    if showingCount {
                        unreadPill(arrival.unreadCount)
                            .transition(pillTransition)
                    }
                }
                .frame(width: pillWidth, alignment: .trailing)
            }
        }
        .dynamicTypeSize(...(compact ? DynamicTypeSize.small : .xLarge))
        .padding(.leading, GroupsStyle.Space.tight)
        .frame(minWidth: 0, maxWidth: .infinity)
        .clipped()
        .animation(countMotion, value: showingCount)
    }

    private var groupLine: some View {
        let name = Text(verbatim: group.displayTitle)
        let slot = arrival == nil ? 0 : pillWidth + GroupsStyle.Space.tight
        let widthGuide = name.hidden().padding(.trailing, slot)
        return widthGuide.overlay(alignment: .leading) {
            name
                .padding(.trailing, showingCount ? slot : 0)
                .animation(reduceMotion ? nil : countMotion, value: showingCount)
        }
    }

    private func unreadPill(_ count: Int) -> some View {
        Text("\(count > 99 ? "99+" : count.formatted()) new")
            .font(GroupsStyle.stamp.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.9)
            .padding(.horizontal, GroupsStyle.Space.tight)
            .padding(.vertical, GroupsStyle.Space.hairline)
            .background(GroupsStyle.highlight, in: Capsule())
            .accessibilityIdentifier("groups-arrival-unread")
    }

    private func glyph(side: CGFloat) -> some View {
        GroupsAvatar(subject: .group(group), size: side)
            .dynamicTypeSize(.large)
            .id(group.flag)
            .transition(reduceMotion ? .opacity : GlyphTurn.transition)
            .frame(width: side, height: side)
            .padding(.trailing, GroupsStyle.Space.compact)
            .overlay(alignment: .trailing) {
                if let arrival, arrival.changedGroup, showingCount {
                    accent(arrival.groupImage)
                        .frame(width: GroupsStyle.Space.hairline, height: side - GroupsStyle.Space.compact)
                        .overlay(Color.primary.opacity(0.18))
                        .clipShape(Capsule())
                        .frame(width: GroupsStyle.Space.compact)
                        .transition(.opacity)
                }
            }
    }

    @ViewBuilder private func accent(_ image: GroupImage?) -> some View {
        switch image {
        case let .color(color): color.backgroundColor
        case let .url(url): AvatarImage(url: url) { Lantern.color }.blur(radius: 3)
        case nil: Lantern.color
        }
    }
}

private struct GlyphTurn: ViewModifier {
    let degrees: Double

    static var transition: AnyTransition {
        let flat = GlyphTurn(degrees: 0)
        return .asymmetric(
            insertion: .modifier(active: GlyphTurn(degrees: -65), identity: flat),
            removal: .modifier(active: GlyphTurn(degrees: 65), identity: flat)
        )
        .combined(with: .scale(scale: 0.82))
        .combined(with: .opacity)
    }

    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(degrees), axis: (x: 1, y: 0, z: 0))
    }
}

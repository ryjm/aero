import SwiftUI

struct ChannelArrivalTitle: View {
    let group: GroupSummary
    let channel: GroupChannel
    let arrival: ChannelArrival?
    let entering: Bool
    @State private var showingCount = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSize

    private let pillWidth: CGFloat = 56

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.85)
    }

    var body: some View {
        let compact = verticalSize == .compact
        let side: CGFloat = compact ? 26 : GroupsStyle.chatAvatarSize
        let label = "\(channel.displayTitle), \(group.displayTitle)"
        let crossGroup = arrival?.changedGroup == true
        let showGroup = !entering || !crossGroup
        let step = entering ? nil : arrival?.id
        ZStack(alignment: .bottomTrailing) {
            HStack(spacing: 0) {
                glyph(side: side, visible: showGroup)
                VStack(alignment: .leading, spacing: 0) {
                    line(group.displayTitle, id: group.flag, visible: showGroup)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    line(
                        GroupChannel.hashtag(channel.displayTitle), id: step, visible: !entering,
                        trailing: arrival == nil ? 0 : pillWidth + GroupsStyle.Space.tight
                    )
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .animation(crossGroup && !reduceMotion ? motion.delay(0.06) : motion, value: step)
                }
            }
            .animation(motion, value: step)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel(label)
            .accessibilityIdentifier("groups-arrival")
            .accessibilityShowsLargeContentViewer { Text(label) }

            if let count = arrival?.unreadCount, count > 0 {
                unreadPill(count)
            }
        }
        .dynamicTypeSize(...(compact ? DynamicTypeSize.small : .xLarge))
        .padding(.leading, GroupsStyle.Space.tight)
        .frame(minWidth: 0, idealWidth: 208, maxWidth: 208)
        .clipped()
        .animation(showingCount ? motion : .easeOut(duration: 0.18), value: showingCount)
        .task(id: arrival?.id) {
            guard !Task.isCancelled else { return }
            showingCount = arrival != nil
            guard showingCount else { return }
            do {
                try await Task.sleep(for: .milliseconds(1600))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            showingCount = false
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
            .frame(width: pillWidth, alignment: .trailing)
            .scaleEffect(reduceMotion || showingCount ? 1 : 0.86, anchor: .trailing)
            .opacity(showingCount ? 1 : 0)
            .accessibilityIdentifier("groups-arrival-unread")
            .accessibilityHidden(!showingCount)
    }

    private func glyph(side: CGFloat, visible: Bool) -> some View {
        Color.clear.frame(width: side, height: side)
            .overlay {
                if visible {
                    GroupsAvatar(subject: .group(group), size: side)
                        .dynamicTypeSize(.large)
                        .id(group.flag)
                        .transition(reduceMotion ? .opacity : GlyphTurn.transition)
                }
            }
            .padding(.trailing, GroupsStyle.Space.compact)
            .overlay(alignment: .trailing) {
                if let arrival, arrival.changedGroup {
                    accent(arrival.groupImage)
                        .frame(width: GroupsStyle.Space.hairline, height: side - GroupsStyle.Space.compact)
                        .overlay(Color.primary.opacity(0.18))
                        .clipShape(Capsule())
                        .frame(width: GroupsStyle.Space.compact)
                        .opacity(showingCount ? 1 : 0)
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

    private func line(_ title: String, id: some Hashable, visible: Bool, trailing: CGFloat = 0) -> some View {
        Text(verbatim: " ")
            .fixedSize()
            .hidden()
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                if visible {
                    Text(verbatim: title)
                        .lineLimit(1)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.85)
                        .padding(.trailing, trailing)
                        .id(id)
                        .transition(.asymmetric(
                            insertion: reduceMotion ? .opacity : LogbookMotion.turnover, removal: .identity
                        ))
                }
            }
            .clipped()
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

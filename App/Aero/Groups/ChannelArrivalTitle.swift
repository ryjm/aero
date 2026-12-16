import SwiftUI

struct ChannelArrivalTitle: View {
    let group: GroupSummary
    let channel: GroupChannel
    let arrival: ChannelArrival?
    let entering: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSize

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
        HStack(spacing: GroupsStyle.Space.compact) {
            Color.clear.frame(width: side, height: side)
                .overlay {
                    if showGroup {
                        GroupsAvatar(subject: .group(group), size: side)
                            .dynamicTypeSize(.large)
                            .id(group.flag)
                            .transition(reduceMotion ? .opacity : GlyphTurn.transition)
                    }
                }
            VStack(alignment: .leading, spacing: 0) {
                line(group.displayTitle, id: group.flag, visible: showGroup)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                line("#\(channel.displayTitle)", id: step, visible: !entering)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .animation(crossGroup && !reduceMotion ? motion.delay(0.06) : motion, value: step)
            }
            .dynamicTypeSize(...(compact ? DynamicTypeSize.small : .xLarge))
        }
        .animation(motion, value: step)
        .frame(minWidth: 88, idealWidth: 176, maxWidth: 176)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(label)
        .accessibilityIdentifier("groups-arrival")
        .accessibilityShowsLargeContentViewer { Text(label) }
    }

    private func line(_ title: String, id: some Hashable, visible: Bool) -> some View {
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
                        .id(id)
                        .transition(reduceMotion ? .opacity : LogbookMotion.turnover)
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

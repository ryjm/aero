import SwiftUI

extension AnyTransition {
    @MainActor static var channelTurn: AnyTransition {
        .asymmetric(
            insertion: .move(edge: .trailing),
            removal: .modifier(active: RecedingPage(depth: 1), identity: RecedingPage(depth: 0))
        )
    }
}

private struct RecedingPage: ViewModifier {
    let depth: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay(Color.black.opacity(0.14 * depth).allowsHitTesting(false))
            .scaleEffect(1 - 0.04 * depth, anchor: .leading)
    }
}

struct GroupsArrivalTitle: View {
    let group: GroupSummary
    let channel: GroupChannel
    let layout: GroupsLayout
    let landing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let name = group.meta.title.isEmpty ? group.flag.name.value : group.meta.title
        let title = channel.meta.title.isEmpty ? channel.nest.name.value : channel.meta.title
        let compact = layout == .stack
        let fade = Animation.easeInOut(duration: 0.18)
        HStack(spacing: GroupsStyle.Space.compact) {
            GroupsAvatar(subject: .group(group), size: compact ? 28 : 32)
                .scaleEffect(landing && !reduceMotion ? (compact ? 0.76 : 1.12) : 1)
                .animation(landing || reduceMotion ? nil : .spring(duration: 0.36, bounce: 0.34), value: landing)
                .opacity(landing ? 0 : 1)
                .animation(compact ? fade : nil, value: landing)
                .anchorPreference(key: GroupsFlightBounds.self, value: .bounds) { [.title: $0] }
            VStack(alignment: .leading, spacing: 0) {
                Text("#\(title)")
                    .font(.headline)
                    .contentTransition(.opacity)
                    .animation(fade, value: channel.nest)
                Text(name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .opacity(compact && landing ? 0 : 1)
                    .animation(fade, value: landing)
                    .animation(fade, value: group.flag)
            }
            .lineLimit(1)
            .allowsTightening(true)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, alignment: .leading)
            .offset(y: compact && landing && !reduceMotion ? 7 : 0)
            .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: landing)
        }
        .dynamicTypeSize(...(compact ? DynamicTypeSize.xLarge : .accessibility5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(name)")
        .accessibilityAddTraits(.isHeader)
        .accessibilityShowsLargeContentViewer { Text("\(title), \(name)") }
        .accessibilityIdentifier("groups-arrival")
    }
}

struct GroupsLandingStrip: View {
    let arrival: GroupsArrival?
    let group: GroupSummary?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
            if let arrival, let group {
                HStack(spacing: GroupsStyle.Space.compact) {
                    GroupsAvatar(subject: .group(group), size: 32)
                    Text(arrival.groupTitle)
                        .font(.headline)
                        .lineLimit(2)
                        .contentTransition(.opacity)
                }
                .padding(.horizontal, GroupsStyle.Space.inset)
                .padding(.vertical, GroupsStyle.Space.compact)
                .frame(maxWidth: .infinity)
                .background {
                    Color.clear.overlay { tint(arrival.image) }.clipped().opacity(0.14)
                }
                .background(.regularMaterial)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .offset(x: direction == .leftToRight ? 44 : -44, y: 0).combined(with: .opacity),
                    removal: .offset(x: 0, y: -20).combined(with: .opacity)
                ))
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .snappy(duration: 0.32), value: arrival != nil)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func tint(_ image: GroupImage?) -> some View {
        switch image {
        case let .color(color): color.backgroundColor
        case let .url(url): AvatarImage(url: url) { Lantern.wash }
        case nil: Lantern.wash
        }
    }
}

struct GroupsFlightBounds: PreferenceKey {
    enum Endpoint { case rail, title }
    typealias Value = [Endpoint: Anchor<CGRect>]

    static var defaultValue: Value { [:] }

    static func reduce(value: inout Value, nextValue: () -> Value) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct GroupsGlyphFlight: ViewModifier {
    let arrival: GroupsArrival?
    let group: GroupSummary?
    let landed: @MainActor (UInt64) -> Void

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(GroupsFlightBounds.self) { anchors in
            if let arrival, let group {
                GeometryReader { proxy in
                    if let rail = anchors[.rail], let title = anchors[.title] {
                        FlyingAvatar(group: group, source: proxy[rail], target: proxy[title], height: proxy.size.height) {
                            landed(arrival.id)
                        }
                        .id(arrival.id)
                    } else {
                        Color.clear.onAppear { landed(arrival.id) }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

private struct FlyingAvatar: View {
    let group: GroupSummary
    let source: CGRect
    let target: CGRect
    let height: CGFloat
    let landed: @MainActor () -> Void
    @State private var launched = false

    var body: some View {
        let radius = source.height / 2
        let startY = min(max(radius, source.midY), height - radius)
        GroupsAvatar(subject: .group(group), size: 32)
            .scaleEffect(launched ? 1.12 : source.width / max(target.width, 1))
            .position(x: launched ? target.midX : source.midX, y: launched ? target.midY : startY)
            .onAppear {
                withAnimation(.smooth(duration: 0.4)) {
                    launched = true
                } completion: {
                    landed()
                }
            }
    }
}

struct RevealSelection<ID: Hashable>: ViewModifier {
    let selected: ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.onChange(of: selected, initial: true) { _, row in
                guard let row else { return }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) {
                    proxy.scrollTo(row)
                }
            }
        }
    }
}

struct GroupsSelectionPill: View {
    let selected: Bool
    let namespace: Namespace.ID
    var rail = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if selected {
                if reduceMotion {
                    pill.transition(.opacity)
                } else {
                    pill.matchedGeometryEffect(id: "selection", in: namespace)
                        .transition(.identity)
                }
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .snappy(duration: 0.34), value: selected)
    }

    @ViewBuilder private var pill: some View {
        if rail {
            let shape = RoundedRectangle(cornerRadius: GroupsStyle.Radius.surface, style: .continuous)
            shape.fill(GroupsStyle.selection)
                .overlay { shape.strokeBorder(Lantern.color, lineWidth: GroupsStyle.Space.hairline) }
        } else {
            Capsule(style: .continuous)
                .fill(GroupsStyle.selection)
                .padding(.horizontal, GroupsStyle.Space.tight)
        }
    }
}

import SwiftUI

private extension GroupsArrival {
    var channelLabel: String { channelTitle.hasPrefix("#") ? channelTitle : "#\(channelTitle)" }
    var title: String { "\(group.title) · \(channelLabel)" }
}

extension EnvironmentValues {
    @Entry var groupsArrivalAutoDismiss: Bool = true
}

struct GroupsArrivalPresentation: ViewModifier {
    let arrival: GroupsArrival?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.groupsArrivalAutoDismiss) private var autoDismiss
    @State private var titleFrame = CGRect.zero
    @State private var cardFrame = CGRect.zero
    @State private var phase = Phase.ready

    private enum Phase: Equatable {
        case ready
        case showing(UInt64)
        case settling(UInt64)
        case settled(UInt64)
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let arrival, phase != .settled(arrival.id) {
                    card(arrival)
                        .padding(.horizontal, GroupsStyle.Space.inset)
                        .padding(.top, GroupsStyle.Space.compact)
                        .task(id: arrival.id) { await present(arrival) }
                }
            }
            .toolbar {
                if let arrival {
                    ToolbarItem(placement: .principal) {
                        title(arrival)
                    }
                }
            }
            .onChange(of: arrival?.id) { _, id in
                if id == nil { phase = .ready }
            }
            .sensoryFeedback(trigger: arrival) { (_: GroupsArrival?, next: GroupsArrival?) -> SensoryFeedback? in
                guard let next else { return nil }
                return .impact(weight: next.changedGroup ? .medium : .light)
            }
    }

    private func title(_ arrival: GroupsArrival) -> some View {
        let visible = phase == .settling(arrival.id) || phase == .settled(arrival.id)
        return Color.clear
            .frame(minWidth: 0, idealWidth: 280, maxWidth: 280)
            .frame(height: 40)
            .overlay {
                ViewThatFits(in: .horizontal) {
                    Text(arrival.title).font(.subheadline.weight(.semibold))
                    VStack(spacing: 0) {
                        Text(arrival.group.title).font(.caption2).foregroundStyle(.secondary)
                        Text(arrival.channelLabel).font(.footnote.weight(.semibold))
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(.opacity)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { titleFrame = $0 }
            .opacity(visible ? 1 : 0)
            .animation(.easeInOut(duration: reduceMotion ? 0.18 : 0.22), value: visible)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel(arrival.title)
            .accessibilityIdentifier("groups-arrival-header")
            .accessibilityHidden(!visible)
    }

    private func transform(for arrival: GroupsArrival) -> (scale: CGFloat, offset: CGSize) {
        guard !reduceMotion else { return (1, .zero) }
        switch phase {
        case .ready, .settled:
            return (0.92, CGSize(width: 0, height: arrival.changedGroup ? -24 : -14))
        case .showing:
            return (1, .zero)
        case .settling:
            let target = CGSize(width: titleFrame.midX - cardFrame.midX, height: titleFrame.midY - cardFrame.midY)
            guard !titleFrame.isEmpty, !cardFrame.isEmpty, target.height < 0, abs(target.width) < cardFrame.width / 2
            else { return (0.5, CGSize(width: 0, height: -cardFrame.height)) }
            return (min(titleFrame.width / cardFrame.width, titleFrame.height / cardFrame.height), target)
        }
    }

    private func card(_ arrival: GroupsArrival) -> some View {
        let showing = if case .showing = phase { true } else { false }
        let transform = transform(for: arrival)
        return Button {
            settle(arrival)
        } label: {
            ArrivalCard(arrival: arrival)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(arrival.title)
        .accessibilityValue("\(arrival.unreadCount) new")
        .accessibilityHint("Dismiss")
        .accessibilityIdentifier("groups-arrival")
        .accessibilityHidden(!showing)
        .allowsHitTesting(showing)
        .scaleEffect(transform.scale)
        .offset(transform.offset)
        .opacity(showing ? 1 : 0)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cardFrame = $0 }
    }

    private func present(_ arrival: GroupsArrival) async {
        guard !Task.isCancelled else { return }
        let spring = arrival.changedGroup ? Animation.spring(duration: 0.42, bounce: 0.22) : .snappy(duration: 0.3)
        withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : spring) {
            phase = .showing(arrival.id)
        }
        guard autoDismiss else { return }
        do {
            try await Task.sleep(for: .milliseconds(arrival.changedGroup ? 1150 : 1050))
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        settle(arrival)
    }

    private func settle(_ arrival: GroupsArrival) {
        guard phase == .showing(arrival.id) else { return }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : .smooth(duration: 0.34)) {
            phase = .settling(arrival.id)
        } completion: {
            if phase == .settling(arrival.id) { phase = .settled(arrival.id) }
        }
    }
}

private struct ArrivalCard: View {
    let arrival: GroupsArrival
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealedGroup: GroupFlag?

    var body: some View {
        let large = typeSize >= .xxLarge
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: GroupsStyle.Space.tight))
            : AnyLayout(HStackLayout(spacing: GroupsStyle.Space.regular))
        let shape = RoundedRectangle(cornerRadius: GroupsStyle.Radius.surface, style: .continuous)
        HStack(spacing: GroupsStyle.Space.regular) {
            glyph
            layout {
                VStack(alignment: .leading, spacing: GroupsStyle.Space.hairline) {
                    Text(arrival.group.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(arrival.channelLabel)
                        .font(.headline)
                }
                .lineLimit(large ? 2 : 1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(arrival.unreadCount > 99 ? "99+" : arrival.unreadCount.formatted()) new")
                    .font(GroupsStyle.stamp.weight(.semibold))
                    .padding(.horizontal, GroupsStyle.Space.compact)
                    .padding(.vertical, GroupsStyle.Space.tight)
                    .background(GroupsStyle.highlight, in: Capsule())
                    .fixedSize()
            }
            .contentTransition(.opacity)
            .animation(.easeInOut(duration: 0.16), value: arrival.id)
        }
        .padding(.vertical, GroupsStyle.Space.regular)
        .padding(.horizontal, GroupsStyle.Space.inset)
        .frame(maxWidth: 384)
        .background {
            shape.fill(.regularMaterial)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                .padding(.vertical, arrival.changedGroup ? 0 : GroupsStyle.Space.tight)
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: arrival.changedGroup)
        }
        .overlay(alignment: .leading) {
            if arrival.changedGroup {
                accent.frame(width: 3, height: 28).clipShape(Capsule()).padding(.leading, GroupsStyle.Space.tight)
            }
        }
        .contentShape(shape)
    }

    @ViewBuilder private var accent: some View {
        switch arrival.group.image {
        case let .color(color): color.backgroundColor
        case let .url(url): AvatarImage(url: url) { Lantern.color }.blur(radius: 3)
        case nil: Lantern.color
        }
    }

    private var glyph: some View {
        let revealed = !arrival.changedGroup || revealedGroup == arrival.group.flag
        return ZStack {
            if let previous = arrival.previousGroup {
                GroupsAvatar(subject: .identity(previous), size: GroupsStyle.chatAvatarSize)
                    .offset(x: reduceMotion || !revealed ? 0 : -32)
                    .opacity(revealed ? 0 : 1)
            }
            GroupsAvatar(subject: .identity(arrival.group))
                .offset(x: reduceMotion || revealed ? 0 : 32)
                .opacity(revealed ? 1 : 0)
        }
        .clipped()
        .task(id: arrival.id) {
            guard !Task.isCancelled else { return }
            let slide = Animation.snappy(duration: 0.36).delay(0.08)
            withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : slide) {
                revealedGroup = arrival.group.flag
            }
        }
    }
}

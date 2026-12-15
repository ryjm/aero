import SwiftUI

enum GroupsStateView: View {
    enum Resource: String {
        case groups, posts, replies
    }

    struct Action {
        let title: String
        let perform: @MainActor () async -> Void
    }

    case loading(Resource, inline: Bool = false)
    case empty(title: String, message: String? = nil, action: Action? = nil)
    case failed(Resource, retry: @MainActor () async -> Void)

    var title: String {
        switch self {
        case let .loading(resource, _): "Loading \(resource.rawValue)"
        case let .empty(title, _, _): title
        case let .failed(resource, _): "Couldn't load \(resource.rawValue)"
        }
    }

    var message: String? {
        switch self {
        case .loading: nil
        case let .empty(_, message, _): message
        case .failed: "Your ship didn't answer.\nCheck the connection and try again."
        }
    }

    var action: Action? {
        switch self {
        case .loading: nil
        case let .empty(_, _, action): action
        case let .failed(_, retry): Action(title: "Retry", perform: retry)
        }
    }

    var body: some View {
        switch self {
        case let .loading(resource, inline):
            GroupsSkeleton(home: resource == .groups, inline: inline)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
        case .empty(_, nil, nil):
            GroupsSectionHeader(title: title)
        case .empty, .failed:
            StateMessage(state: self)
        }
    }
}

private struct StateMessage: View {
    let state: GroupsStateView
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .accessibilityElement(children: .contain)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(GroupsStyle.Motion.gentle.animation(reduceMotion: reduceMotion)) {
                appeared = true
            }
        }
    }

    private var content: some View {
        VStack(spacing: GroupsStyle.Space.section) {
            if case .failed = state {
                Image(systemName: "wifi.exclamationmark")
                    .font(GroupsStyle.screenTitle)
                    .foregroundStyle(Lantern.color, .secondary)
                    .accessibilityHidden(true)
                    .sensoryFeedback(GroupsStyle.Haptic.failure, trigger: appeared)
            } else {
                GroupsAvatar(seed: "groups", size: 56)
                    .modifier(LanternShimmer(repeating: false))
            }
            VStack(spacing: GroupsStyle.Space.compact) {
                Text(state.title)
                    .font(GroupsStyle.rowTitleUnread)
                    .accessibilityAddTraits(.isHeader)
                if let message = state.message {
                    Text(message)
                        .font(GroupsStyle.preview)
                        .foregroundStyle(.secondary)
                }
            }
            if let action = state.action {
                Button {
                    Task { await action.perform() }
                } label: {
                    Text(action.title)
                        .font(GroupsStyle.preview.weight(.semibold))
                        .padding(.horizontal, GroupsStyle.Space.section)
                        .padding(.vertical, GroupsStyle.Space.compact)
                        .frame(minHeight: 44)
                        .background(Lantern.color.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .multilineTextAlignment(.center)
        .padding(GroupsStyle.Space.inset)
        .frame(maxWidth: .infinity)
    }
}

private struct GroupsSkeleton: View {
    let home: Bool
    let inline: Bool

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach((1...(inline ? 2 : 8)).reversed(), id: \.self) { count in
                VStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { index in
                        row(index, last: index == count - 1)
                    }
                }
            }
        }
        .redacted(reason: .placeholder)
        .modifier(LanternShimmer(repeating: true))
        .padding(.horizontal, home ? GroupsStyle.Space.inset : 0)
        .background {
            if home {
                RoundedRectangle(cornerRadius: GroupsStyle.Radius.surface, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            }
        }
        .padding(inline ? 0 : GroupsStyle.Space.inset)
        .frame(maxHeight: inline ? nil : .infinity, alignment: .top)
        .allowsHitTesting(false)
    }

    private func row(_ index: Int, last: Bool) -> some View {
        HStack(alignment: home ? .center : .top, spacing: GroupsStyle.Space.regular) {
            GroupsAvatar(seed: "", size: home ? 44 : 32)
            VStack(alignment: .leading, spacing: GroupsStyle.Space.tight) {
                HStack(spacing: GroupsStyle.Space.compact) {
                    line(10 + index * 3 % 7, font: home ? GroupsStyle.rowTitle : GroupsStyle.meta)
                    if home { Spacer(minLength: GroupsStyle.Space.compact) }
                    line(home ? 4 : 7, font: GroupsStyle.stamp).foregroundStyle(.secondary)
                }
                line(20 + index * 7 % 13, font: home ? GroupsStyle.preview : GroupsStyle.postBody)
                    .foregroundStyle(home ? .secondary : .primary)
                if !home && index.isMultiple(of: 2) {
                    line(12 + index, font: GroupsStyle.postBody)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, home ? GroupsStyle.Space.regular : 0)
            .overlay(alignment: .bottom) {
                if home && !last { Divider() }
            }
        }
        .padding(.vertical, home ? 0 : GroupsStyle.Space.regular)
    }

    private func line(_ length: Int, font: Font) -> some View {
        Text(String(repeating: "x", count: length))
            .font(font)
            .lineLimit(1)
    }
}

private struct LanternShimmer: ViewModifier {
    let repeating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swept = false

    func body(content: Content) -> some View {
        content.overlay {
            if !reduceMotion {
                LinearGradient(
                    colors: [.clear, Lantern.color.opacity(0.7), .clear],
                    startPoint: UnitPoint(x: swept ? 1 : -1, y: 0.45),
                    endPoint: UnitPoint(x: swept ? 2 : 0, y: 0.55)
                )
                .mask(content)
                .allowsHitTesting(false)
                .onAppear {
                    let sweep = Animation.linear(duration: 2.4)
                    withAnimation(repeating ? sweep.repeatForever(autoreverses: false) : sweep) {
                        swept = true
                    }
                }
                .onDisappear { swept = false }
            }
        }
    }
}

import AeroKit
import SwiftUI

enum GroupsLayout: Equatable {
    case stack
    case split

    static let splitWidth: CGFloat = 600
    static let railWidth: CGFloat = 72

    static func choose(sizeClass: UserInterfaceSizeClass?, width: CGFloat) -> GroupsLayout {
        if sizeClass == .compact || width < splitWidth { return .stack }
        return .split
    }

    static func listWidth(total: CGFloat) -> CGFloat {
        min(380, max(300, (total - railWidth) * 0.5))
    }
}

enum GroupsPlace: Equatable, CaseIterable {
    case home
    case group
}

enum GroupsToolbarItem: Equatable {
    case back
    case appSwitcher
    case shellMenu
    case openWeb
}

enum GroupsToolbar {
    static func folded(_ place: GroupsPlace, hosted: Bool) -> [GroupsToolbarItem] {
        if hosted { return [.back, .appSwitcher, .shellMenu] }
        switch place {
        case .home: return [.openWeb]
        case .group: return [.back, .openWeb]
        }
    }
}

enum GroupsTime {
    static func short(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 60 * 24 { return "\(minutes / 60)h" }
        if minutes < 60 * 48 { return "Yesterday" }
        if minutes < 60 * 24 * 7 { return "\(minutes / (60 * 24))d" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func spoken(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
    }
}

struct GroupsScreen: View {
    let openWeb: @MainActor () async -> Void
    private let now: @MainActor () -> Date
    @State private var state: GroupsState
    @State private var selection: GroupsSelection
    @State private var width: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(AppChrome.self) private var chrome: AppChrome?

    init(
        access: any ShipAccess,
        openWeb: @escaping @MainActor () async -> Void,
        selection: GroupsSelection = GroupsSelection(),
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.openWeb = openWeb
        self.now = now
        _state = State(initialValue: GroupsState(client: GroupsClient(access)))
        _selection = State(initialValue: selection)
    }

    private var layout: GroupsLayout {
        GroupsLayout.choose(sizeClass: sizeClass, width: width)
    }

    private var openGroup: GroupSummary? {
        guard let flag = selection.group else { return nil }
        return state.phase.home?.group(flag)
    }

    private var place: GroupsPlace {
        openGroup == nil ? .home : .group
    }

    private var standaloneItems: [GroupsToolbarItem] {
        GroupsToolbar.folded(place, hosted: false)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { value in
                width = value
            }
            .background(Color(.systemGroupedBackground))
            .tint(Lantern.color)
            .navigationTitle(openGroup?.meta.title ?? "Groups")
            .navigationBarTitleDisplayMode(place == .home ? .large : .inline)
            .navigationBarBackButtonHidden(chrome != nil || place == .group)
            .toolbar {
                if chrome == nil && standaloneItems.contains(.back) {
                    ToolbarItem(placement: .navigation) {
                        Button("Back to Groups", systemImage: "chevron.backward") { close() }
                            .labelStyle(.iconOnly)
                            .accessibilityIdentifier("groups-toolbar-back")
                    }
                }
                if chrome == nil && standaloneItems.contains(.openWeb) {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Open on web", systemImage: "safari") {
                            Task { await openWeb() }
                        }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("groups-toolbar-web")
                    }
                }
            }
            .onChange(of: GroupsChromeKey(layout: layout, inGroup: place == .group), initial: true) { _, key in
                chrome?.inner = key.layout == .stack && key.inGroup ? InnerBack(title: "Groups", action: { close() }) : nil
            }
            .onDisappear { chrome?.inner = nil }
            .task { await state.load() }
    }

    @ViewBuilder private var content: some View {
        switch state.phase {
        case .idle, .loading:
            ProgressView("Loading groups")
                .accessibilityIdentifier("groups-loading")
        case .empty:
            ContentUnavailableView {
                Label("No groups yet", systemImage: "person.3")
            } description: {
                Text("Groups and messages you join will show up here.")
            } actions: {
                Button("Open Groups on web") { Task { await openWeb() } }
            }
            .accessibilityIdentifier("groups-empty")
        case .failed:
            ContentUnavailableView {
                Label("Couldn't load groups", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Your ship didn't answer. Check the connection and try again.")
            } actions: {
                Button("Try Again") { Task { await state.retry() } }
                    .buttonStyle(.borderedProminent)
            }
            .accessibilityIdentifier("groups-failed")
        case let .loaded(home):
            switch layout {
            case .stack:
                stack(home)
            case .split:
                split(home)
            }
        }
    }

    @ViewBuilder private func stack(_ home: GroupsHome) -> some View {
        if let group = openGroup {
            GroupPage(group: group, now: now(), openWeb: openWeb)
        } else {
            homeList(home)
        }
    }

    private func split(_ home: GroupsHome) -> some View {
        HStack(spacing: 0) {
            GroupRail(home: home, selected: selection.group, now: now()) { flag in
                selection.open(flag)
            }
            .frame(width: GroupsLayout.railWidth)
            Divider()
            Group {
                if let group = openGroup {
                    GroupPage(group: group, now: now(), openWeb: openWeb)
                } else {
                    homeList(home)
                }
            }
            .frame(width: GroupsLayout.listWidth(total: width))
            Divider()
            ContentUnavailableView {
                Label("Pick a channel", systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text("Choose a group, then a channel to read.")
            }
            .frame(minWidth: 180, maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("groups-detail")
        }
    }

    private func homeList(_ home: GroupsHome) -> some View {
        GroupsHomeView(home: home, now: now(), refresh: { await state.load() }) { flag in
            selection.open(flag)
        }
    }

    private func close() {
        selection.open(nil)
    }
}

private struct GroupsChromeKey: Equatable {
    let layout: GroupsLayout
    let inGroup: Bool
}

import AeroKit
import SwiftUI
import UIKit

extension Lantern {
    static let letterInk = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.79, blue: 0.54, alpha: 1)
            : UIColor(red: 0.54, green: 0.29, blue: 0.03, alpha: 1)
    })
}

struct DMLetters: View {
    let store: DMConversation
    let summary: DMSummary
    let now: Date
    @State private var replying: DMLetter?

    var body: some View {
        Group {
            if store.loaded {
                DMTranscript(store: store, summary: summary, now: now, reading: replying == nil) { letter in
                    replying = letter
                }
            } else if store.error != nil {
                GroupsStateView.failed(.posts) { await store.refresh() }
            } else {
                GroupsStateView.loading(.posts)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groups-dm-thread")
        .sensoryFeedback(GroupsStyle.Haptic.failure, trigger: store.error) { _, error in error != nil }
        .onChange(of: store.error) { _, error in
            if let error { AccessibilityNotification.Announcement(error).post() }
        }
        .sheet(item: $replying) { root in
            NavigationStack {
                Group {
                    if let parent = store.letters.first(where: { $0.id == root.id }), parent.message != nil {
                        DMTranscript(store: store, summary: summary, now: now, reading: false, parent: parent)
                    } else {
                        Text("Message deleted").foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("Replies")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { replying = nil }
                            .accessibilityIdentifier("groups-dm-replies-done")
                    }
                }
            }
            .tint(Lantern.color)
        }
    }
}

private struct DMTranscript: View {
    let store: DMConversation
    let summary: DMSummary
    let now: Date
    let reading: Bool
    var parent: DMLetter?
    var reply: (@MainActor (DMLetter) -> Void)?
    @Environment(\.groupsNames) private var names
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opened = false
    @State private var anchor: String?
    @State private var atBottom = false

    private static let floor = "dm-floor"
    private var letters: [DMLetter] { parent?.replies ?? store.letters }
    private var unread: ChatUnread? { parent == nil ? store.unread : nil }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                rows
                    .onGeometryChange(for: Bool.self) { geometry in
                        guard let viewport = geometry.bounds(of: .scrollView) else { return false }
                        return geometry.frame(in: .scrollView).maxY <= viewport.height + GroupsStyle.Space.compact
                    } action: { atBottom = $0 }
            }
            .scrollPosition(id: $anchor, anchor: .top)
            .scrollDismissesKeyboard(.interactively)
            .modifier(ComposerScrollEdge())
            .accessibilityIdentifier(parent == nil ? "groups-dm-scroll" : "groups-dm-replies")
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height - geometry.safeAreaInsets.bottom
            } action: { _ in
                if !opened {
                    opened = true
                    guard parent == nil, !letters.isEmpty else { return }
                    if let unread {
                        proxy.scrollTo(unread.first.digits, anchor: UnitPoint(x: 0.5, y: 0.24))
                    } else {
                        proxy.scrollTo(Self.floor, anchor: .bottom)
                    }
                } else if atBottom {
                    proxy.scrollTo(Self.floor, anchor: .bottom)
                }
            }
            .onChange(of: letters.last?.key) { _, _ in
                guard opened, let last = letters.last else { return }
                if atBottom || last.message?.author.ship == store.me {
                    withAnimation(reduceMotion ? nil : GroupsStyle.Motion.smooth.animation(reduceMotion: false)) {
                        proxy.scrollTo(Self.floor, anchor: .bottom)
                    }
                }
            }
            .onChange(of: anchor) { old, next in
                guard old != nil, let next, parent == nil, store.hasOlder, !store.loading, store.error == nil,
                      letters.prefix(OlderPrefetch.rows).contains(where: { $0.key.digits == next }) else { return }
                Task { await store.older() }
            }
        }
        .background {
            if parent == nil { DMWatermark(summary: summary, me: store.me) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if store.me != nil {
                DMLetterComposer(store: store, parent: parent, title: summary.title(names: names, me: store.me))
            }
        }
        .refreshable { await store.refresh() }
        .task(id: readPoint) {
            if readPoint != nil { await store.markRead() }
        }
    }

    private struct ReadPoint: Equatable {
        let last: PostID
        let count: Int
    }

    private var readPoint: ReadPoint? {
        guard reading, scenePhase == .active, atBottom, summary.unread.count > 0,
              let last = letters.last else { return nil }
        return ReadPoint(last: last.key, count: summary.unread.count)
    }

    private var rows: some View {
        let entries = letters
        return LazyVStack(alignment: .leading, spacing: 0) {
            start
            ForEach(Array(entries.enumerated()), id: \.element.key.digits) { index, letter in
                DMLetterRow(
                    store: store, letter: letter, now: now,
                    previous: index > 0 ? entries[index - 1] : nil,
                    unread: letter.key == unread?.first ? unread : nil, reply: reply
                )
            }
            Color.clear.frame(height: GroupsStyle.Space.regular).id(Self.floor)
        }
        .scrollTargetLayout()
        .padding(.horizontal, GroupsStyle.Space.inset)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var start: some View {
        if let parent {
            DMLetterRow(store: store, letter: parent, now: now, original: true)
                .padding(.bottom, GroupsStyle.Space.regular)
            Divider()
        } else {
            DMHeading(summary: summary, me: store.me)
            if store.hasOlder {
                Button {
                    Task { await store.older() }
                } label: {
                    Text("Earlier messages")
                        .font(GroupsStyle.meta.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(store.loading)
                .accessibilityIdentifier("groups-dm-older")
            }
        }
    }
}

private struct DMHeading: View {
    let summary: DMSummary
    let me: Ship?
    @Environment(\.groupsNames) private var names

    var body: some View {
        let title = summary.title(names: names, me: me)
        VStack(spacing: GroupsStyle.Space.tight) {
            DMAvatar(summary: summary, me: me, size: 84)
                .shadow(color: .black.opacity(0.10), radius: 15, y: 5)
                .padding(.bottom, GroupsStyle.Space.compact)
            Text(title)
                .font(.title.bold())
                .foregroundStyle(Color.primary)
                .lineLimit(summary.club == nil ? nil : 3)
            switch summary.peer {
            case let .ship(ship):
                if title != ship.name {
                    Text(ship.name).font(GroupsStyle.meta.monospaced())
                }
                if !summary.sharedGroups.isEmpty {
                    Text("In \(summary.sharedGroups.prefix(2).formatted(.list(type: .and))) together")
                        .padding(.top, GroupsStyle.Space.tight)
                }
            case let .club(_, club):
                if !club.title.isEmpty {
                    Text(summary.members(excluding: me).prefix(4).map { names.name($0) }.joined(separator: ", "))
                }
                Text(membership(club))
            }
            if summary.status == .outgoingPending { Text("Invitation pending") }
        }
        .font(GroupsStyle.meta)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.vertical, GroupsStyle.Space.section)
        .padding(.horizontal, GroupsStyle.Space.inset)
        .overlay(alignment: .bottom) { Divider().padding(.horizontal, GroupsStyle.Space.section) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("groups-dm-hero")
    }

    private func membership(_ club: ClubMetadata) -> String {
        let count = club.team.count
        let joined = count == 1 ? "1 member" : "\(count.formatted()) members"
        let invited = club.hive.subtracting(club.team).count
        return invited > 0 ? "\(joined) · \(invited.formatted()) invited" : joined
    }
}

private struct DMWatermark: View {
    let summary: DMSummary
    let me: Ship?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if contrast == .standard && !reduceTransparency {
            GeometryReader { geometry in
                let side = min(300, geometry.size.width * 0.8)
                Color.primary
                    .frame(width: side, height: side)
                    .mask {
                        switch summary.id {
                        case let .ship(ship):
                            if !ShipSigil.symbols(for: ship).isEmpty {
                                ShipSigil(ship: ship, color: nil).colorInvert().luminanceToAlpha()
                            }
                        case .club:
                            DMAvatar(summary: summary, me: me, size: side).colorInvert().luminanceToAlpha()
                        }
                    }
                    .opacity(scheme == .dark ? 0.065 : 0.045)
                    .position(x: geometry.size.width - side * 0.28, y: side / 2 + 52)
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

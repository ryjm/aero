import SwiftUI

enum GroupsStyle {
    static let screenTitle = Font.largeTitle
    static let rowTitleUnread = Font.headline
    static let rowTitle = Font.body
    static let preview = Font.subheadline
    static let postBody = Font.body
    static let meta = Font.footnote
    static let stamp = Font.caption.monospacedDigit()
    static let avatarSize: CGFloat = 44
    static let chatAvatarSize: CGFloat = 32
    static let maximumAvatarSize: CGFloat = 72
    static let selection = Lantern.wash.opacity(0.16)
    static let highlight = Lantern.color.opacity(0.16)

    enum Space {
        static let hairline: CGFloat = 2
        static let tight: CGFloat = 4
        static let compact: CGFloat = 8
        static let regular: CGFloat = 12
        static let inset: CGFloat = 16
        static let section: CGFloat = 24
        static let screen: CGFloat = 32
    }

    enum Radius {
        static let badge: CGFloat = 6
        static let avatar: CGFloat = 10
        static let surface: CGFloat = 14
    }

    enum Motion {
        case snappy, smooth, gentle

        func animation(reduceMotion: Bool) -> Animation {
            if reduceMotion { return .easeInOut(duration: 0.2) }
            switch self {
            case .snappy: return .spring(duration: 0.25, bounce: 0)
            case .smooth: return .spring(duration: 0.35, bounce: 0.1)
            case .gentle: return .spring(duration: 0.5, bounce: 0)
            }
        }
    }

    enum Haptic {
        static let send = SensoryFeedback.impact(weight: .light)
        static let reaction = SensoryFeedback.selection
        static let failure = SensoryFeedback.error
        static let refresh = SensoryFeedback.impact(flexibility: .soft)
    }
}

struct GroupsAvatar: View {
    enum Subject {
        case group(GroupSummary)
        case author(Author)
        case placeholder
    }

    let subject: Subject
    @ScaledMetric(relativeTo: .body) var size = GroupsStyle.avatarSize
    @Environment(\.redactionReasons) private var redaction

    var body: some View {
        let side = min(size, GroupsStyle.maximumAvatarSize)
        let radius = min(side * 0.26, GroupsStyle.Radius.avatar)
        Group {
            if redaction.contains(.placeholder) {
                Rectangle().fill(.quaternary)
            } else {
                switch subject {
                case let .author(author):
                    ShipAvatar(author: author, size: side)
                case let .group(group):
                    switch group.meta.image {
                    case let .color(color):
                        let title = group.meta.title.isEmpty ? group.flag.name.value : group.meta.title
                        color.backgroundColor.overlay {
                            Text(title.prefix(1).uppercased())
                                .font(.system(size: side * 0.46, weight: .semibold))
                                .foregroundStyle(color.contrastingColor)
                        }
                    case let .url(url):
                        AvatarImage(url: url) {
                            GroupGlyph(seed: group.flag.wire, size: side, cornerRadius: radius)
                        }
                    case nil:
                        GroupGlyph(seed: group.flag.wire, size: side, cornerRadius: radius)
                    }
                case .placeholder:
                    GroupGlyph(seed: "groups", size: side, cornerRadius: radius)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: radius))
        .accessibilityHidden(true)
    }
}

struct GroupsCountBadge: View {
    enum Kind {
        case unread, mention
    }

    let kind: Kind
    private let unread: Unread

    init?(_ unread: Unread) {
        switch unread.tone {
        case .unlit: return nil
        case .quiet: kind = .unread
        case .notify: kind = .mention
        }
        self.unread = unread
    }

    var text: String { unread.count > 99 ? "99+" : unread.count.formatted() }

    var body: some View {
        Text(text)
            .font(GroupsStyle.stamp.weight(kind == .mention ? .semibold : .regular))
            .foregroundStyle(kind == .mention ? Color(.darkText) : Color.secondary)
            .padding(.horizontal, kind == .mention ? GroupsStyle.Space.compact : 0)
            .frame(minHeight: 20)
            .background {
                if kind == .mention { Capsule().fill(Lantern.color) }
            }
            .fixedSize()
            .accessibilityLabel(unread.spoken)
    }
}

struct GroupsSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(GroupsStyle.meta.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

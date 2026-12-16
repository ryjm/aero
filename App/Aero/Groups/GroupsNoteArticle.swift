import AeroKit
import SwiftUI

enum NoteType {
    static let title: Font = .title3.weight(.semibold)
    static let column: CGFloat = 640
}

enum NoteComments {
    static func label(_ count: Int) -> String {
        switch count {
        case 0: "No comments yet"
        case 1: "1 comment"
        default: "\(count.formatted()) comments"
        }
    }
}

struct NoteArticle: View {
    let title: String?
    let cover: URL?
    let message: Message
    let now: Date
    var reacting: PostReacting?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let cover {
                ImageBlock(src: cover, ratio: 16.0 / 9.0, alt: "")
                    .accessibilityHidden(true)
                    .padding(.bottom, 20)
            }
            Text(title ?? "Untitled note")
                .font(NoteType.title)
                .foregroundStyle(title == nil ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("groups-note-title")
            NoteByline(author: message.author, sent: message.sent)
                .padding(.top, 8)
            MessageBody(message: message, replies: nil, now: now, openReplies: nil, reacting: reacting)
                .padding(.top, 28)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groups-note")
    }
}

private struct NoteByline: View {
    let author: Author
    let sent: Date
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.groupsNames) private var names

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if !typeSize.isAccessibilitySize {
                GroupGlyph(seed: author.ship.name, size: 24)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    name
                    date
                }
                VStack(alignment: .leading, spacing: 2) {
                    name
                    date
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("by \(names.name(author)), \(sent.formatted(date: .long, time: .omitted))")
    }

    private var name: some View {
        Text(names.name(author))
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private var date: some View {
        Text(sent.formatted(date: .abbreviated, time: .omitted))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

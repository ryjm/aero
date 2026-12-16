import AeroKit
import SwiftUI

struct StagedQuote: Hashable, Sendable {
    let cite: Cite
    let author: Author
    let content: [Verse]

    init(cite: Cite, author: Ship, text: String) {
        self.cite = cite
        self.author = Author(ship: author)
        content = [.inline([.text(text)])]
    }

    init(nest: ChannelNest, message: Message) {
        cite = .post(nest: nest, post: message.id, reply: nil)
        author = message.author
        content = message.content
    }

    struct Summary {
        let author: String
        let snippet: String

        var label: String { "Quoting \(author): \(snippet)" }
    }

    func summary(names: GroupsNames) -> Summary {
        Summary(author: names.name(author), snippet: Story.plain(content, names: names))
    }
}

enum ComposerRules {
    static func showsSend(text: String, me: Ship?, sending: Bool) -> Bool {
        guard me != nil, !sending else { return false }
        return GroupsWrites.story(from: text) != nil
    }

    static func lineCap(_ size: DynamicTypeSize) -> Int {
        size.isAccessibilitySize ? 3 : 5
    }
}

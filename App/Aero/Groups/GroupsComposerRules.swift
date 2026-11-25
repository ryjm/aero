import AeroKit
import SwiftUI

struct StagedQuote: Hashable, Sendable {
    let cite: Cite
    let author: Ship
    let snippet: String

    init(cite: Cite, author: Ship, text: String) {
        self.cite = cite
        self.author = author
        snippet = Self.snippet(text)
    }

    init(nest: ChannelNest, message: Message) {
        self.init(cite: .post(nest: nest, post: message.id, reply: nil), author: message.author.ship, text: Story.plain(message.content))
    }

    static func snippet(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    var label: String { "Quoting \(author.name): \(snippet)" }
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

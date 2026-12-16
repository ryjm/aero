import AeroKit
import Foundation
import SwiftUI
import Testing
@testable import Aero

@Test func groupsNamesUseAnExplicitNicknameThenTheContactThenTheShip() throws {
    let ship = try #require(Ship("~zod"))
    let missing = try #require(Ship("~nec"))
    let contact = Author(ship: ship)
    let bot = Author(ship: ship, nickname: "Lamplighter", bot: true)
    let names = GroupsNames(contacts: [ship: ContactProfile(nickname: "Robin")])
    let ships = GroupsNames(showNicknames: false, contacts: names.contacts)
    #expect(names.name(bot) == "Lamplighter")
    #expect(names.name(contact) == "Robin")
    #expect(names.name(missing) == "~nec")
    #expect(names.name(missing, nickname: "") == "~nec")
    #expect(ships.name(bot) == "~zod")
    #expect(ships.name(contact) == "~zod")
    #expect(ships.name(ship, nickname: "Robin") == "~zod")
}

@MainActor
@Test func changingNamesUpdatesMentionsSpeechAndExistingQuotesWithoutChangingLiteralText() throws {
    let ship = try #require(Ship("~zod"))
    let peer = try #require(Ship("~nec"))
    let nest = try #require(ChannelNest("chat/~zod/workshop"))
    let inline: [Inline] = [.bold([.mention(peer)]), .text(" wrote ~nec")]
    let message = Message(
        id: try #require(PostID("10")), author: Author(ship: ship), sent: Date(timeIntervalSince1970: 1_795_545_600),
        content: [.inline(inline)], reactions: []
    )
    let staged = StagedQuote(nest: nest, message: message)
    let quoted = QuotedPost(author: message.author, sent: message.sent, content: message.content, channel: nil)
    for (show, author, mention) in [(true, "Robin", "Sam"), (false, "~zod", "~nec")] {
        let names = GroupsNames(showNicknames: show, contacts: [ship: ContactProfile(nickname: "Robin"), peer: ContactProfile(nickname: "Sam")])
        let text = "\(mention) wrote ~nec"
        let attributed = RichInline.attributed(inline, reader: peer, names: names)
        #expect(String(attributed.characters) == text)
        let highlighted = try #require(attributed.runs.first { $0.backgroundColor != nil })
        #expect(String(attributed[highlighted.range].characters) == mention)
        #expect(Story.firstParagraph(message.content, names: names) == text)
        let spoken = PostSpeech.label(message, replies: nil, now: message.sent, names: names)
        #expect(spoken.hasPrefix("\(author), "))
        #expect(spoken.hasSuffix(text))
        #expect(staged.summary(names: names).label == "Quoting \(author): \(text)")
        #expect(QuoteSpeech.label(.loaded(quoted), names: names) == "Quote from \(author): \(text)")
    }
}

@Test func contactNicknamesPreferNonblankOverridesAndKeepValidPeers() throws {
    let raw = #"""
    {
      "~zod": [{"nickname":{"type":"text","value":"Peer"}}, {"nickname":{"type":"text","value":"  Friend\u2060"}}],
      "~nec": [{"nickname":{"type":"text","value":"Pat"}}, {"nickname":{"type":"text","value":"\u200B "}}],
      "~bud": [null, {"nickname":{"type":"text","value":"Sam"}}],
      "~wes": [{"nickname":{"type":"text","value":" Lee "}}, null],
      "~sev": [{"nickname":{"type":"text","value":"\n "}}, {}],
      "~per": [{"nickname":{"type":"look","value":"image"}}, null],
      "~sut": [{"nickname":{"type":"text","value":42}}, null],
      "~let": [{"nickname":{"type":"text","value":"Incomplete"}}],
      "~ful": null,
      "~invalid": [null, {"nickname":{"type":"text","value":"Not a ship"}}]
    }
    """#
    let book = try JSONValue.parse(Data(raw.utf8))
    let expected = [
        try #require(Ship("~zod")): "Friend",
        try #require(Ship("~nec")): "Pat",
        try #require(Ship("~bud")): "Sam",
        try #require(Ship("~wes")): "Lee",
    ]
    #expect(GroupsContactsWire.profiles(book).compactMapValues(\.nickname) == expected)
    #expect(GroupsContactsWire.profiles(.array([])).isEmpty)
}

@Test func contactImagesAndTintsDoNotRequireNicknames() throws {
    let raw = #"""
    {
      "~zod": {"contact":{"avatar":{"type":"look","value":"https://example.com/a.png"},"color":{"type":"tint","value":"a.12bc"}},"mod":{"avatar":{"type":"look","value":"file:///invalid"}}},
      "~nec": [{"avatar":{"type":"look","value":"https://example.com/b.png"}},{"avatar":{"type":"look","value":"https://example.com/c.png"}}],
      "~bud": [null,{"color":{"type":"tint","value":"0"}}],
      "~wes": [{"avatar":{"type":"text","value":"https://example.com/d.png"},"color":{"type":"tint","value":"not hex"}},null]
    }
    """#
    let profiles = GroupsContactsWire.profiles(try JSONValue.parse(Data(raw.utf8)))
    let zod = try #require(Ship("~zod"))
    let nec = try #require(Ship("~nec"))
    let bud = try #require(Ship("~bud"))
    let wes = try #require(Ship("~wes"))
    #expect(profiles[zod]?.avatar == URL(string: "https://example.com/a.png"))
    #expect(profiles[zod]?.color == DocketColor("0x0a.12bc"))
    #expect(profiles[nec]?.avatar == URL(string: "https://example.com/c.png"))
    #expect(profiles[bud]?.color == DocketColor("0x00.0000"))
    #expect(profiles[wes] == nil)
}

#if DEBUG
@Test func groupsClientFallsBackToTheContactBookWhenTheDirectoryIsUnavailable() async throws {
    let author = try #require(Ship("~sampel-palnet"))
    let profiles = await GroupsClient(GroupsStageAccess(scene: .thread)).contacts()
    #expect(profiles == [author: ContactProfile(nickname: "Robin")])
    let unavailable = await GroupsClient(GroupsStageAccess(scene: .live)).contacts()
    #expect(unavailable.isEmpty)
}
#endif

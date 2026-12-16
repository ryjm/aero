import AeroKit
import Foundation
import SwiftUI
import Testing
@testable import Aero

private func composerShip(_ raw: String) throws -> Ship {
    try #require(Ship(raw))
}

@Test func sendShowsOnlyForRealTextFromASignedInShipThatIsNotAlreadySending() throws {
    let me = try composerShip("~sampel-palnet")
    #expect(ComposerRules.showsSend(text: "hello", me: me, sending: false))
    #expect(!ComposerRules.showsSend(text: "", me: me, sending: false))
    #expect(!ComposerRules.showsSend(text: " \n\t ", me: me, sending: false))
    #expect(!ComposerRules.showsSend(text: "hello", me: nil, sending: false))
    #expect(!ComposerRules.showsSend(text: "hello", me: me, sending: true))
}

@Test func aQuoteChipReadsAsAuthorAndOneTrimmedLine() throws {
    let author = try composerShip("~palfun-foslup")
    let quote = StagedQuote(cite: .other(""), author: author, text: "  today:\n\nthe thread   view\tfor the Duo.  \n")
    let summary = quote.summary(names: GroupsNames())
    #expect(summary.snippet == "today: the thread view for the Duo.")
    #expect(summary.label == "Quoting ~palfun-foslup: today: the thread view for the Duo.")
}

@Test func aLongQuoteKeepsItsWholeTextForTheViewToTruncate() throws {
    let author = try composerShip("~palfun-foslup")
    let long = String(repeating: "lantern ", count: 60)
    let quote = StagedQuote(cite: .other(""), author: author, text: long)
    #expect(quote.summary(names: GroupsNames()).snippet == String(long.dropLast()))
}

@Test func theComposerGrowsFewerLinesAtAccessibilitySizes() {
    #expect(ComposerRules.lineCap(.large) == 5)
    #expect(ComposerRules.lineCap(.xxxLarge) == 5)
    #expect(ComposerRules.lineCap(.accessibility1) == 3)
    #expect(ComposerRules.lineCap(.accessibility5) == 3)
}

@MainActor
@Test func aStagedQuoteBelongsToOnePlaceAndClears() throws {
    let nest = try #require(ChannelNest("chat/~dister-littel-wolfur/workshop"))
    let other = try #require(ChannelNest("chat/~dister-littel-wolfur/porch"))
    let author = try composerShip("~palfun-foslup")
    let post = try #require(PostID("170141184507000000000000000000000000"))
    let threads = GroupsThreads(client: GroupsClient(GroupsStageAccess(scene: .empty)), me: author)
    let quote = StagedQuote(cite: .post(nest: nest, post: post, reply: nil), author: author, text: "hi")
    threads.stageQuote(quote, for: .channel(nest))
    #expect(threads.quote(.channel(nest)) == quote)
    #expect(threads.quote(.channel(other)) == nil)
    threads.stageQuote(nil, for: .channel(nest))
    #expect(threads.quote(.channel(nest)) == nil)
}

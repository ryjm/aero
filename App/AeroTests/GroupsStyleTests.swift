import Testing
@testable import Aero

@MainActor
@Test func anEmptyCountNeverShowsABadge() {
    #expect(GroupsCountBadge(.zero) == nil)
    #expect(GroupsCountBadge(Unread(count: 0, notify: true)) == nil)
    #expect(GroupsCountBadge(Unread(count: -1, notify: true)) == nil)
}

@MainActor
@Test func countsDistinguishQuietUnreadsFromMentions() throws {
    let quiet = try #require(GroupsCountBadge(Unread(count: 1, notify: false)))
    let mention = try #require(GroupsCountBadge(Unread(count: 99, notify: true)))
    #expect(quiet.kind == .unread)
    #expect(quiet.text == "1")
    #expect(mention.kind == .mention)
    #expect(mention.text == "99")
    for notify in [true, false] {
        #expect(GroupsCountBadge(Unread(count: 100, notify: notify))?.text == "99+")
    }
}

@MainActor
@Test func loadingAnnouncesTheRequestedContentWithoutOfferingRetry() {
    #expect(GroupsStateView.loading(.groups).title == "Loading groups")
    #expect(GroupsStateView.loading(.posts).title == "Loading posts")
    let replies = GroupsStateView.loading(.replies, inline: true)
    #expect(replies.title == "Loading replies")
    #expect(replies.action == nil)
}

@MainActor
@Test func emptyGroupsOfferWebAccessOnlyWhenProvided() {
    let empty = GroupsStateView.empty(
        title: "No groups yet",
        message: "Groups and messages you join will show up here.",
        action: .init(title: "Open Groups on web", perform: {})
    )
    #expect(empty.title == "No groups yet")
    #expect(empty.message == "Groups and messages you join will show up here.")
    #expect(empty.action?.title == "Open Groups on web")
    #expect(GroupsStateView.empty(title: "No replies yet").action == nil)
}

@MainActor
@Test func failedLoadsExplainTheProblemAndRetryOnRequest() async throws {
    var retries = 0
    let failure = GroupsStateView.failed(.replies) { retries += 1 }
    #expect(failure.title == "Couldn't load replies")
    #expect(failure.message == "Your ship didn't answer.\nCheck the connection and try again.")
    let action = try #require(failure.action)
    #expect(action.title == "Retry")
    #expect(retries == 0)
    await action.perform()
    #expect(retries == 1)
}

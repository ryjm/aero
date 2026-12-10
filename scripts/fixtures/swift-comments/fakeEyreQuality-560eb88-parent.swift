@Test func fakeLiveChannelRejectsAnotherAuthenticatedIdentity() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let owner = try await fakeCookie(fake)
    let other = try await fakeCookie(fake, identity: "other-owner")
    let uid = UUID().uuidString
    try fakePut(fake, owner, uid, "[]")
    let getStatus = try fakeStatus(fake, other, "GET", uid)
    let deleteStatus = try fakeStatus(fake, other, "PUT", uid, body: #"[{"action":"delete","id":1}]"#)
    #expect(getStatus == 403)
    #expect(deleteStatus == 403)
    #expect(fake.channelLive(uid))
    let owned = try FakeWireSocket(fake.url)
    defer { owned.disconnect() }
    try owned.request("GET", path: "/~/channel/\(uid)", cookie: owner)
    #expect(try owned.status() == 200)
    // Both credentials are valid; ownership, not failed authentication, rejects the requests.
    let otherUID = UUID().uuidString
    try fakePut(fake, other, otherUID, "[]")
    let reverseStatus = try fakeStatus(fake, owner, "GET", otherUID)
    #expect(reverseStatus == 403)
}

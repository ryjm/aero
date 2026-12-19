import AeroKit
import Testing
@testable import Aero

@Test func newMessageAcceptsCanonicalAddressesWithOrWithoutTheSig() throws {
    let me = try #require(Ship("~zod"))
    let robin = try #require(Ship("~sampel-palnet"))
    var recipients = NewMessageRecipients(me: me)
    #expect(recipients.targets(matching: []) == nil)
    for text in ["sampel-palnet", "~sampel-palnet", " \n SAMPEL-PALNET "] {
        recipients.query = text
        let matches = recipients.matches([], names: GroupsNames())
        #expect(matches == [robin])
        #expect(recipients.targets(matching: matches) == [robin])
    }
    for text in ["", " ", "~~zod", "sampel-palnet-", "sampel-palnet ~nec", "not-a-ship"] {
        recipients.query = text
        #expect(recipients.targets(matching: []) == nil)
    }
}

@Test func newMessageKeepsOrderedTokensAndBlocksIncompleteAddresses() throws {
    let me = try #require(Ship("~zod"))
    let robin = try #require(Ship("~sampel-palnet"))
    let hester = try #require(Ship("~hastuc-dibtux"))
    var recipients = NewMessageRecipients(me: me)
    recipients.toggle(robin)
    recipients.query = "hastuc-"
    #expect(recipients.targets(matching: [hester]) == nil)
    recipients.commit(matching: [hester])
    #expect(recipients.selected == [robin])
    #expect(recipients.query == "hastuc-")
    recipients.query = "hastuc-dibtux"
    #expect(recipients.targets(matching: [hester]) == [robin, hester])
    recipients.commit(matching: [hester])
    recipients.query = "~sampel-palnet"
    recipients.commit(matching: [robin])
    #expect(recipients.query.isEmpty)
    #expect(recipients.selected == [robin, hester])
    recipients.toggle(robin)
    #expect(recipients.targets(matching: []) == [hester])
    recipients.remove(hester)
    #expect(recipients.targets(matching: []) == nil)
}

@Test func newMessageSearchesDisplayedNamesAndShipsAndRequiresAMatchChoiceForAmbiguousText() throws {
    let me = try #require(Ship("~zod"))
    let robin = try #require(Ship("~sampel-palnet"))
    let dylan = try #require(Ship("~hastuc-dibtux"))
    let dyl = try #require(Ship("~dyl"))
    var names = GroupsNames(contacts: [
        me: ContactProfile(nickname: "Me"),
        robin: ContactProfile(nickname: "Robin"),
        dylan: ContactProfile(nickname: "Dylan")
    ])
    var recipients = NewMessageRecipients(me: me)
    let contacts = NewMessageRecipients.contacts(names, excluding: me)
    #expect(contacts == [dylan, robin])
    recipients.query = "roB"
    #expect(recipients.matches(contacts, names: names) == [robin])
    names.showNicknames = false
    #expect(recipients.matches(contacts, names: names).isEmpty)
    recipients.query = "paln"
    #expect(recipients.matches(contacts, names: names) == [robin])
    names.showNicknames = true
    recipients.query = "dyl"
    let ambiguous = recipients.matches(contacts, names: names)
    #expect(ambiguous == [dyl, dylan])
    #expect(recipients.targets(matching: ambiguous) == nil)
    recipients.query = "~dyl"
    #expect(recipients.targets(matching: recipients.matches(contacts, names: names)) == [dyl])
}

@Test func newMessageNeverInvitesTheCreatorIntoTheClub() throws {
    let me = try #require(Ship("~zod"))
    let peer = try #require(Ship("~dyl"))
    var recipients = NewMessageRecipients(me: me)
    recipients.query = me.name
    #expect(recipients.targets(matching: [me]) == [me])
    recipients.commit(matching: [me])
    recipients.toggle(peer)
    #expect(recipients.selected == [me])
    recipients.remove(me)
    recipients.toggle(peer)
    recipients.query = me.name
    #expect(recipients.targets(matching: [me]) == nil)
    #expect(!recipients.canChoose(me))
}

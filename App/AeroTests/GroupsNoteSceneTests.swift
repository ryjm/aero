import AeroKit
import Foundation
import Testing
@testable import Aero

@Test func aNotebookAddsNewNoteWithoutPassingThreeTrailingIcons() {
    #expect(GroupsToolbar(.channel, hosted: false, writesNotes: true).visible == [.back, .newNote, .nextUnread, .openWeb])
    #expect(GroupsToolbar(.channel, hosted: false, writesNotes: false).visible == [.back, .nextUnread, .openWeb])
    #expect(GroupsToolbar(.channel, hosted: true, writesNotes: true).visible == [.back, .appSwitcher, .nextUnread, .shellMenu])
    for place in GroupsPlace.allCases {
        for hosted in [true, false] {
            for writes in [true, false] {
                let toolbar = GroupsToolbar(place, hosted: hosted, groupCount: 2, channelCount: 2, writesNotes: writes)
                #expect(toolbar.visible.filter { $0 != .back }.count <= 3)
            }
        }
    }
}

@Test @MainActor func onlyASignedInNotebookThresholdOffersANewNote() {
    #expect(ChannelThreshold.offersNewNote(.diary, signedIn: true))
    #expect(!ChannelThreshold.offersNewNote(.diary, signedIn: false))
    for kind in [ChannelKind.chat, .heap] {
        for signedIn in [true, false] {
            #expect(!ChannelThreshold.offersNewNote(kind, signedIn: signedIn))
        }
    }
}

#if DEBUG
@Test func theNoteScenesLaunchByName() {
    #expect(GroupsScene(rawValue: "notebook") == .notebook)
    #expect(GroupsScene(rawValue: "note") == .note)
    #expect(GroupsScene(rawValue: "note-compose") == .noteCompose)
    #expect(GroupsScene(rawValue: "note-preview") == .notePreview)
    #expect(GroupsScene(rawValue: "note-failed") == .noteFailed)
}

@MainActor
@Test func theNotebookSceneShowsACoverNewNotesAndUnreadComments() async throws {
    let client = GroupsClient(GroupsStageAccess(scene: .notebook))
    let state = GroupsState(client: client)
    let threads = GroupsThreads(client: client, me: GroupsStage.ship)
    await state.load()
    let selection = GroupsStage.selection(.notebook)
    let nest = try #require(selection.channel)
    let flag = try #require(selection.group)
    #expect(nest.kind == .diary)
    await threads.load(nest)
    await state.enter(nest, group: flag)
    let posts = try #require(threads.channel(nest)?.value?.posts)
    #expect(posts.count >= 4)
    #expect(posts.contains { $0.cover != nil })
    let visit = try #require(state.visit)
    let marks = posts.map { visit.mark($0.id) }
    #expect(marks.filter { $0 == .new }.count == 1)
    #expect(marks.contains(.comments(2)))
    #expect(marks.contains(NoteMark.none))
}

@MainActor
@Test func theNoteSceneOpensANoteWithComments() async throws {
    let selection = GroupsStage.selection(.note)
    let nest = try #require(selection.channel)
    let id = try #require(selection.thread)
    #expect(nest.kind == .diary)
    let threads = GroupsThreads(client: GroupsClient(GroupsStageAccess(scene: .note)), me: GroupsStage.ship)
    await threads.loadReplies(nest: nest, id: id)
    let post = try #require(threads.thread(nest: nest, id: id)?.value)
    #expect(post.title != nil)
    #expect(!post.thread.isEmpty)
}

@MainActor
@Test func theEditorScenesSeedTheirDraftModeAndPhase() throws {
    let scenes: [(GroupsScene, NoteMode, NotePhase)] = [
        (.noteCompose, .write, .editing),
        (.notePreview, .preview, .editing),
        (.noteFailed, .write, .failed),
    ]
    for (scene, mode, phase) in scenes {
        let desk = GroupsNoteDesk(client: GroupsClient(GroupsStageAccess(scene: scene)), me: GroupsStage.ship, landed: { _ in })
        GroupsStage.seedNotes(scene)(desk)
        let sheet = try #require(desk.presented)
        #expect(sheet.nest == GroupsStage.selection(scene).channel)
        #expect(sheet.mode == mode)
        #expect(desk.phase(sheet.nest) == phase)
        let draft = desk.draft(sheet.nest)
        #expect(draft.issue == nil)
        #expect(NoteDraft.coverURL(draft.cover) != nil)
    }
}

@MainActor
@Test func theFailedSceneFailsAgainOnRetry() async throws {
    let desk = GroupsNoteDesk(client: GroupsClient(GroupsStageAccess(scene: .noteFailed)), me: GroupsStage.ship, landed: { _ in })
    GroupsStage.seedNotes(.noteFailed)(desk)
    let nest = try #require(desk.presented?.nest)
    await desk.post(nest)
    #expect(desk.phase(nest) == .failed)
    #expect(desk.presented?.nest == nest)
}
#endif

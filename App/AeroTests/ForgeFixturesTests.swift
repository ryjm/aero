import Foundation
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

@Test(.timeLimit(.minutes(1)))
func forgeFixtureRepositoriesDecode() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repos))
    let repositories = try await client.repositories()
    #expect(repositories.map { $0.name.value } == ["aero", "scratch", "seer"])
    let aero = try #require(repositories.first)
    #expect(aero.branches.count == 3)
    #expect(aero.tags.count == 2)
    #expect(aero.pulls.count == 1)
    #expect(aero.issues.count == 1)
    #expect(aero.releases.count == 1)
    #expect(aero.headCommit?.hex == String(repeating: "a1", count: 20))
    if case let .bound(desk, branch, lastClay, lastGit) = aero.binding {
        #expect(desk == (try Term("aero")))
        #expect(branch == aero.head)
        #expect(lastClay == ClayRevision(1234))
        #expect(lastGit == aero.headCommit)
    } else {
        Issue.record("aero must be bound to a desk")
    }
    let scratch = repositories[1]
    #expect(scratch.refs.isEmpty)
    #expect(scratch.headCommit == nil)
    #expect(scratch.visibility == .public)
    let seer = repositories[2]
    #expect(seer.visibility == .private)
    #expect(seer.binding == .unbound)
    #expect(seer.branches.count == 1)
    #expect(try await client.repository(aero.name) == aero)
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureListingsDecode() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repo))
    let aero = try #require(RepositoryName("aero"))
    let seer = try #require(RepositoryName("seer"))
    let main = try #require(RefName.branch("main"))
    let aeroListing = try await client.files(aero, at: .ref(main))
    #expect(aeroListing.files.count == 16)
    #expect(aeroListing.commit.hex == String(repeating: "a1", count: 20))
    #expect(aeroListing.files.contains { $0.path.segments == ["docs", "Read Me.md"] })
    #expect(aeroListing.files.contains { $0.path.segments == ["assets", "café.png"] })
    #expect(aeroListing.files.filter { $0.lastCommit == nil }.count == 2)
    let seerListing = try await client.files(seer, at: .ref(main))
    #expect(seerListing.files.count == 6)
    #expect(seerListing.files.allSatisfy { $0.lastCommit?.subject == "Grade cards in place" })
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureFilesDecode() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .file))
    let aero = try #require(RepositoryName("aero"))
    let main = try #require(RefName.branch("main"))
    let swift = try await client.file(aero, try #require(FilePath("Sources/App/Main.swift")), at: .git(.ref(main)))
    #expect(swift.blob == .text(ForgeFixtures.mainSwiftText))
    #expect(ForgeFixtures.mainSwiftText.split(separator: "\n", omittingEmptySubsequences: false).dropLast().count == 60)
    let png = try await client.file(aero, try #require(FilePath("assets/café.png")), at: .git(.ref(main)))
    #expect(png.blob == .binary(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])))
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureScenesAnswerEmptyFailedAndUnknownRoutes() async throws {
    #expect(try await UrgitClient(ForgeStageAccess(scene: .empty)).repositories().isEmpty)
    await #expect(throws: UrgitError.unexpectedStatus(500)) {
        try await UrgitClient(ForgeStageAccess(scene: .failed)).repositories()
    }
    let aero = try #require(RepositoryName("aero"))
    await #expect(throws: UrgitError.rejected(status: 404, message: "not found")) {
        try await UrgitClient(ForgeStageAccess(scene: .repos)).deskSync(aero)
    }
    let delayed = ForgeStageAccess(scene: .repos, delay: .milliseconds(20))
    let started = ContinuousClock().now
    _ = try await UrgitClient(delayed).repositories()
    #expect(ContinuousClock().now - started >= .milliseconds(20))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeStagePresetsEachScene() async throws {
    let aero = try #require(RepositoryName("aero"))
    let repos = await ForgeStage.initialState(.repos)
    #expect(repos == ForgeScreenState())
    #expect(await ForgeStage.initialState(.empty) == ForgeScreenState())
    #expect(await ForgeStage.initialState(.failed) == ForgeScreenState())

    let repo = await ForgeStage.initialState(.repo)
    #expect(repo.path.top == .repo(aero))
    #expect(repo.repo?.repository.name == aero)
    #expect(repo.repo?.tree == .loading)
    #expect(repo.file == nil)

    let file = await ForgeStage.initialState(.file)
    #expect(file.path.top == .file(aero, try #require(FilePath("Sources/App/Main.swift"))))
    #expect(file.path.directory == ["Sources", "App"])
    #expect(file.file?.body == .loading)

    let binary = await ForgeStage.initialState(.binary)
    #expect(binary.path.top == .file(aero, try #require(FilePath("assets/café.png"))))
    #expect(binary.path.directory == ["assets"])

    let large = await ForgeStage.initialState(.tooLarge)
    #expect(large.file?.body == .loaded(.tooLarge(byteCount: 1_310_720)))
    let unsent = await ForgeStage.initialState(.notLoaded)
    #expect(unsent.file?.body == .loaded(.notLoaded))
    #expect(unsent.path.directory == ["docs", "design"])
}

#if DEBUG
import AeroKit
import SwiftUI
import UrgitKit

@MainActor
struct ForgeStage: View {
    let scene: ForgeScene
    @State private var chrome = AppChrome()
    @State private var initial: ForgeScreenState?

    static let now = Date(timeIntervalSince1970: 1_793_059_385)

    var body: some View {
        NavigationStack {
            if let initial, let ship = Ship("~zod"), let site = URL(string: "http://localhost") {
                ForgeScreen(
                    access: ForgeStageAccess(scene: scene, delay: .milliseconds(150)),
                    ship: ship,
                    openWeb: {},
                    initial: initial,
                    now: { Self.now }
                )
                .modifier(IslandChrome(chrome: chrome, actions: actions(site: site)))
            } else {
                Color.clear.task { initial = await Self.initialState(scene) }
            }
        }
    }

    static func initialState(_ scene: ForgeScene) async -> ForgeScreenState {
        var state = ForgeScreenState()
        switch scene {
        case .repos, .empty, .failed:
            return state
        case .repo, .file, .binary, .tooLarge, .notLoaded:
            break
        }
        let client = UrgitClient(ForgeStageAccess(scene: scene))
        guard let name = RepositoryName("aero"), let repository = try? await client.repository(name) else { return state }
        let revision = GitRevision.ref(repository.head)
        state.repo = RepoState(repository: repository, revision: revision)
        state.path.push(.repo(name))
        func open(_ folder: [String], _ slashed: String, body: Loadable<FileDisplay>) {
            guard let path = FilePath(slashed) else { return }
            for segment in folder { state.path.enter(segment) }
            state.file = FileState(path: path, revision: revision, body: body)
            state.path.push(.file(name, path))
        }
        switch scene {
        case .file:
            open(["Sources", "App"], "Sources/App/Main.swift", body: .loading)
        case .binary:
            open(["assets"], "assets/café.png", body: .loading)
        case .tooLarge:
            open(["assets"], "assets/Icon.png", body: .loaded(.tooLarge(byteCount: 1_310_720)))
        case .notLoaded:
            open(["docs", "design"], "docs/design/0001-shell.md", body: .loaded(.notLoaded))
        case .repos, .repo, .empty, .failed:
            break
        }
        return state
    }

    private var charge: Charge? {
        guard let desk = try? Term("urgit") else { return nil }
        return Charge(desk: desk, json: .object([
            "title": .string("Forge"), "color": .string("0x1f.5a.64"),
            "href": .object(["site": .string("/apps/urgit")]), "chad": .object(["site": .null])
        ]))
    }

    private func actions(site: URL) -> IslandActions {
        let charge = charge
        return IslandActions(charge: charge, ship: site, charges: charge.map { [$0] } ?? [], kind: .native,
                             apps: {}, openWeb: nil, reload: nil, switchTo: { _ in })
    }
}

#Preview("Repos") { ForgeStage(scene: .repos) }
#Preview("Repo") { ForgeStage(scene: .repo) }
#Preview("File") { ForgeStage(scene: .file) }
#Preview("Failed") { ForgeStage(scene: .failed) }
#endif

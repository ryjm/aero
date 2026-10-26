#if DEBUG
import AeroKit
import Foundation

enum ForgeScene: String, CaseIterable, Sendable {
    case repos
    case repo
    case file
    case binary
    case empty
    case failed
    case tooLarge = "too-large"
    case notLoaded = "not-loaded"
}

struct ForgeStageAccess: ShipAccess {
    let scene: ForgeScene
    var delay: Duration = .zero

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        guard request == .get else { return Self.notFound }
        switch route.target {
        case "/apps/urgit/api/repositories":
            switch scene {
            case .empty:
                return Self.json(ForgeFixtures.noRepositories)
            case .failed:
                return ShipResponse(status: 500, contentType: "text/html", body: Data(ForgeFixtures.eyreCrash.utf8))
            case .repos, .repo, .file, .binary, .tooLarge, .notLoaded:
                return Self.json(ForgeFixtures.repositories)
            }
        case "/apps/urgit/api/repository/aero":
            return Self.json(ForgeFixtures.aero)
        case "/apps/urgit/api/repository/aero/files?ref=refs%2Fheads%2Fmain":
            return Self.json(ForgeFixtures.aeroFiles)
        case "/apps/urgit/api/repository/seer/files?ref=refs%2Fheads%2Fmain":
            return Self.json(ForgeFixtures.seerFiles)
        case "/apps/urgit/api/repository/aero/file/Sources/App/Main.swift?ref=refs%2Fheads%2Fmain":
            return Self.json(ForgeFixtures.mainSwift)
        case "/apps/urgit/api/repository/aero/file/assets/caf%C3%A9.png?ref=refs%2Fheads%2Fmain":
            return Self.json(ForgeFixtures.cafePNG)
        default:
            return Self.notFound
        }
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws { throw AeroError.closed }

    private static let notFound = ShipResponse(status: 404, contentType: "application/json", body: Data(#"{"error":"not found"}"#.utf8))

    private static func json(_ text: String) -> ShipResponse {
        ShipResponse(status: 200, contentType: "application/json", body: Data(text.utf8))
    }
}

enum ForgeFixtures {
    static let noRepositories = #"{"repositories":[]}"#

    static let repositories = "{\"repositories\":[\(aero),\(scratch),\(seer)]}"

    static let aero = #"""
    {
      "name": "aero",
      "owner": "~zod",
      "description": "Native Urbit client for iPhone",
      "publicRead": true,
      "head": "refs/heads/main",
      "refs": [
        {"name": "refs/heads/docs", "oid": "d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4", "targetOid": "d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4", "clayRevision": 0},
        {"name": "refs/heads/feat/x", "oid": "b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2", "targetOid": "b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2", "clayRevision": 0},
        {"name": "refs/heads/main", "oid": "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1", "targetOid": "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1", "clayRevision": 1234},
        {"name": "refs/tags/v0.9.0", "oid": "e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5", "targetOid": "e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5", "clayRevision": 0},
        {"name": "refs/tags/v1.0.0", "oid": "c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3", "targetOid": "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1", "clayRevision": 1234}
      ],
      "protectedRefs": ["refs/heads/main"],
      "fileCount": 16,
      "commitCount": 412,
      "commitCountExact": true,
      "branchCount": 3,
      "tagCount": 2,
      "writeTokenSet": true,
      "writers": ["~zod", "~nec"],
      "readers": [],
      "pullRequests": [
        {
          "number": 3,
          "sourceShip": "~nec",
          "sourceRepository": "aero-fork",
          "sourceRef": "refs/heads/feat/x",
          "targetRef": "refs/heads/main",
          "title": "Add route",
          "state": "open",
          "head": "b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2",
          "base": "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1",
          "commentCount": 2
        }
      ],
      "nativeIssues": [
        {
          "number": 1,
          "author": "~bud",
          "title": "Crash on launch",
          "state": "open",
          "labels": ["bug"],
          "assignees": ["~zod"],
          "created": "~2026.10.20..09.05.00",
          "updated": "~2026.10.21..18.30.12",
          "commentCount": 4
        }
      ],
      "releases": [
        {"tag": "v1.0.0", "title": "First release", "author": "~zod", "created": "~2026.10.1"}
      ],
      "binding": {
        "bound": true,
        "desk": "aero",
        "branch": "refs/heads/main",
        "lastClay": "1.234",
        "lastGit": "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1"
      },
      "peerOrigin": null,
      "githubOrigin": null
    }
    """#

    static let seer = #"""
    {
      "name": "seer",
      "owner": "~zod",
      "description": "Spaced repetition on your ship",
      "publicRead": false,
      "head": "refs/heads/main",
      "refs": [
        {"name": "refs/heads/main", "oid": "7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a", "targetOid": "7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a", "clayRevision": 0}
      ],
      "protectedRefs": [],
      "fileCount": 6,
      "commitCount": 58,
      "commitCountExact": true,
      "branchCount": 1,
      "tagCount": 0,
      "writeTokenSet": false,
      "writers": ["~zod"],
      "readers": ["~nec"],
      "pullRequests": [],
      "nativeIssues": [],
      "releases": [],
      "binding": {"bound": false},
      "peerOrigin": null,
      "githubOrigin": null
    }
    """#

    static let scratch = #"""
    {
      "name": "scratch",
      "owner": "~zod",
      "description": "",
      "publicRead": true,
      "head": "refs/heads/main",
      "refs": [],
      "protectedRefs": [],
      "fileCount": 0,
      "commitCount": 0,
      "commitCountExact": true,
      "branchCount": 0,
      "tagCount": 0,
      "writeTokenSet": false,
      "writers": ["~zod"],
      "readers": [],
      "pullRequests": [],
      "nativeIssues": [],
      "releases": [],
      "binding": {"bound": false},
      "peerOrigin": null,
      "githubOrigin": null
    }
    """#

    static let jake = #"{"name": "Jake", "email": "jake@example.com", "timestamp": "1793048585", "timezone": "+0000"}"#
    static let ada = #"{"name": "Ada Lovelace", "email": "ada@example.com", "timestamp": "1793000000", "timezone": "-0530"}"#
    static let mary = #"{"name": "Mary", "email": "mary@example.com", "timestamp": "1790000000", "timezone": "+0100"}"#
    static let zod = #"{"name": "~zod", "email": "~zod@urbit", "timestamp": "1792900000", "timezone": "+0000"}"#

    static let addRoute = commit("a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1", parent: "d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4", subject: "Add ShipRoute", author: jake, committer: jake)
    static let wireClient = commit("d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4", parent: "e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5", subject: "Wire up client", author: ada, committer: ada)
    static let firstScreens = commit("9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b", parent: "e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5", subject: "Draw the first screens over the ocean", author: mary, committer: mary)
    static let initial = commit("e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5", parent: "", subject: "Initial commit", author: "null", committer: "null")
    static let gradeCards = commit("7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a", parent: "6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c", subject: "Grade cards in place", author: zod, committer: zod)

    static let aeroFiles = """
    {
      "repository": "aero",
      "head": "refs/heads/main",
      "commit": "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1",
      "files": [
        \(entry("/README.md", 1204, addRoute)),
        \(entry("/LICENSE", 1067, initial)),
        \(entry("/.gitignore", 8, "null")),
        \(entry("/.github/workflows/ci.yml", 640, wireClient)),
        \(entry("/Package.swift", 512, addRoute)),
        \(entry("/Sources/App/Main.swift", mainSwiftText.utf8.count, wireClient)),
        \(entry("/Sources/App/Screens/Home.swift", 2210, firstScreens)),
        \(entry("/Sources/App/Screens/Settings.swift", 1480, firstScreens)),
        \(entry("/Sources/Kit/Client.swift", 3090, wireClient)),
        \(entry("/Sources/Kit/Routes.swift", 940, addRoute)),
        \(entry("/Tests/KitTests/ClientTests.swift", 2760, wireClient)),
        \(entry("/docs/Read Me.md", 12, "null")),
        \(entry("/docs/design/0001-shell.md", 5120, firstScreens)),
        \(entry("/assets/café.png", 2048, initial)),
        \(entry("/assets/Icon.png", 1310720, initial)),
        \(entry("/assets/icons/tide.svg", 730, firstScreens))
      ]
    }
    """

    static let seerFiles = """
    {
      "repository": "seer",
      "head": "refs/heads/main",
      "commit": "7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a",
      "files": [
        \(entry("/README.md", 300, gradeCards)),
        \(entry("/desk.bill", 40, gradeCards)),
        \(entry("/app/seer.hoon", 9120, gradeCards)),
        \(entry("/lib/seer-json.hoon", 4200, gradeCards)),
        \(entry("/sur/seer.hoon", 880, gradeCards)),
        \(entry("/mar/seer/action.hoon", 410, gradeCards))
      ]
    }
    """

    static let mainSwiftText = """
    import AeroKit
    import SwiftUI

    @main
    struct AeroApp: App {
        @State private var shell = ShipShell(
            registry: aeroRegistry(),
            codes: KeychainCodeStore(),
            fleet: DefaultsFleetStore()
        )

        var body: some Scene {
            WindowGroup {
                ShellView(shell: shell)
            }
        }
    }

    struct ShellView: View {
        let shell: ShipShell
        @State private var urlText = ""
        @State private var codeText = ""

        var body: some View {
            NavigationStack {
                if showForm {
                    ConnectForm(shell: shell, urlText: $urlText, codeText: $codeText)
                } else if let entry = shell.fleet.activeShip {
                    ChargeListView(shell: shell, entry: entry) {
                        urlText = ""
                        codeText = ""
                        shell.beginAdding()
                    }
                }
            }
            .onChange(of: showForm) { _, shown in
                if !shown { codeText = "" }
            }
        }

        private var showForm: Bool {
            shell.fleet.ships.isEmpty || shell.adding
        }
    }

    private struct ConnectForm: View {
        let shell: ShipShell
        @Binding var urlText: String
        @Binding var codeText: String

        var body: some View {
            Form {
                TextField("Ship URL", text: $urlText)
                SecureField("Access code", text: $codeText)
                Button("Connect") {
                    Task { await shell.connect(urlText: urlText, codeText: codeText) }
                }
            }
        }
    }

    """

    static let mainSwift = """
    {
      "repository": "aero",
      "head": "refs/heads/main",
      "path": "/Sources/App/Main.swift",
      "size": \(mainSwiftText.utf8.count),
      "encoding": "base64",
      "content": "\(Data(mainSwiftText.utf8).base64EncodedString())"
    }
    """

    static let cafePNG = #"""
    {
      "repository": "aero",
      "head": "refs/heads/main",
      "path": "/assets/café.png",
      "size": 8,
      "encoding": "base64",
      "content": "iVBORw0KGgo="
    }
    """#

    static let eyreCrash = """
    <!doctype html>
    <html>
    <head><title>500 Internal Server Error</title></head>
    <body>
    <h1>Internal Server Error</h1>
    <p>There was an error while handling the request for /apps/urgit/api/repositories.</p>
    <pre>crud: %urgit
    bail: %exit</pre>
    </body>
    </html>
    """

    private static func commit(_ oid: String, parent: String, subject: String, author: String, committer: String) -> String {
        let parents = parent.isEmpty ? "[]" : "[\"\(parent)\"]"
        return "{\"oid\": \"\(oid)\", \"parent\": \"\(parent)\", \"parents\": \(parents), \"subject\": \"\(subject)\", \"author\": \(author), \"committer\": \(committer)}"
    }

    private static func entry(_ path: String, _ size: Int, _ lastCommit: String) -> String {
        "{\"path\": \"\(path)\", \"size\": \(size), \"lastCommit\": \(lastCommit)}"
    }
}
#endif

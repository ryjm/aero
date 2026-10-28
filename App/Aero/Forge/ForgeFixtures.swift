#if DEBUG
import AeroKit
import Foundation

enum ForgeScene: String, CaseIterable, Sendable {
    case repos
    case repo
    case repoReadme = "repo-readme"
    case repoLong = "repo-long"
    case branches
    case file
    case binary
    case empty
    case failed
    case tooLarge = "too-large"
    case notLoaded = "not-loaded"
    case history
    case historyClay = "history-clay"
    case historyEmpty = "history-empty"
    case historyFailed = "history-failed"
    case historyMoreFailed = "history-more-failed"
    case historyCapped = "history-capped"
    case commit
    case commitPending = "commit-pending"
    case commitMerge = "commit-merge"
    case commitClay = "commit-clay"
    case commitGone = "commit-gone"
    case diff
    case diffAdded = "diff-added"
    case diffEndings = "diff-endings"
    case diffExceeded = "diff-exceeded"
    case diffWithheld = "diff-withheld"
    case diffMulti = "diff-multi"
    case blame
    case blameTruncated = "blame-truncated"
    case blameMismatched = "blame-mismatched"
    case blameFailed = "blame-failed"
    case blameCollapsed = "blame-collapsed"
    case fileSwift = "file-swift"
    case fileHoon = "file-hoon"
    case fileWrap = "file-wrap"
    case branchList = "branch-list"
    case compare
    case compareSame = "compare-same"
    case compareStale = "compare-stale"
    case repoSyncAhead = "repo-sync-ahead"
    case repoSyncBehind = "repo-sync-behind"
    case repoSyncDiverged = "repo-sync-diverged"
    case repoSyncUnbound = "repo-sync-unbound"
    case repoSyncFailed = "repo-sync-failed"
    case deskSheet = "desk-sheet"
    case reposLive = "repos-live"
    case activity
    case activityEmpty = "activity-empty"
    case activityFailed = "activity-failed"
    case reposLiveSlow = "repos-live-slow"

    var isBranched: Bool {
        switch self {
        case .branchList, .compare, .compareSame, .compareStale: true
        default: false
        }
    }
}

struct ForgeStageAccess: ShipAccess {
    let scene: ForgeScene
    var delay: Duration = .zero
    var cue: @Sendable () async -> Void = ForgeStageCue.wait

    private static let api = "/apps/urgit/api"

    private static let aeroListings: [String: String] = [
        "refs/heads/main": ForgeFixtures.aeroFiles,
        "refs/heads/docs": ForgeFixtures.aeroFiles,
        "refs/tags/v1.0.0": ForgeFixtures.aeroFiles,
        "refs/heads/feat/x": ForgeFixtures.aeroFeatureFiles,
        "refs/tags/v0.9.0": ForgeFixtures.aeroInitialFiles,
        ForgeFixtures.wakeBranch: ForgeFixtures.aeroFiles,
    ]

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        guard request == .get else { return Self.notFound }
        let target = route.target
        let path: String
        var query: [String: String] = [:]
        if let mark = target.firstIndex(of: "?") {
            path = String(target[..<mark])
            for pair in target[target.index(after: mark)...].split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1)
                guard parts.count == 2, let value = String(parts[1]).removingPercentEncoding else { continue }
                query[String(parts[0])] = ForgeFixtures.aeroRef(at: value)
            }
        } else {
            path = target
        }
        let ref = query["ref"]
        let onAero = ref.map { Self.aeroListings[$0] != nil } ?? false
        let onMain = ref == "refs/heads/main"
        let repository = "\(Self.api)/repository"
        switch path {
        case "\(Self.api)/repositories":
            switch scene {
            case .empty:
                return Self.json(ForgeFixtures.noRepositories)
            case .failed:
                return Self.crash
            default:
                return Self.json(ForgeFixtures.repositories)
            }
        case "\(repository)/aero":
            if scene.isBranched { return Self.json(ForgeFixtures.aeroBranched) }
            switch scene {
            case .repoLong: return Self.json(ForgeFixtures.aeroLong)
            case .repoSyncUnbound: return Self.json(ForgeFixtures.aeroUnbound)
            default: return Self.json(ForgeFixtures.aero)
            }
        case "\(repository)/aero/clay/status":
            return scene == .repoSyncFailed ? Self.crash : Self.json(ForgeFixtures.deskSync(scene))
        case "\(repository)/seer/clay/status", "\(repository)/scratch/clay/status":
            return Self.json(ForgeFixtures.noDesk)
        case "\(repository)/seer":
            return Self.json(ForgeFixtures.seer)
        case "\(repository)/scratch":
            return Self.json(ForgeFixtures.scratch)
        case "\(repository)/aero/files":
            guard let ref, let listing = Self.aeroListings[ref] else { return Self.notFound }
            return Self.json(listing)
        case "\(repository)/seer/files" where onMain:
            return Self.json(ForgeFixtures.seerFiles)
        case "\(repository)/aero/file/README.md" where onAero:
            return Self.json(ForgeFixtures.readmeFile)
        case "\(repository)/aero/file/Sources/App/Main.swift" where onAero:
            return Self.json(ForgeFixtures.mainSwift)
        case "\(repository)/aero/file/Sources/Kit/Routes.swift" where onAero:
            return Self.json(ForgeFixtures.routesSwift)
        case "\(repository)/seer/file/app/seer.hoon" where onMain:
            return Self.json(ForgeFixtures.seerHoon)
        case "\(repository)/aero/file/assets/caf%C3%A9.png" where onAero:
            return Self.json(ForgeFixtures.cafePNG)
        case "\(repository)/aero/commits" where onAero && query["limit"] == "50":
            guard let ref, let history = ForgeFixtures.aeroHistory(ref), let offset = query["offset"].flatMap({ Int($0) }),
                  offset >= 0, offset < max(history.count, 1), offset.isMultiple(of: ForgeFixtures.historyPageSize)
            else {
                return Self.notFound
            }
            if scene == .historyFailed, offset == 0 { return Self.crash }
            if scene == .historyMoreFailed, offset == 50 { return Self.crash }
            return Self.json(ForgeFixtures.aeroCommits(offset: offset, ref: ref))
        case "\(repository)/aero/compare":
            guard let base = query["base"], let head = query["head"], let comparison = ForgeFixtures.comparison(base: base, head: head) else {
                return Self.notFound
            }
            return Self.json(comparison)
        case "\(repository)/seer/commits" where onMain && query["offset"] == "0" && query["limit"] == "50":
            return Self.json(ForgeFixtures.seerCommits)
        case "\(repository)/scratch/commits" where onMain && query["offset"] == "0" && query["limit"] == "50":
            return Self.json(ForgeFixtures.noCommits)
        case "\(repository)/aero/commit/\(ForgeFixtures.routesOID)":
            return scene == .commitGone ? Self.json(ForgeFixtures.noSuchCommit, status: 404) : Self.json(ForgeFixtures.routesCommit)
        case "\(repository)/aero/commit/\(ForgeFixtures.pagingOID)":
            return Self.json(ForgeFixtures.pagingCommit)
        case "\(repository)/aero/commit/\(ForgeFixtures.mergeOID)":
            return Self.json(ForgeFixtures.mergeCommit)
        case "\(repository)/aero/commit/\(ForgeFixtures.addRouteOID)":
            return Self.json(ForgeFixtures.addRouteCommit)
        case "\(repository)/seer/commit/r12":
            return Self.json(ForgeFixtures.clayCommit)
        case "\(repository)/aero/file-blame/Sources/App/Main.swift" where onAero:
            switch scene {
            case .blameFailed:
                return Self.crash
            case .blameTruncated:
                return Self.json(ForgeFixtures.mainSwiftBlame(truncated: true))
            case .blameMismatched:
                return Self.json(ForgeFixtures.mainSwiftBlame(lineCount: 70))
            default:
                return Self.json(ForgeFixtures.mainSwiftBlame())
            }
        default:
            return Self.notFound
        }
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        guard app.value == "urgit", path.knots == ["peer", "activity"], let script = ForgeFixtures.activityScript(scene) else {
            throw AeroError.closed
        }
        let facts = try script.map { step in (step.cued, try JSONValue.parse(Data(step.json.utf8))) }
        let (events, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        let cue = cue
        let feeder = Task {
            continuation.yield(.watchAck(id: 1, result: .ok))
            for (cued, json) in facts {
                if cued {
                    await cue()
                    guard !Task.isCancelled else { return }
                }
                continuation.yield(.fact(id: 1, json: json, mark: "json"))
            }
        }
        continuation.onTermination = { _ in feeder.cancel() }
        return Subscription(events: events)
    }

    func unsubscribe(_ subscription: Subscription) async throws {}

    private static let notFound = ShipResponse(status: 404, contentType: "application/json", body: Data(#"{"error":"not found"}"#.utf8))

    private static let crash = ShipResponse(status: 500, contentType: "text/html", body: Data(ForgeFixtures.eyreCrash.utf8))

    private static func json(_ text: String, status: Int = 200) -> ShipResponse {
        ShipResponse(status: status, contentType: "application/json", body: Data(text.utf8))
    }
}

enum ForgeStageCue {
    static let name = "ryjm.aero.forge-stage.next"

    private final class Observer: Sendable {
        let signals: AsyncStream<Void>.Continuation

        init(_ signals: AsyncStream<Void>.Continuation) {
            self.signals = signals
        }
    }

    static func wait() async {
        let (signals, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let observer = Observer(continuation)
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passRetained(observer).toOpaque(), { _, pointer, _, _, _ in
            guard let pointer else { return }
            Unmanaged<Observer>.fromOpaque(pointer).takeUnretainedValue().signals.yield()
        }, name as CFString, nil, .deliverImmediately)
        for await _ in signals { break }
        await MainActor.run {
            let retained = Unmanaged.passUnretained(observer)
            CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(), retained.toOpaque(), CFNotificationName(name as CFString), nil)
            retained.release()
        }
    }
}

enum ForgeFixtures {
    struct ActivityStep: Sendable {
        let cued: Bool
        let json: String
    }

    static let activityTodayID = "0v1a"

    static func activityScript(_ scene: ForgeScene) -> [ActivityStep]? {
        switch scene {
        case .reposLive:
            [ActivityStep(cued: false, json: activityFact(liveEvents)),
             ActivityStep(cued: true, json: activityFact([liveArrival] + liveEvents))]
        case .reposLiveSlow:
            [ActivityStep(cued: false, json: activityFact(liveEvents))]
        case .activity:
            [ActivityStep(cued: false, json: activityFact(feedEvents))]
        case .activityEmpty:
            [ActivityStep(cued: false, json: activityFact([]))]
        default:
            nil
        }
    }

    private static let liveEvents = [
        activityEvent("0v12", "pull-request", "incoming", "~nec", "aero", "active", "update offered", "~2026.10.26..21.03.05"),
        activityEvent("0v11", "fork", "incoming", "~sampel-palnet", "aero", "success", "", "~2026.10.26..23.51.05"),
    ]

    private static let liveArrival = activityEvent(
        "0v13", "push", "incoming", "~dister-dozzod", "seer", "success", "", "~2026.10.27..00.03.00"
    )

    private static let feedEvents = [
        activityEvent("0v4d", "serve", "incoming", "~dister-dozzod-sampel-palnet", "seer", "success", "", "~2026.10.24..15.20.00"),
        activityEvent("0v2b", "pull-request", "incoming", "~nec", "aero", "active", "update offered", "~2026.10.25..21.03.05"),
        activityEvent("0v7g", "fork", "incoming", "~ravmel-ropdyl", "dotfiles", "success", "", "~2026.10.12..09.00.00"),
        activityEvent(activityTodayID, "push", "incoming", "~dister-dozzod", "aero", "success", "pushed 3 commits to main", "~2026.10.27..00.01.05"),
        activityEvent("0v5e", "push", "outgoing", "~hastuc-dibtux", "scratch", "failure", "remote refused the push", "~2026.10.24..09.10.00"),
        activityEvent("0v3c", "fork", "outgoing", "~sampel-palnet", "aero", "success", "", "~2026.10.25..18.40.00"),
        activityEvent("0v6f", "fork", "incoming", "~palfun-foslup", "seer", "success", "", "~2026.10.12..11.00.00"),
    ]

    private static func activityEvent(
        _ id: String, _ kind: String, _ direction: String, _ ship: String, _ repository: String, _ status: String, _ message: String,
        _ when: String
    ) -> String {
        "{\"id\":\"\(id)\",\"kind\":\"\(kind)\",\"direction\":\"\(direction)\",\"ship\":\"\(ship)\","
            + "\"repository\":\"\(repository)\",\"status\":\"\(status)\",\"message\":\"\(message)\",\"when\":\"\(when)\"}"
    }

    private static func activityFact(_ events: [String]) -> String {
        "{\"activity\":[\(events.joined(separator: ","))],\"notifications\":[]}"
    }

    static let noRepositories = #"{"repositories":[]}"#

    static let repositories = "{\"repositories\":[\(aero),\(scratch),\(seer)]}"

    static let aeroBranched = aero
        .replacingOccurrences(
            of: #"{"name": "refs/heads/main","#,
            with: "{\"name\": \"\(wakeBranch)\", \"oid\": \"\(wakeTipOID)\", \"targetOid\": \"\(wakeTipOID)\", \"clayRevision\": 0},\n    "
                + #"{"name": "refs/heads/main","#
        )
        .replacingOccurrences(of: #""branchCount": 3"#, with: #""branchCount": 4"#)

    static let aeroLong = aero.replacingOccurrences(
        of: #""description": "Native Urbit client for iPhone""#,
        with: #""description": "Native Urbit client for iPhone and iPad. It opens the apps on your ship as native screens whenever a desk ships an aero.json manifest, keeps the web page as the fallback for every desk that does not, and reads repositories, history, blame and diffs straight from urgit without a separate server. Notifications, the island chrome and the native modules share one ship connection so nothing drains the battery in the background.""#
    )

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

    static let aeroUnbound = aero.replacingOccurrences(
        of: #""bound": true,"#, with: #""bound": false,"#
    )

    static let noDesk = #"{"bound": false, "relation": "unbound"}"#

    static func deskSync(_ scene: ForgeScene) -> String {
        switch scene {
        case .repoSyncAhead:
            return deskStatus("clay-ahead", clay: 14, mappedCommit: addRouteOID, canPublish: true)
        case .repoSyncBehind:
            return deskStatus("git-ahead", clay: 12, mappedCommit: historyOID(2), canApply: true)
        case .repoSyncDiverged, .deskSheet:
            return deskStatus("diverged", clay: 15, mappedCommit: historyOID(2))
        case .repoSyncUnbound:
            return noDesk
        default:
            return deskStatus("in-sync", clay: 12, mappedCommit: addRouteOID)
        }
    }

    private static func deskStatus(_ relation: String, clay: Int, mappedCommit: String, canApply: Bool = false, canPublish: Bool = false) -> String {
        """
        {
          "bound": true,
          "repository": "aero",
          "desk": "aero",
          "branch": "refs/heads/main",
          "relation": "\(relation)",
          "contentsMatch": \(relation == "in-sync"),
          "canonicalDifference": false,
          "clayRevision": \(clay),
          "clayTimestamp": "~2026.10.26..21.03.05",
          "clayTako": "0v3.abcde.fghij",
          "branchCommit": "\(addRouteOID)",
          "mappedRevision": 12,
          "mappedCommit": "\(mappedCommit)",
          "canApply": \(canApply),
          "canPublish": \(canPublish)
        }
        """
    }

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

    static let jake = signature("Jake", "jake@example.com", 1_793_048_585, "+0000")
    static let ada = signature("Ada Lovelace", "ada@example.com", 1_793_000_000, "-0530")
    static let mary = signature("Mary", "mary@example.com", 1_790_000_000, "+0100")
    static let zod = signature("~zod", "~zod@urbit", 1_792_900_000, "+0000")

    static let addRouteOID = "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1"
    static let wireClientOID = "d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4"
    static let firstScreensOID = "9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b9b"
    static let initialOID = "e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5"
    static let featureOID = "b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2"
    static let seerHeadOID = "7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a"
    static let routesOID = "0707070707070707070707070707070707070707"
    static let mergeOID = "0808080808080808080808080808080808080808"
    static let mergedBranchOID = "f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1"
    static let pagingOID = "0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a"
    static let wakeBranch = "refs/heads/fix/wake-on-ship-sleep"
    static let wakeTipOID = "4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e"
    static let wakeMiddleOID = "3f3f3f3f3f3f3f3f3f3f3f3f3f3f3f3f3f3f3f3f"
    static let wakeFirstOID = "3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e"

    static let addRoute = historyCommit(0)
    static let wireClient = historyCommit(1)
    static let firstScreens = historyCommit(118)
    static let initial = historyCommit(119)
    static let gradeCards = commit(seerHeadOID, parent: "6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c", subject: "Grade cards in place", author: zod, committer: zod)

    static let aeroEntries = """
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
    """

    static let aeroFiles = """
    {
      "repository": "aero",
      "head": "refs/heads/main",
      "commit": "\(addRouteOID)",
      "files": [
    \(aeroEntries)
      ]
    }
    """

    static let aeroFeatureFiles = """
    {
      "repository": "aero",
      "head": "refs/heads/feat/x",
      "commit": "\(featureOID)",
      "files": [
    \(aeroEntries),
        \(entry("/NOTES.md", notesText.utf8.count, featureCommit)),
        \(entry("/Sources/Kit/Feature.swift", 1180, featureCommit))
      ]
    }
    """

    static let aeroInitialFiles = """
    {
      "repository": "aero",
      "head": "refs/tags/v0.9.0",
      "commit": "\(initialOID)",
      "files": [
        \(entry("/README.md", readmeOldText.utf8.count, initial)),
        \(entry("/LICENSE", 1067, initial))
      ]
    }
    """

    static let featureCommit = commit(featureOID, parent: addRouteOID, subject: "Start the feature branch", author: ada, committer: ada)

    static let readme = """
    # aero

    Native Urbit client for iPhone. It opens your ship's apps as native screens when a desk ships an `aero.json` manifest, and falls back to the web page when it does not.

    ## Build

    1. Open `App/Aero.xcodeproj` in Xcode 26.
    2. Pick the **Aero** scheme and run on a simulator.
    3. Enter your ship URL and `+code` on first launch.

    ## Layout

    - `Sources/AeroKit` holds the ship client and the wire types.
    - `Sources/UrgitKit` reads repositories through urgit's HTTP API.
    - `App/Aero` is the SwiftUI app: shell, island chrome and native modules.
    - `Tests` run on Linux with `swift test`; app tests need Xcode.

    ```sh
    swift test --filter UrgitKitTests
    ```

    ## Native modules

    A desk opts in by serving `aero.json` with a module name and a minimum version. The shell compares the version with the registry and picks the native screen or the web page. See [docs/design](docs/design) for the design notes behind each module.

    ## Changes

    \((1...40).map { "- Release 0.\($0): \(historySubjects[$0 % historySubjects.count])" }.joined(separator: "\n"))

    """

    static let readmeFile = file("aero", "/README.md", Data(readme.utf8))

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

    static let seerHoonText = #"""
    ::  seer: spaced repetition on your ship
    /-  *seer
    /+  default-agent, dbug, verb

    |%
    +$  versioned-state
      $%  state-0
      ==
    +$  state-0
      $:  %0
          decks=(map @tas deck)
          due=(map @tas (set @ud))
          last=@da
      ==
    +$  card  card:agent:gall
    ::
    ::  an interval grows by the ease factor after every good answer
    ::
    ++  next-interval
      |=  [days=@ud ease=@ud grade=?(%again %hard %good %easy)]
      ^-  @ud
      ?-  grade
        %again  1
        %hard   (max 1 (div (mul days 12) 10))
        %good   (max 2 (div (mul days ease) 100))
        %easy   (max 4 (div (mul days (add ease 30)) 100))
      ==
    ::
    ++  ease-after
      |=  [ease=@ud grade=?(%again %hard %good %easy)]
      ^-  @ud
      =/  floor=@ud  130
      ?-  grade
        %again  (max floor (sub ease (min ease 20)))
        %hard   (max floor (sub ease (min ease 15)))
        %good   ease
        %easy   (add ease 15)
      ==
    --
    ::
    %-  agent:dbug
    %+  verb  |
    =|  state-0
    =*  state  -
    ^-  agent:gall
    |_  =bowl:gall
    +*  this  .
        def   ~(. (default-agent this %|) bowl)
    ::
    ++  on-init
      ^-  (quip card _this)
      :_  this(last now.bowl)
      :~  [%pass /tick %arvo %b %wait (add now.bowl ~h1)]
      ==
    ::
    ++  on-save  !>(state)
    ::
    ++  on-load
      |=  old=vase
      ^-  (quip card _this)
      =/  loaded  !<(versioned-state old)
      ?-  -.loaded
        %0  `this(state loaded)
      ==
    ::
    ++  on-poke
      |=  [=mark =vase]
      ^-  (quip card _this)
      ?>  =(src.bowl our.bowl)
      ?.  ?=(%seer-action mark)
        (on-poke:def mark vase)
      =/  act  !<(action vase)
      ?-  -.act
          %add-deck
        ?:  (~(has by decks) name.act)
          ~|  "deck {(trip name.act)} already exists"
          !!
        `this(decks (~(put by decks) name.act *deck))
      ::
          %grade
        =/  =deck  (~(got by decks) name.act)
        =/  =card:seer  (snag index.act cards.deck)
        =/  ease  (ease-after ease.card grade.act)
        =/  days  (next-interval days.card ease grade.act)
        =.  cards.deck
          %^  snap  cards.deck  index.act
          card(ease ease, days days, due (add now.bowl (mul ~d1 days)))
        :_  this(decks (~(put by decks) name.act deck))
        :~  [%give %fact ~[/updates] %seer-update !>([%graded name.act index.act days])]
        ==
      ==
    ::
    ++  on-watch
      |=  =path
      ^-  (quip card _this)
      ?>  =(src.bowl our.bowl)
      ?+  path  (on-watch:def path)
        [%updates ~]  `this
      ==
    ::
    ++  on-arvo
      |=  [=wire =sign-arvo]
      ^-  (quip card _this)
      ?.  ?=([%tick ~] wire)
        (on-arvo:def wire sign-arvo)
      =/  count=@ud  ~(wyt by decks)
      ~&  >  "seer: {<count>} decks at {<now.bowl>}"
      :_  this(last now.bowl)
      :~  [%pass /tick %arvo %b %wait (add now.bowl ~h1)]
      ==
    ::
    ++  on-peek   on-peek:def
    ++  on-leave  on-leave:def
    ++  on-agent  on-agent:def
    ++  on-fail   on-fail:def
    --

    """#

    static let seerHoon = file("seer", "/app/seer.hoon", Data(seerHoonText.utf8))

    static let routesSwift = file("aero", "/Sources/Kit/Routes.swift", Data(routesNewText.utf8))

    static let mainSwift = file("aero", "/Sources/App/Main.swift", Data(mainSwiftText.utf8))

    static let cafePNG = file("aero", "/assets/café.png", pngSignature)

    static let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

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

    static let noSuchCommit = #"{"error":"no such commit"}"#

    static let historyTotal = 120

    static let historyPageSize = 50

    static func aeroCommits(offset: Int, ref: String = "refs/heads/main") -> String {
        let history = aeroHistory(ref) ?? []
        let end = min(offset + historyPageSize, history.count)
        let commits = history[min(offset, end)..<end].joined(separator: ",\n")
        return """
        {
          "repository": "aero",
          "head": "\(ref)",
          "historyKind": "git",
          "commitCount": \(history.count),
          "commitCountExact": true,
          "offset": \(offset),
          "nextOffset": \(end),
          "hasMore": \(end < history.count),
          "commits": [
        \(commits)
          ]
        }
        """
    }

    static func aeroHistory(_ ref: String) -> [String]? {
        switch ref {
        case "refs/heads/main", "refs/tags/v1.0.0": historyIndices(from: 0).map(historyCommit)
        case "refs/heads/docs": historyIndices(from: 1).map(historyCommit)
        case "refs/heads/feat/x": historyIndices(from: 4).map(historyCommit)
        case "refs/tags/v0.9.0": historyIndices(from: 119).map(historyCommit)
        case wakeBranch: wakeCommits + historyIndices(from: 2).map(historyCommit)
        default: nil
        }
    }

    static let aeroTipRefs = ["refs/heads/main", "refs/heads/docs", "refs/heads/feat/x", "refs/tags/v0.9.0", wakeBranch]

    static func aeroRef(at revision: String) -> String {
        aeroTipRefs.first { aeroTip($0) == revision } ?? revision
    }

    static func aeroTip(_ ref: String) -> String? {
        switch ref {
        case "refs/heads/main", "refs/tags/v1.0.0": historyOID(0)
        case "refs/heads/docs": historyOID(1)
        case "refs/heads/feat/x": historyOID(4)
        case "refs/tags/v0.9.0": historyOID(119)
        case wakeBranch: wakeTipOID
        default: nil
        }
    }

    static func historyIndices(from tip: Int) -> [Int] {
        var seen: Set<Int> = [tip]
        var pending = [tip]
        while let next = pending.popLast() {
            for parent in historyParents(next) where seen.insert(parent).inserted {
                pending.append(parent)
            }
        }
        return seen.sorted()
    }

    static let wakeCommits = [
        commit(wakeTipOID, parent: wakeMiddleOID, subject: "Keep the last event id across sleeps",
               author: signature("Jake", "jake@example.com", 1_793_055_785, "+0000"), committer: signature("Jake", "jake@example.com", 1_793_055_785, "+0000")),
        commit(wakeMiddleOID, parent: wakeFirstOID, subject: "Back off between channel retries",
               author: signature("Ada Lovelace", "ada@example.com", 1_793_052_000, "-0530"), committer: signature("Ada Lovelace", "ada@example.com", 1_793_052_000, "-0530")),
        commit(wakeFirstOID, parent: historyOID(2), subject: "Reconnect when the ship wakes",
               author: signature("Jake", "jake@example.com", 1_793_050_000, "+0000"), committer: signature("Jake", "jake@example.com", 1_793_050_000, "+0000")),
    ]

    typealias Change = (path: String, status: String, old: Data?, new: Data?)

    static let wakeBaseOID = historyOID(2)

    static let wakeChanges: [Change] = [
        ("/Sources/Kit/Client.swift", "modified", Data(clientOldText.utf8), Data(clientNewText.utf8)),
        ("/Sources/Kit/Routes.swift", "modified", Data(routesOldText.utf8), Data(routesNewText.utf8)),
        ("/docs/reconnect.md", "added", nil, Data(reconnectNotesText.utf8)),
        ("/assets/icons/wake.png", "added", nil, pngSignature),
    ]

    static let addRouteChange: Change = (
        "/README.md", "modified",
        Data(readme.replacingOccurrences(of: "- `Sources/UrgitKit` reads repositories through urgit's HTTP API.\n", with: "").utf8), Data(readme.utf8)
    )

    static let wireClientChange: Change = (
        "/Sources/App/Main.swift", "modified",
        Data(mainSwiftText.replacingOccurrences(of: "registry: aeroRegistry(),", with: "registry: NativeRegistry([]),").utf8), Data(mainSwiftText.utf8)
    )

    static func aeroCommit(_ revision: String) -> String? {
        (historyIndices(from: 0).map(historyOID) + [wakeTipOID, wakeMiddleOID, wakeFirstOID]).contains(revision) ? revision : nil
    }

    static func comparison(base: String, head: String) -> String? {
        guard let baseTip = aeroTip(base) ?? aeroCommit(base), let headTip = aeroTip(head) ?? aeroCommit(head) else { return nil }
        let changes: [Change]
        switch (base, head) {
        case (wakeBaseOID, wakeBranch):
            changes = wakeChanges
        case (wakeBaseOID, "refs/heads/main"):
            changes = [addRouteChange, wireClientChange]
        case ("refs/heads/main", wakeBranch):
            changes = wakeChanges + reverted([addRouteChange, wireClientChange])
        case (wakeBranch, "refs/heads/main"):
            changes = reverted(wakeChanges) + [addRouteChange, wireClientChange]
        case ("refs/heads/main", "refs/heads/docs"):
            changes = reverted([addRouteChange])
        case ("refs/heads/main", "refs/heads/feat/x"):
            changes = reverted([addRouteChange, wireClientChange])
        default:
            changes = []
        }
        return """
        {
          "repository": "aero",
          "base": "\(baseTip)",
          "head": "\(headTip)",
          "changedCount": \(changes.count),
          "changesTruncated": false,
          "changes": [
            \(changes.map { change($0.path, $0.status, old: $0.old, new: $0.new) }.joined(separator: ",\n    "))
          ]
        }
        """
    }

    private static func reverted(_ changes: [Change]) -> [Change] {
        changes.map { change in
            let status = change.status == "added" ? "deleted" : change.status == "deleted" ? "added" : change.status
            return (change.path, status, change.new, change.old)
        }
    }

    static let clientOldText = """
    import Foundation

    final class Client {
        private let channel: Channel
        private var lastEvent = 0

        init(channel: Channel) {
            self.channel = channel
        }

        func connect() async throws {
            try await channel.open()
            channel.onClose = { [weak self] in
                self?.lastEvent = 0
            }
        }

        func retry() async throws {
            try await connect()
        }
    }

    """

    static let clientNewText = """
    import Foundation

    final class Client {
        private let channel: Channel
        private var lastEventID = 0
        private var attempts = 0

        init(channel: Channel) {
            self.channel = channel
        }

        func connect() async throws {
            try await channel.open(resumingAfter: lastEventID)
            attempts = 0
            channel.onClose = { [weak self] in
                Task { try? await self?.retry() }
            }
        }

        func retry() async throws {
            attempts += 1
            try await Task.sleep(for: .seconds(min(30, 1 << attempts)))
            try await connect()
        }
    }

    """

    static let reconnectNotesText = """
    # Reconnecting

    When the ship sleeps, the channel closes. The client waits one, two, four seconds and so on,
    up to thirty, then reopens the channel after the last event it saw.

    """

    static let noCommits = """
    {
      "repository": "scratch",
      "head": "refs/heads/main",
      "historyKind": "git",
      "commitCount": 0,
      "commitCountExact": true,
      "offset": 0,
      "nextOffset": 0,
      "hasMore": false,
      "commits": []
    }
    """

    static let seerCommits = """
    {
      "repository": "seer",
      "head": "refs/heads/main",
      "historyKind": "clay",
      "revisionCount": 12,
      "offset": 0,
      "nextOffset": 12,
      "hasMore": false,
      "commits": [
    \((1...12).reversed().map(clayRevision).joined(separator: ",\n"))
      ]
    }
    """

    static func historyOID(_ index: Int) -> String {
        switch index {
        case 0: return addRouteOID
        case 1: return wireClientOID
        case 4: return featureOID
        case 118: return firstScreensOID
        case 119: return initialOID
        default:
            let hex = String(index, radix: 16)
            let head = String(repeating: "0", count: max(0, 3 - hex.count)) + hex
            return String(String(repeating: head, count: 14).prefix(40))
        }
    }

    private static let historySubjects = [
        "Tighten the route parser", "Fix a crash when the ship sleeps", "Cache the docket colours",
        "Retry a dropped channel once", "Trim the launch animation", "Let the island chrome own back",
        "Decode hoon dates without Foundation", "Read the fleet from defaults", "Draw the ocean behind every pane",
        "Name the ship in the title", "Keep the code field secure", "Move the connect form into a sheet",
    ]

    private static let historyAuthors: [(name: String, email: String, timezone: String)] = [
        ("Jake", "jake@example.com", "+0000"), ("Ada Lovelace", "ada@example.com", "-0530"),
        ("Mary", "mary@example.com", "+0100"), ("~zod", "~zod@urbit", "+0000"),
    ]

    static func historyParents(_ index: Int) -> [Int] {
        switch index {
        case 119: []
        case 2: [3, 4]
        case 3, 4, 5: [index + 2]
        default: [index + 1]
        }
    }

    static func historyCommit(_ index: Int) -> String {
        let parents = historyParents(index).map(historyOID)
        let subject: String
        switch index {
        case 0: subject = "Add ShipRoute"
        case 1: subject = "Wire up client"
        case 2: subject = "Merge feat/x into main"
        case 118: subject = "Draw the first screens over the ocean"
        case 119: subject = "Initial commit"
        default: subject = historySubjects[index % historySubjects.count]
        }
        let identity: String
        switch index {
        case 0: identity = jake
        case 1: identity = ada
        case 118: identity = mary
        case 119: identity = "null"
        default:
            let author = historyAuthors[index % historyAuthors.count]
            identity = signature(author.name, author.email, 1_793_000_000 - (index - 1) * 21_600, author.timezone)
        }
        return commit(historyOID(index), parents: parents, subject: subject, author: identity, committer: identity)
    }

    static func clayRevision(_ number: Int) -> String {
        let day = 14 + number
        let who = signature("~zod", "~zod@urbit", 1_792_972_800 - (26 - day) * 86_400 + 43_200, "+0000")
        let parent = number > 1 ? "r\(number - 1)" : ""
        let parents = number > 1 ? "[\"r\(number - 1)\"]" : "[]"
        let mapped = number == 12
            ? "\"gitCommit\": \"\(seerHeadOID)\", \"direction\": \"clay-to-git\""
            : "\"gitCommit\": \"\", \"direction\": \"\""
        return "{\"kind\": \"clay\", \"oid\": \"r\(number)\", \"parent\": \"\(parent)\", \"parents\": \(parents), "
            + "\"subject\": \"Clay revision \(number)\", \"author\": \(who), \"committer\": \(who), \"revision\": \(number), "
            + "\"tako\": \"0v\(number).abcde.fghij\", \"timestampCase\": \"~2026.10.\(day)..12.00.00\", \(mapped)}"
    }

    static let routesOldText = """
    import AeroKit

    enum Routes {
        static let pageLimit = 50

        static func repositories() throws -> ShipRoute {
            try api().appending("repositories")
        }

        static func repository(_ name: RepositoryName) throws -> ShipRoute {
            try repository(name, [])
        }

        static func files(_ name: RepositoryName, _ revision: GitRevision?) throws -> ShipRoute {
            try withRef(repository(name, ["files"]), revision?.wire)
        }

        static func file(_ name: RepositoryName, _ path: FilePath, _ revision: Revision?) throws -> ShipRoute {
            try withRef(repository(name, ["file"] + path.segments), revision?.wire)
        }

        static func commits(_ cursor: CommitCursor) throws -> ShipRoute {
            try withRef(repository(cursor.repository, ["commits"]), cursor.revision?.wire)
                .adding(query: "offset", String(cursor.offset))
                .adding(query: "limit", String(pageLimit))
        }

        private static func api() throws -> ShipRoute {
            ShipRoute(try ShipPath("/apps/urgit/api"))
        }

        private static func repository(_ name: RepositoryName, _ rest: [String]) throws -> ShipRoute {
            try api().appending(contentsOf: ["repository", name.value] + rest)
        }

        private static func withRef(_ route: ShipRoute, _ revision: String?) throws -> ShipRoute {
            guard let revision else { return route }
            return try route.adding(query: "ref", revision)
        }
    }

    """

    static let routesNewText = """
    import AeroKit

    enum Routes {
        static let pageLimit = 100

        static func repositories() throws -> ShipRoute {
            try api().appending("repositories")
        }

        static func repository(_ name: RepositoryName) throws -> ShipRoute {
            try repository(name, [])
        }

        static func files(_ name: RepositoryName, _ revision: GitRevision?) throws -> ShipRoute {
            try withRef(repository(name, ["tree"]), revision?.wire)
        }

        static func file(_ name: RepositoryName, _ path: FilePath, _ revision: Revision?) throws -> ShipRoute {
            try withRef(repository(name, ["file"] + path.segments), revision?.wire)
        }

        static func commits(_ cursor: CommitCursor) throws -> ShipRoute {
            try withRef(repository(cursor.repository, ["commits"]), cursor.revision?.wire)
                .adding(query: "offset", HoonDecimal.format(cursor.offset))
                .adding(query: "limit", HoonDecimal.format(pageLimit))
        }

        private static func api() throws -> ShipRoute {
            ShipRoute(try ShipPath("/apps/urgit/api"))
        }

        private static func repository(_ name: RepositoryName, _ rest: [String]) throws -> ShipRoute {
            try api().appending(contentsOf: ["repository", name.value] + rest)
        }

        private static func withRef(_ route: ShipRoute, _ revision: String?) throws -> ShipRoute {
            guard let revision, !revision.isEmpty else { return route }
            return try route.adding(query: "ref", revision)
        }
    }
    """

    static let notesText = """
    # Notes

    Routes.swift owns every ship route.
    Keep the page limit at 50 until paging lands.

    """

    static let gitignoreText = """
    .build/
    .DS_Store

    """

    static let readmeOldText = """
    # aero

    """

    static let readmeNewText = """
    # aero

    Native Urbit client for iPhone.

    """

    static let routesCommitMessage = "Move the routes into one file\\n\\nRoutes.swift now builds every ship route; the notes move into NOTES.md.\\n"

    static let routesCommit = """
    {
      "repository": "aero",
      "commit": \(commit(routesOID, parent: addRouteOID, subject: "Move the routes into one file", author: jake, committer: jake)),
      "tree": "f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6",
      "message": "\(routesCommitMessage)",
      "changedCount": 7,
      "changes": [
        \(change("/Sources/Kit/Routes.swift", "modified", old: Data(routesOldText.utf8), new: Data(routesNewText.utf8))),
        \(change("/NOTES.md", "added", old: nil, new: Data(notesText.utf8))),
        \(change("/.gitignore", "deleted", old: Data(gitignoreText.utf8), new: nil)),
        \(withheldChange("/data/big.csv", old: Data("hello\n".utf8), newSize: 300000)),
        \(change("/assets/café.png", "added", old: nil, new: pngSignature))
      ]
    }
    """

    static let pagingOldText = #"""
    import AeroKit

    struct Paging: Equatable, Sendable {
        static let pageSize = 50

        let total: Int
        var loaded: Int

        init(total: Int, loaded: Int = 0) {
            self.total = total
            self.loaded = loaded
        }

        var isComplete: Bool {
            loaded >= total
        }

        var remaining: Int {
            max(0, total - loaded)
        }

        func next(after offset: Int) -> Int {
            min(total, offset + Self.pageSize)
        }

        func pages() -> Int {
            (total + Self.pageSize - 1) / Self.pageSize
        }

        mutating func advance() {
            loaded = next(after: loaded)
        }

        mutating func reset() {
            loaded = 0
        }

        func label() -> String {
            "\(loaded) of \(total)"
        }

        func spoken() -> String {
            "\(loaded) of \(total) loaded"
        }

        static func first(total: Int) -> Paging {
            Paging(total: total, loaded: min(total, pageSize))
        }
    }

    """#

    static let pagingNewText = #"""
    import AeroKit

    struct Paging: Equatable, Sendable {
        static let pageSize = 200

        let total: Int
        var loaded: Int

        init(total: Int, loaded: Int = 0) {
            self.total = total
            self.loaded = loaded
        }

        var isComplete: Bool {
            loaded >= total
        }

        var remaining: Int {
            max(0, total - loaded)
        }

        func next(after cursor: Int) -> Int {
            min(total, cursor + Self.pageSize)
        }

        func pages() -> Int {
            (total + Self.pageSize - 1) / Self.pageSize
        }

        mutating func advance() {
            loaded = next(after: loaded)
        }

        mutating func reset() {
            loaded = 0
        }

        func label() -> String {
            "\(loaded) of \(total)"
        }

        func spoken() -> String {
            "\(loaded) of \(total) commits loaded"
        }

        static func first(total: Int) -> Paging {
            Paging(total: total, loaded: min(total, pageSize))
        }
    }

    """#

    static let historyScreenOldText = """
    import SwiftUI

    struct HistoryScreen: View {
        @State private var model = HistoryModel()

        var body: some View {
            List(model.rows) { row in
                CommitRowView(row: row)
            }
            .task { await model.loadMore() }
            .refreshable { await model.reload() }
        }
    }

    """

    static let historyScreenNewText = """
    import SwiftUI

    struct HistoryScreen: View {
        @State private var model = HistoryModel()

        var body: some View {
            List(model.rows) { row in
                CommitRowView(row: row)
            }
            .task { await model.fetchNextPage() }
            .refreshable { await model.reload() }
        }
    }

    """

    static let pagingNotesOldText = """
    # Paging

    History pages hold 50 commits each.
    The client asks for the next page when the last row appears.

    """

    static let pagingNotesNewText = """
    # Paging

    History pages hold 200 commits each.
    The client asks for the next page when the last row appears.

    """

    static let pagingCommit = """
    {
      "repository": "aero",
      "commit": \(commit(pagingOID, parent: routesOID, subject: "Page by cursor", author: ada, committer: ada)),
      "tree": "f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9",
      "message": "Page by cursor\\n\\nPages grow to 200 commits and count from a cursor.\\n",
      "changedCount": 3,
      "changes": [
        \(change("/Sources/Kit/Paging.swift", "modified", old: Data(pagingOldText.utf8), new: Data(pagingNewText.utf8))),
        \(change("/Sources/App/HistoryScreen.swift", "modified", old: Data(historyScreenOldText.utf8), new: Data(historyScreenNewText.utf8))),
        \(change("/docs/paging.md", "modified", old: Data(pagingNotesOldText.utf8), new: Data(pagingNotesNewText.utf8)))
      ]
    }
    """

    static let mergeCommit = """
    {
      "repository": "aero",
      "commit": \(commit(mergeOID, parents: [addRouteOID, featureOID], subject: "Merge feat/x", author: jake, committer: jake)),
      "tree": "f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7",
      "message": "Merge feat/x\\n\\nBrings the route builder in.\\n",
      "changedCount": 1,
      "changes": [
        \(change("/Sources/Kit/Routes.swift", "modified", old: Data(routesOldText.utf8), new: Data(routesNewText.utf8)))
      ]
    }
    """

    static let addRouteCommit = """
    {
      "repository": "aero",
      "commit": \(addRoute),
      "tree": "f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8",
      "message": "Add ShipRoute\\n\\nOne value for every path and query the ship accepts.\\n",
      "changedCount": 2,
      "changes": [
        \(change("/README.md", "modified", old: Data(readmeOldText.utf8), new: Data(readmeNewText.utf8))),
        \(change("/Sources/Kit/Routes.swift", "added", old: nil, new: Data(routesOldText.utf8)))
      ]
    }
    """

    static let clayCommit = """
    {
      "repository": "seer",
      "historyKind": "clay",
      "commit": \(clayRevision(12)),
      "tree": "0v12.abcde.fghij",
      "message": "Clay revision 12",
      "revision": 12,
      "tako": "0v12.abcde.fghij",
      "timestampCase": "~2026.10.26..12.00.00",
      "changedCount": 3,
      "changesTruncated": false,
      "changes": [
        \(change("/app/seer/hoon", "modified", old: Data(readmeOldText.utf8), new: Data(readmeNewText.utf8))),
        \(change("/sur/seer/hoon", "added", old: nil, new: Data(notesText.utf8))),
        \(change("/mar/seer/action/hoon", "modified", old: Data(gitignoreText.utf8), new: Data(notesText.utf8)))
      ]
    }
    """

    static let blameRuns: [(count: Int, source: Int)] = [(3, 0), (8, 1), (6, 0), (10, 2), (2, 3), (9, 2), (7, 1), (5, 0), (10, 1)]

    static func mainSwiftBlame(lineCount: Int = 60, truncated: Bool = false) -> String {
        var lines: [String] = []
        var number = 1
        for run in blameRuns {
            for _ in 0..<run.count where number <= lineCount {
                lines.append("{\"line\": \(number), \"source\": \(run.source)}")
                number += 1
            }
        }
        while number <= lineCount {
            lines.append("{\"line\": \(number), \"source\": 1}")
            number += 1
        }
        return """
        {
          "repository": "aero",
          "head": "refs/heads/main",
          "path": "/Sources/App/Main.swift",
          "historyKind": "git",
          "lineCount": \(lineCount),
          "sourceCount": 4,
          "truncated": \(truncated),
          "sources": [\(addRoute), \(wireClient), \(firstScreens), \(initial)],
          "lines": [\(lines.joined(separator: ", "))]
        }
        """
    }

    static func signature(_ name: String, _ email: String, _ timestamp: Int, _ timezone: String) -> String {
        "{\"name\": \"\(name)\", \"email\": \"\(email)\", \"timestamp\": \"\(timestamp)\", \"timezone\": \"\(timezone)\"}"
    }

    private static func commit(_ oid: String, parent: String, subject: String, author: String, committer: String) -> String {
        commit(oid, parents: parent.isEmpty ? [] : [parent], subject: subject, author: author, committer: committer)
    }

    private static func commit(_ oid: String, parents: [String], subject: String, author: String, committer: String) -> String {
        let list = parents.map { "\"\($0)\"" }.joined(separator: ", ")
        return "{\"oid\": \"\(oid)\", \"parent\": \"\(parents.first ?? "")\", \"parents\": [\(list)], \"subject\": \"\(subject)\", \"author\": \(author), \"committer\": \(committer)}"
    }

    private static func entry(_ path: String, _ size: Int, _ lastCommit: String) -> String {
        "{\"path\": \"\(path)\", \"size\": \(size), \"lastCommit\": \(lastCommit)}"
    }

    private static func file(_ repository: String, _ path: String, _ data: Data) -> String {
        """
        {
          "repository": "\(repository)",
          "head": "refs/heads/main",
          "path": "\(path)",
          "size": \(data.count),
          "encoding": "base64",
          "content": "\(data.base64EncodedString())"
        }
        """
    }

    private static func change(_ path: String, _ status: String, old: Data?, new: Data?) -> String {
        "{\"path\": \"\(path)\", \"status\": \"\(status)\", \"oldSize\": \(old?.count ?? 0), \"newSize\": \(new?.count ?? 0), "
            + "\"oldContent\": \"\(old?.base64EncodedString() ?? "")\", \"newContent\": \"\(new?.base64EncodedString() ?? "")\", \"truncated\": false}"
    }

    private static func withheldChange(_ path: String, old: Data, newSize: Int) -> String {
        "{\"path\": \"\(path)\", \"status\": \"modified\", \"oldSize\": \(old.count), \"newSize\": \(newSize), "
            + "\"oldContent\": \"\(old.base64EncodedString())\", \"newContent\": \"\", \"truncated\": true}"
    }
}
#endif

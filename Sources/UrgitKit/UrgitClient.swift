import AeroKit
import Foundation

public struct UrgitClient: Sendable {
    private let access: any ShipAccess

    public init(_ access: any ShipAccess) {
        self.access = access
    }

    public func repositories() async throws -> [Repository] {
        try Repository.decodeList(try await fetch(Routes.repositories()))
    }

    public func repository(_ name: RepositoryName) async throws -> Repository {
        try Repository.decode(try await fetch(Routes.repository(name)))
    }

    public func files(_ repo: RepositoryName, at revision: GitRevision? = nil) async throws -> FileListing {
        try FileListing.decode(try await fetch(Routes.files(repo, revision)))
    }

    public func file(_ repo: RepositoryName, _ path: FilePath, at revision: Revision? = nil) async throws -> FileContent {
        try FileContent.decode(try await fetch(Routes.file(repo, path, revision)))
    }

    public func fileHistory(_ repo: RepositoryName, _ path: FilePath, at revision: GitRevision? = nil) async throws -> FileHistory {
        try FileHistory.decode(try await fetch(Routes.fileHistory(repo, path, revision)))
    }

    public func blame(_ repo: RepositoryName, _ path: FilePath, at revision: Revision? = nil) async throws -> Blame {
        try Blame.decode(try await fetch(Routes.blame(repo, path, revision)))
    }

    public func commits(_ repo: RepositoryName, at revision: GitRevision? = nil) async throws -> CommitPage {
        try await commits(CommitCursor(repository: repo, revision: revision, offset: 0))
    }

    public func commits(_ cursor: CommitCursor) async throws -> CommitPage {
        try CommitPage.decode(try await fetch(Routes.commits(cursor)), repository: cursor.repository, revision: cursor.revision)
    }

    public func commit(_ repo: RepositoryName, _ id: CommitID) async throws -> CommitDetail {
        let detail = try CommitDetail.decode(try await fetch(Routes.commit(repo, id)))
        guard detail.commit.id == id else {
            throw UrgitError.wrongCommit(requested: id, received: detail.commit.id)
        }
        return detail
    }

    public func compare(_ repo: RepositoryName, base: GitRevision, head: GitRevision) async throws -> Comparison {
        try Comparison.decode(try await fetch(Routes.compare(repo, base: base, head: head)))
    }

    public func search(_ repo: RepositoryName, _ query: SearchQuery, at revision: GitRevision? = nil) async throws -> SearchResults {
        try SearchResults.decode(try await fetch(Routes.search(repo, query, revision)))
    }

    public func deskSync(_ repo: RepositoryName) async throws -> DeskSync {
        try DeskSync.decode(try await fetch(Routes.deskSync(repo)))
    }

    public func activity() async throws -> AsyncThrowingStream<ActivitySnapshot, any Error> {
        let subscription = try await access.subscribe(app: try Term("urgit"), path: try ShipPath("/peer/activity"), ship: nil)
        let (stream, continuation) = AsyncThrowingStream<ActivitySnapshot, any Error>.makeStream()
        let reader = Task {
            do {
                for try await event in subscription.events {
                    switch event {
                    case let .fact(_, json, mark):
                        continuation.yield(try ActivitySnapshot.decode(fact: json, mark: mark))
                    case .kick:
                        continuation.finish()
                        return
                    case .pokeAck, .watchAck, .interrupted:
                        continue
                    }
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in reader.cancel() }
        return stream
    }

    private func fetch(_ route: ShipRoute) async throws -> WireCursor {
        try Self.cursor(for: try await access.request(.get, route: route))
    }

    static func cursor(for response: ShipResponse) throws(UrgitError) -> WireCursor {
        let json = try? JSONValue.parse(response.body)
        guard (200..<300).contains(response.status) else {
            if case let .object(fields)? = json, case let .string(message)? = fields["error"] {
                throw UrgitError.rejected(status: response.status, message: message)
            }
            throw UrgitError.unexpectedStatus(response.status)
        }
        guard let json else {
            throw UrgitError.malformed(status: response.status, path: "$", reason: "body is not JSON")
        }
        return WireCursor(json, status: response.status)
    }
}

enum Routes {
    static let pageLimit = 50
    static let offsetLimit = 10_000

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

    static func fileHistory(_ name: RepositoryName, _ path: FilePath, _ revision: GitRevision?) throws -> ShipRoute {
        try withRef(repository(name, ["file-history"] + path.segments), revision?.wire)
    }

    static func blame(_ name: RepositoryName, _ path: FilePath, _ revision: Revision?) throws -> ShipRoute {
        try withRef(repository(name, ["file-blame"] + path.segments), revision?.wire)
    }

    static func commits(_ cursor: CommitCursor) throws -> ShipRoute {
        try withRef(repository(cursor.repository, ["commits"]), cursor.revision?.wire)
            .adding(query: "offset", HoonDecimal.format(cursor.offset))
            .adding(query: "limit", HoonDecimal.format(pageLimit))
    }

    static func commit(_ name: RepositoryName, _ id: CommitID) throws -> ShipRoute {
        try repository(name, ["commit", id.pathSegment])
    }

    static func compare(_ name: RepositoryName, base: GitRevision, head: GitRevision) throws -> ShipRoute {
        try repository(name, ["compare"]).adding(query: "base", base.wire).adding(query: "head", head.wire)
    }

    static func search(_ name: RepositoryName, _ query: SearchQuery, _ revision: GitRevision?) throws -> ShipRoute {
        try withRef(repository(name, ["search"]).adding(query: "q", query.text), revision?.wire)
    }

    static func deskSync(_ name: RepositoryName) throws -> ShipRoute {
        try repository(name, ["clay", "status"])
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

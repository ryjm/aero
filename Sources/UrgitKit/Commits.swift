import Foundation

public struct GitTime: Hashable, Sendable {
    public let instant: Date
    public let utcOffsetSeconds: Int
}

public struct Signature: Hashable, Sendable {
    public let name: String
    public let email: String
    public let when: GitTime?
}

public struct GitCommit: Hashable, Sendable {
    public let oid: GitOID
    public let parents: [GitOID]
    public let subject: String
    public let author: Signature?
    public let committer: Signature?
}

public struct ClayCommit: Hashable, Sendable {
    public let revision: ClayRevision
    public let subject: String
    public let author: Signature
    public let tako: String
    public let timestamp: Date
    public let mapped: Mapped?

    public struct Mapped: Hashable, Sendable {
        public let commit: GitOID
        public let direction: Direction

        public enum Direction: String, Hashable, Sendable {
            case clayToGit = "clay-to-git"
            case gitToClay = "git-to-clay"
        }
    }

    public var parent: ClayRevision? {
        ClayRevision(revision.number - 1)
    }
}

public enum CommitSummary: Hashable, Sendable {
    case git(GitCommit)
    case clay(ClayCommit)

    public var id: CommitID {
        switch self {
        case let .git(commit): return .git(commit.oid)
        case let .clay(commit): return .clay(commit.revision)
        }
    }

    public var parents: [CommitID] {
        switch self {
        case let .git(commit): return commit.parents.map(CommitID.git)
        case let .clay(commit): return commit.parent.map { [CommitID.clay($0)] } ?? []
        }
    }

    public var subject: String {
        switch self {
        case let .git(commit): return commit.subject
        case let .clay(commit): return commit.subject
        }
    }

    public var author: Signature? {
        switch self {
        case let .git(commit): return commit.author
        case let .clay(commit): return commit.author
        }
    }

    public var committer: Signature? {
        switch self {
        case let .git(commit): return commit.committer
        case let .clay(commit): return commit.author
        }
    }
}

public enum HistoryCount: Hashable, Sendable {
    case exact(Int)
    case atLeast(Int)
}

public struct CommitCursor: Hashable, Sendable {
    let repository: RepositoryName
    let revision: GitRevision?
    let offset: Int
}

public struct CommitPage: Hashable, Sendable {
    public enum Next: Hashable, Sendable {
        case cursor(CommitCursor)
        case end
        case capped
    }

    public let commits: [CommitSummary]
    public let offset: Int
    public let total: HistoryCount
    public let next: Next
}

public struct CommitDetail: Hashable, Sendable {
    public let commit: CommitSummary
    public let message: String
    public let tree: String
    public let changes: ChangeSet
}

extension GitTime {
    static func parse(timestamp: String, timezone: String) -> GitTime? {
        guard !timestamp.isEmpty, timestamp.allSatisfy(HoonDecimal.isDigit), let seconds = Int(timestamp) else { return nil }
        let zone = Array(timezone.utf8)
        guard zone.count == 5, zone[0] == UInt8(ascii: "+") || zone[0] == UInt8(ascii: "-"),
              let hours = Int(timezone.dropFirst().prefix(2)), let minutes = Int(timezone.suffix(2)),
              timezone.dropFirst().allSatisfy(HoonDecimal.isDigit)
        else {
            return nil
        }
        let magnitude = hours * 3600 + minutes * 60
        let offset = zone[0] == UInt8(ascii: "-") ? -magnitude : magnitude
        return GitTime(instant: Date(timeIntervalSince1970: TimeInterval(seconds)), utcOffsetSeconds: offset)
    }
}

extension Signature: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> Signature {
        let name = try cursor.field("name").string()
        let email = try cursor.field("email").string()
        let timestamp = try cursor.field("timestamp").string()
        let timezone = try cursor.field("timezone").string()
        return Signature(name: name, email: email, when: GitTime.parse(timestamp: timestamp, timezone: timezone))
    }
}

extension GitCommit: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> GitCommit {
        if let kind = try cursor.optionalField("kind") {
            throw kind.error("git history cannot carry a clay summary")
        }
        let oid = try cursor.field("oid").decode(GitOID.self)
        let parentCursor = try cursor.field("parent")
        let parent = try parentCursor.string()
        let parents = try cursor.field("parents").elements(of: GitOID.self)
        let subject = try cursor.field("subject").string()
        let author = try cursor.field("author").nullable(Signature.self)
        let committer = try cursor.field("committer").nullable(Signature.self)
        guard parent == (parents.first?.hex ?? "") else {
            throw parentCursor.error("parent must be the first of parents")
        }
        return GitCommit(oid: oid, parents: parents, subject: subject, author: author, committer: committer)
    }
}

extension ClayCommit: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> ClayCommit {
        let kindCursor = try cursor.field("kind")
        guard try kindCursor.string() == "clay" else {
            throw kindCursor.error("expected a clay summary")
        }
        let revision = try cursor.field("oid").clayRevisionRef()
        let parentCursor = try cursor.field("parent")
        let parent = try parentCursor.string()
        let parentsCursor = try cursor.field("parents")
        var parents: [ClayRevision] = []
        for element in try parentsCursor.array() {
            parents.append(try element.clayRevisionRef())
        }
        let subject = try cursor.field("subject").string()
        let author = try cursor.field("author").decode(Signature.self)
        _ = try cursor.field("committer").decode(Signature.self)
        let revisionCursor = try cursor.field("revision")
        guard try revisionCursor.count() == revision.number else {
            throw revisionCursor.error("revision does not match oid")
        }
        let tako = try cursor.field("tako").string()
        let timestamp = try cursor.field("timestampCase").hoonDate()
        let gitCommitCursor = try cursor.field("gitCommit")
        let gitCommit = try gitCommitCursor.optionalOID()
        let directionCursor = try cursor.field("direction")
        let direction = try directionCursor.string()
        let mapped: Mapped?
        switch (gitCommit, direction.isEmpty) {
        case (nil, true):
            mapped = nil
        case (nil, false):
            throw gitCommitCursor.error("direction is set but gitCommit is empty")
        case (.some, true):
            throw directionCursor.error("gitCommit is set but direction is empty")
        case let (.some(commit), false):
            guard let known = Mapped.Direction(rawValue: direction) else {
                throw directionCursor.error("unknown direction")
            }
            mapped = Mapped(commit: commit, direction: known)
        }
        let previous = ClayRevision(revision.number - 1)
        guard parents == (previous.map { [$0] } ?? []) else {
            throw parentsCursor.error("parents must be the previous revision")
        }
        guard parent == (previous.map { "r\($0.number)" } ?? "") else {
            throw parentCursor.error("parent must be the first of parents")
        }
        return ClayCommit(revision: revision, subject: subject, author: author, tako: tako, timestamp: timestamp, mapped: mapped)
    }
}

extension CommitPage {
    static func decode(_ cursor: WireCursor, repository: RepositoryName, revision: GitRevision?) throws(UrgitError) -> CommitPage {
        let kindCursor = try cursor.field("historyKind")
        let kind = try kindCursor.string()
        let total: HistoryCount
        let commits: [CommitSummary]
        switch kind {
        case "git":
            let count = try cursor.field("commitCount").count()
            let exact = try cursor.field("commitCountExact").bool()
            total = exact ? .exact(count) : .atLeast(count)
            commits = try cursor.field("commits").elements(of: GitCommit.self).map(CommitSummary.git)
        case "clay":
            total = .exact(try cursor.field("revisionCount").count())
            commits = try cursor.field("commits").elements(of: ClayCommit.self).map(CommitSummary.clay)
        default:
            throw kindCursor.error("unknown historyKind")
        }
        let offset = try cursor.field("offset").count()
        let nextOffsetCursor = try cursor.field("nextOffset")
        let nextOffset = try nextOffsetCursor.count()
        let hasMore = try cursor.field("hasMore").bool()
        guard nextOffset - offset == commits.count else {
            throw nextOffsetCursor.error("nextOffset must equal offset plus the number of commits")
        }
        let next: Next
        if !hasMore {
            next = .end
        } else if nextOffset <= Routes.offsetLimit {
            next = .cursor(CommitCursor(repository: repository, revision: revision, offset: nextOffset))
        } else {
            next = .capped
        }
        return CommitPage(commits: commits, offset: offset, total: total, next: next)
    }
}

extension CommitDetail {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> CommitDetail {
        let commitCursor = try cursor.field("commit")
        let commit: CommitSummary
        let requiresTruncatedFlag: Bool
        if let kindCursor = try cursor.optionalField("historyKind") {
            guard try kindCursor.string() == "clay" else {
                throw kindCursor.error("unknown historyKind")
            }
            commit = .clay(try commitCursor.decode(ClayCommit.self))
            requiresTruncatedFlag = true
        } else {
            commit = .git(try commitCursor.decode(GitCommit.self))
            requiresTruncatedFlag = false
        }
        let tree = try cursor.field("tree").string()
        let message = try cursor.field("message").string()
        let changes = try ChangeSet.decode(cursor, requiresTruncatedFlag: requiresTruncatedFlag)
        return CommitDetail(commit: commit, message: message, tree: tree, changes: changes)
    }
}

import AeroKit
import Foundation

public struct RefEntry: Hashable, Sendable {
    public let name: RefName
    public let object: GitOID
    public let commit: GitOID
    public let clayRevision: ClayRevision?

    public var isAnnotatedTag: Bool {
        object != commit
    }
}

public enum DeskBinding: Hashable, Sendable {
    case unbound
    case bound(desk: Term, branch: RefName, lastClay: ClayRevision?, lastGit: GitOID?)
}

public enum Visibility: Hashable, Sendable {
    case `public`
    case `private`
}

public enum PullState: String, Hashable, Sendable {
    case open
    case merged
    case closed
}

public enum IssueState: String, Hashable, Sendable {
    case open
    case closed
}

public struct PullSource: Hashable, Sendable {
    public let ship: Ship
    public let repository: String
    public let ref: RefName
}

public struct PeerOrigin: Hashable, Sendable {
    public let ship: Ship
    public let repository: RepositoryName
}

public struct GitHubOrigin: Hashable, Sendable {
    public let owner: String
    public let repository: String
}

public struct PullSummary: Hashable, Sendable {
    public let number: ItemNumber
    public let title: String
    public let state: PullState
    public let source: PullSource
    public let target: RefName
    public let head: GitOID
    public let base: GitOID
    public let commentCount: Int
}

public struct IssueSummary: Hashable, Sendable {
    public let number: ItemNumber
    public let author: Ship
    public let title: String
    public let state: IssueState
    public let labels: Set<String>
    public let assignees: Set<Ship>
    public let created: Date
    public let updated: Date
    public let commentCount: Int
}

public struct ReleaseSummary: Hashable, Sendable {
    public let tag: String
    public let title: String
    public let author: Ship
    public let created: Date
}

public struct Repository: Hashable, Sendable {
    public let name: RepositoryName
    public let owner: Ship
    public let description: String
    public let visibility: Visibility
    public let head: RefName
    public let refs: [RefEntry]
    public let protectedRefs: Set<RefName>
    public let fileCount: Int
    public let history: HistoryCount
    public let writeTokenSet: Bool
    public let writers: Set<Ship>
    public let readers: Set<Ship>
    public let pulls: [PullSummary]
    public let issues: [IssueSummary]
    public let releases: [ReleaseSummary]
    public let binding: DeskBinding
    public let peerOrigin: PeerOrigin?
    public let githubOrigin: GitHubOrigin?

    public var branches: [RefEntry] {
        refs.filter { $0.name.kind == .branch }
    }

    public var tags: [RefEntry] {
        refs.filter { $0.name.kind == .tag }
    }

    public var headCommit: GitOID? {
        refs.first { $0.name == head }?.commit
    }
}

extension RefEntry: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> RefEntry {
        let name = try cursor.field("name").decode(RefName.self)
        let object = try cursor.field("oid").decode(GitOID.self)
        let commit = try cursor.field("targetOid").decode(GitOID.self)
        let clayRevision = try cursor.field("clayRevision").clayRevisionCount()
        return RefEntry(name: name, object: object, commit: commit, clayRevision: clayRevision)
    }
}

extension DeskBinding: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> DeskBinding {
        guard try cursor.field("bound").bool() else { return .unbound }
        let desk = try cursor.field("desk").decode(Term.self)
        let branch = try cursor.field("branch").decode(RefName.self)
        let lastClayCursor = try cursor.field("lastClay")
        let lastClayText = try lastClayCursor.string()
        let lastClay: ClayRevision?
        if lastClayText.isEmpty || lastClayText == "0" {
            lastClay = nil
        } else {
            guard let number = HoonDecimal.parse(lastClayText), let revision = ClayRevision(number) else {
                throw lastClayCursor.error("expected @ud clay revision")
            }
            lastClay = revision
        }
        let lastGit = try cursor.field("lastGit").optionalOID()
        return .bound(desk: desk, branch: branch, lastClay: lastClay, lastGit: lastGit)
    }
}

extension PullSummary: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> PullSummary {
        let number = try cursor.field("number").decode(ItemNumber.self)
        let ship = try cursor.field("sourceShip").decode(Ship.self)
        let repository = try cursor.field("sourceRepository").string()
        let ref = try cursor.field("sourceRef").decode(RefName.self)
        let target = try cursor.field("targetRef").decode(RefName.self)
        let title = try cursor.field("title").string()
        let state = try cursor.field("state").rawValue(PullState.self)
        let head = try cursor.field("head").decode(GitOID.self)
        let base = try cursor.field("base").decode(GitOID.self)
        let commentCount = try cursor.field("commentCount").count()
        return PullSummary(
            number: number,
            title: title,
            state: state,
            source: PullSource(ship: ship, repository: repository, ref: ref),
            target: target,
            head: head,
            base: base,
            commentCount: commentCount
        )
    }
}

extension IssueSummary: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> IssueSummary {
        let number = try cursor.field("number").decode(ItemNumber.self)
        let author = try cursor.field("author").decode(Ship.self)
        let title = try cursor.field("title").string()
        let state = try cursor.field("state").rawValue(IssueState.self)
        let labels = Set(try cursor.field("labels").strings())
        let assignees = Set(try cursor.field("assignees").elements(of: Ship.self))
        let created = try cursor.field("created").hoonDate()
        let updated = try cursor.field("updated").hoonDate()
        let commentCount = try cursor.field("commentCount").count()
        return IssueSummary(
            number: number,
            author: author,
            title: title,
            state: state,
            labels: labels,
            assignees: assignees,
            created: created,
            updated: updated,
            commentCount: commentCount
        )
    }
}

extension ReleaseSummary: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> ReleaseSummary {
        let tag = try cursor.field("tag").string()
        let title = try cursor.field("title").string()
        let author = try cursor.field("author").decode(Ship.self)
        let created = try cursor.field("created").hoonDate()
        return ReleaseSummary(tag: tag, title: title, author: author, created: created)
    }
}

extension PeerOrigin: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> PeerOrigin {
        let ship = try cursor.field("ship").decode(Ship.self)
        let repository = try cursor.field("repository").decode(RepositoryName.self)
        return PeerOrigin(ship: ship, repository: repository)
    }
}

extension GitHubOrigin: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> GitHubOrigin {
        let owner = try cursor.field("owner").string()
        let repository = try cursor.field("repository").string()
        return GitHubOrigin(owner: owner, repository: repository)
    }
}

extension Repository: WireDecodable {
    static func decodeList(_ cursor: WireCursor) throws(UrgitError) -> [Repository] {
        var repositories: [Repository] = []
        for element in try cursor.field("repositories").array() {
            guard RepositoryName(try element.field("name").string()) != nil else { continue }
            repositories.append(try Repository.decode(element))
        }
        return repositories.sorted { $0.name < $1.name }
    }

    static func decode(_ cursor: WireCursor) throws(UrgitError) -> Repository {
        let name = try cursor.field("name").decode(RepositoryName.self)
        let owner = try cursor.field("owner").decode(Ship.self)
        let description = try cursor.field("description").string()
        let visibility: Visibility = try cursor.field("publicRead").bool() ? .public : .private
        let head = try cursor.field("head").decode(RefName.self)
        let refs = try cursor.field("refs").elements(of: RefEntry.self).sorted { $0.name < $1.name }
        let protectedRefs = Set(try cursor.field("protectedRefs").elements(of: RefName.self))
        let fileCount = try cursor.field("fileCount").count()
        let commitCount = try cursor.field("commitCount").count()
        let exact = try cursor.field("commitCountExact").bool()
        let branchCountCursor = try cursor.field("branchCount")
        let branchCount = try branchCountCursor.count()
        let tagCountCursor = try cursor.field("tagCount")
        let tagCount = try tagCountCursor.count()
        let writeTokenSet = try cursor.field("writeTokenSet").bool()
        let writers = Set(try cursor.field("writers").elements(of: Ship.self))
        let readers = Set(try cursor.field("readers").elements(of: Ship.self))
        let pulls = try cursor.field("pullRequests").elements(of: PullSummary.self)
        let issues = try cursor.field("nativeIssues").elements(of: IssueSummary.self)
        let releases = try cursor.field("releases").elements(of: ReleaseSummary.self).sorted { precedesByBytes($0.tag, $1.tag) }
        let binding = try cursor.field("binding").decode(DeskBinding.self)
        let peerOrigin = try cursor.field("peerOrigin").nullable(PeerOrigin.self)
        let githubOrigin = try cursor.field("githubOrigin").nullable(GitHubOrigin.self)
        guard branchCount == refs.filter({ $0.name.kind == .branch }).count else {
            throw branchCountCursor.error("branchCount does not match refs")
        }
        guard tagCount == refs.filter({ $0.name.kind == .tag }).count else {
            throw tagCountCursor.error("tagCount does not match refs")
        }
        return Repository(
            name: name,
            owner: owner,
            description: description,
            visibility: visibility,
            head: head,
            refs: refs,
            protectedRefs: protectedRefs,
            fileCount: fileCount,
            history: exact ? .exact(commitCount) : .atLeast(commitCount),
            writeTokenSet: writeTokenSet,
            writers: writers,
            readers: readers,
            pulls: pulls,
            issues: issues,
            releases: releases,
            binding: binding,
            peerOrigin: peerOrigin,
            githubOrigin: githubOrigin
        )
    }
}

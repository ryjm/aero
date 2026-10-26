import AeroKit

public enum SyncRelation: String, Hashable, Sendable {
    case inSync = "in-sync"
    case gitAhead = "git-ahead"
    case clayAhead = "clay-ahead"
    case diverged
    case unmapped
}

public struct DeskSyncStatus: Hashable, Sendable {
    public let desk: Term
    public let branch: RefName
    public let relation: SyncRelation
    public let contentsMatch: Bool
    public let clayRevision: ClayRevision?
    public let branchCommit: GitOID?
    public let mappedRevision: ClayRevision?
    public let mappedCommit: GitOID?
    public let canApply: Bool
    public let canPublish: Bool
}

public enum DeskSync: Hashable, Sendable {
    case unbound
    case bound(DeskSyncStatus)
}

extension DeskSync {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> DeskSync {
        let bound = try cursor.field("bound").bool()
        let relationCursor = try cursor.field("relation")
        let relationText = try relationCursor.string()
        guard bound else {
            guard relationText == "unbound" else {
                throw relationCursor.error("unbound status must report relation unbound")
            }
            return .unbound
        }
        guard let relation = SyncRelation(rawValue: relationText) else {
            throw relationCursor.error("unknown relation")
        }
        let desk = try cursor.field("desk").decode(Term.self)
        let branch = try cursor.field("branch").decode(RefName.self)
        let contentsMatch = try cursor.field("contentsMatch").bool()
        let canonicalCursor = try cursor.field("canonicalDifference")
        guard try canonicalCursor.bool() == (relation == .inSync && !contentsMatch) else {
            throw canonicalCursor.error("canonicalDifference disagrees with relation and contentsMatch")
        }
        let clayRevision = try cursor.field("clayRevision").clayRevisionCount()
        let branchCommit = try cursor.field("branchCommit").optionalOID()
        let mappedRevision = try cursor.field("mappedRevision").clayRevisionCount()
        let mappedCommit = try cursor.field("mappedCommit").optionalOID()
        let canApply = try cursor.field("canApply").bool()
        let canPublish = try cursor.field("canPublish").bool()
        return .bound(DeskSyncStatus(
            desk: desk,
            branch: branch,
            relation: relation,
            contentsMatch: contentsMatch,
            clayRevision: clayRevision,
            branchCommit: branchCommit,
            mappedRevision: mappedRevision,
            mappedCommit: mappedCommit,
            canApply: canApply,
            canPublish: canPublish
        ))
    }
}

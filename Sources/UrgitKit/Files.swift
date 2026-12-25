import Foundation

public struct FileEntry: Hashable, Sendable {
    public let path: FilePath
    public let size: Int
    public let lastCommit: GitCommit?
}

public struct FileListing: Hashable, Sendable {
    public let commit: GitOID
    public let files: [FileEntry]
}

public struct FileContent: Hashable, Sendable {
    public let path: FilePath
    public let blob: Blob
}

public enum FilePresence: Hashable, Sendable {
    case present(byteCount: Int)
    case absent
}

public struct FileRevision: Hashable, Sendable {
    public let id: CommitID
    public let parent: CommitID?
    public let subject: String
    public let author: Signature?
    public let presence: FilePresence
}

public struct FileHistory: Hashable, Sendable {
    public let path: FilePath
    public let revisions: [FileRevision]
}

public struct BlameRun: Hashable, Sendable {
    public let lines: ClosedRange<Int>
    public let source: Int
}

public struct Blame: Hashable, Sendable {
    public let sources: [CommitSummary]
    public let runs: [BlameRun]
    public let lineCount: Int
    public let isComplete: Bool

    public func source(ofLine line: Int) -> CommitSummary? {
        guard let run = runs.first(where: { $0.lines.contains(line) }), sources.indices.contains(run.source) else {
            return nil
        }
        return sources[run.source]
    }
}

public struct SearchMatch: Hashable, Sendable {
    public let path: FilePath
    public let line: Int
    public let byteColumn: Int
    public let preview: String
    public let previewByteOffset: Int
}

public struct SearchResults: Hashable, Sendable {
    public let matches: [SearchMatch]
    public let filesScanned: Int
    public let isComplete: Bool
}

extension FileListing {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> FileListing {
        let commit = try cursor.field("commit").decode(GitOID.self)
        var files: [FileEntry] = []
        var filePaths: Set<DirectoryPath> = []
        var directoryPaths: Set<DirectoryPath> = []
        for entry in try cursor.field("files").array() {
            let pathCursor = try entry.field("path")
            let path = try pathCursor.decode(FilePath.self)
            let size = try entry.field("size").count()
            let lastCommit = try entry.field("lastCommit").nullable(GitCommit.self)
            let whole = DirectoryPath(validated: path.segments)
            guard filePaths.insert(whole).inserted else {
                throw pathCursor.error("duplicate path")
            }
            guard !directoryPaths.contains(whole) else {
                throw pathCursor.error("path is both a file and a directory")
            }
            for end in (1..<path.segments.count).reversed() {
                let prefix = DirectoryPath(validated: Array(path.segments[..<end]))
                guard !filePaths.contains(prefix) else {
                    throw pathCursor.error("path is both a file and a directory")
                }
                guard directoryPaths.insert(prefix).inserted else { break }
            }
            files.append(FileEntry(path: path, size: size, lastCommit: lastCommit))
        }
        return FileListing(commit: commit, files: files)
    }
}

extension FileContent {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> FileContent {
        let path = try cursor.field("path").decode(FilePath.self)
        let size = try cursor.field("size").count()
        let encodingCursor = try cursor.field("encoding")
        guard try encodingCursor.string() == "base64" else {
            throw encodingCursor.error("expected base64 encoding")
        }
        let contentCursor = try cursor.field("content")
        let data = try contentCursor.base64()
        guard data.count == size else {
            throw contentCursor.error("decoded \(data.count) bytes but size is \(size)")
        }
        return FileContent(path: path, blob: Blob(data))
    }
}

extension FilePresence {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> FilePresence {
        let present = try cursor.field("present").bool()
        let sizeCursor = try cursor.field("size")
        let size = try sizeCursor.count()
        if present { return .present(byteCount: size) }
        guard size == 0 else { throw sizeCursor.error("absent file must have size 0") }
        return .absent
    }
}

extension FileHistory {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> FileHistory {
        let kindCursor = try cursor.optionalField("historyKind")
        let path = try cursor.field("path").decode(FilePath.self)
        let entries = try cursor.field("commits").array()
        var revisions: [FileRevision] = []
        if let kindCursor {
            guard try kindCursor.string() == "clay" else {
                throw kindCursor.error("unknown historyKind")
            }
            for entry in entries {
                let summary = try entry.decode(ClayCommit.self)
                let presence = try FilePresence.decode(entry)
                revisions.append(FileRevision(
                    id: .clay(summary.revision),
                    parent: summary.parent.map(CommitID.clay),
                    subject: summary.subject,
                    author: summary.author,
                    presence: presence
                ))
            }
        } else {
            for entry in entries {
                let oid = try entry.field("oid").decode(GitOID.self)
                let parent = try entry.field("parent").optionalOID()
                let subject = try entry.field("subject").string()
                let presence = try FilePresence.decode(entry)
                revisions.append(FileRevision(id: .git(oid), parent: parent.map(CommitID.git), subject: subject, author: nil, presence: presence))
            }
        }
        return FileHistory(path: path, revisions: revisions)
    }
}

extension Blame {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> Blame {
        let kindCursor = try cursor.field("historyKind")
        let kind = try kindCursor.string()
        let lineCountCursor = try cursor.field("lineCount")
        let lineCount = try lineCountCursor.count()
        let sourceCountCursor = try cursor.field("sourceCount")
        let sourceCount = try sourceCountCursor.count()
        let truncated = try cursor.field("truncated").bool()
        let sourcesCursor = try cursor.field("sources")
        let sources: [CommitSummary]
        switch kind {
        case "git":
            sources = try sourcesCursor.elements(of: GitCommit.self).map(CommitSummary.git)
        case "clay":
            sources = try sourcesCursor.elements(of: ClayCommit.self).map(CommitSummary.clay)
        default:
            throw kindCursor.error("unknown historyKind")
        }
        var runs: [BlameRun] = []
        var used: Set<Int> = []
        var lines = 0
        for (index, line) in try cursor.field("lines").array().enumerated() {
            let numberCursor = try line.field("line")
            let number = try numberCursor.count()
            guard number == index + 1 else {
                throw numberCursor.error("expected line \(index + 1)")
            }
            let sourceCursor = try line.field("source")
            let source = try sourceCursor.count()
            guard source < sources.count else {
                throw sourceCursor.error("source index out of range")
            }
            used.insert(source)
            lines = number
            if let last = runs.last, last.source == source {
                runs[runs.count - 1] = BlameRun(lines: last.lines.lowerBound...number, source: source)
            } else {
                runs.append(BlameRun(lines: number...number, source: source))
            }
        }
        guard lineCount == lines else {
            throw lineCountCursor.error("lineCount does not match lines")
        }
        guard sourceCount == sources.count else {
            throw sourceCountCursor.error("sourceCount does not match sources")
        }
        if let unused = sources.indices.first(where: { !used.contains($0) }) {
            throw sourcesCursor.error("source \(unused) is unused")
        }
        return Blame(sources: sources, runs: runs, lineCount: lineCount, isComplete: !truncated)
    }
}

extension SearchMatch: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> SearchMatch {
        let path = try cursor.field("path").decode(FilePath.self)
        let line = try cursor.field("line").count()
        let byteColumn = try cursor.field("column").count()
        let preview = try cursor.field("preview").string()
        let previewByteOffset = try cursor.field("previewOffset").count()
        return SearchMatch(path: path, line: line, byteColumn: byteColumn, preview: preview, previewByteOffset: previewByteOffset)
    }
}

extension SearchResults {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> SearchResults {
        let matchCountCursor = try cursor.field("matchCount")
        let matchCount = try matchCountCursor.count()
        let filesScanned = try cursor.field("filesScanned").count()
        let truncated = try cursor.field("truncated").bool()
        let matches = try cursor.field("results").elements(of: SearchMatch.self)
        guard matchCount == matches.count else {
            throw matchCountCursor.error("matchCount does not match results")
        }
        return SearchResults(matches: matches, filesScanned: filesScanned, isComplete: !truncated)
    }
}

import AeroKit
import Foundation

public struct FileTree: Hashable, Sendable {
    public indirect enum Node: Hashable, Sendable {
        case directory(Directory)
        case file(FileEntry)

        public var name: String {
            switch self {
            case let .directory(directory): return directory.name
            case let .file(file): return file.path.name
            }
        }

        public var lastCommit: GitCommit? {
            switch self {
            case let .directory(directory): return directory.lastCommit
            case let .file(file): return file.lastCommit
            }
        }
    }

    public struct Directory: Hashable, Sendable {
        public let name: String
        public let path: DirectoryPath
        public let children: [Node]
        public let fileCount: Int
        public let lastCommit: GitCommit?
    }

    public let commit: GitOID
    public let children: [Node]
    public let fileCount: Int
    public let lastCommit: GitCommit?

    public init(_ listing: FileListing) {
        let root = Builder()
        for entry in listing.files {
            var node = root
            for segment in entry.path.parent.segments {
                node = node.child(segment)
            }
            node.files.append(entry)
        }
        let frozen = root.freeze(path: .root)
        commit = listing.commit
        children = frozen.children
        fileCount = frozen.fileCount
        lastCommit = frozen.lastCommit
    }

    public func directory(at path: DirectoryPath) -> Directory? {
        guard !path.isRoot else { return nil }
        var nodes = children
        var found: Directory?
        for segment in path.segments {
            guard let directory = nodes.lazy.compactMap({ node -> Directory? in
                if case let .directory(directory) = node, matchesByBytes(directory.name, segment) { return directory }
                return nil
            }).first else { return nil }
            found = directory
            nodes = directory.children
        }
        return found
    }

    public func children(at path: DirectoryPath) -> [Node]? {
        path.isRoot ? children : directory(at: path)?.children
    }

    public func file(at path: FilePath) -> FileEntry? {
        guard let nodes = children(at: path.parent) else { return nil }
        for node in nodes {
            if case let .file(file) = node, file.path == path { return file }
        }
        return nil
    }

    static func precedes(_ a: String, _ b: String) -> Bool {
        var left = a.utf8.makeIterator()
        var right = b.utf8.makeIterator()
        while true {
            switch (left.next(), right.next()) {
            case (nil, nil): return precedesByBytes(a, b)
            case (nil, _): return true
            case (_, nil): return false
            case let (x?, y?):
                let foldedX = fold(x)
                let foldedY = fold(y)
                if foldedX != foldedY { return foldedX < foldedY }
            }
        }
    }

    static func newer(_ incumbent: GitCommit?, _ candidate: GitCommit?) -> GitCommit? {
        guard let candidate else { return incumbent }
        guard let incumbent else { return candidate }
        return prevails(candidate, over: incumbent) ? candidate : incumbent
    }

    private static func prevails(_ candidate: GitCommit, over incumbent: GitCommit) -> Bool {
        let committer = compare(candidate.committer?.when?.instant, incumbent.committer?.when?.instant)
        if committer != 0 { return committer > 0 }
        let author = compare(candidate.author?.when?.instant, incumbent.author?.when?.instant)
        if author != 0 { return author > 0 }
        return precedesByBytes(candidate.oid.hex, incumbent.oid.hex)
    }

    private static func compare(_ a: Date?, _ b: Date?) -> Int {
        switch (a, b) {
        case (nil, nil): return 0
        case (nil, _): return -1
        case (_, nil): return 1
        case let (x?, y?): return x < y ? -1 : (x > y ? 1 : 0)
        }
    }

    private static func fold(_ byte: UInt8) -> UInt8 {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) ? byte + 32 : byte
    }

    private final class Builder {
        var directories: [ByteKey<String>: Builder] = [:]
        var files: [FileEntry] = []

        func child(_ name: String) -> Builder {
            let key = ByteKey(name)
            if let existing = directories[key] { return existing }
            let created = Builder()
            directories[key] = created
            return created
        }

        func freeze(path: DirectoryPath) -> (children: [Node], fileCount: Int, lastCommit: GitCommit?) {
            var nodes: [Node] = []
            nodes.reserveCapacity(directories.count + files.count)
            var count = files.count
            var newest: GitCommit?
            for (name, builder) in directories.map({ ($0.key.text, $0.value) }).sorted(by: { FileTree.precedes($0.0, $1.0) }) {
                let childPath = DirectoryPath(validated: path.segments + [name])
                let frozen = builder.freeze(path: childPath)
                count += frozen.fileCount
                newest = FileTree.newer(newest, frozen.lastCommit)
                nodes.append(.directory(Directory(
                    name: name, path: childPath, children: frozen.children, fileCount: frozen.fileCount, lastCommit: frozen.lastCommit
                )))
            }
            for file in files.sorted(by: { FileTree.precedes($0.path.name, $1.path.name) }) {
                newest = FileTree.newer(newest, file.lastCommit)
                nodes.append(.file(file))
            }
            return (nodes, count, newest)
        }
    }
}

extension FileTree {
    public func readme(at path: DirectoryPath) -> FileEntry? {
        guard let nodes = children(at: path) else { return nil }
        var best: (rank: Int, entry: FileEntry)?
        for node in nodes {
            guard case let .file(entry) = node, let rank = Self.readmeRank(entry.path.name) else { continue }
            if best.map({ rank < $0.rank }) ?? true {
                best = (rank, entry)
            }
        }
        return best?.entry
    }

    static func readmeRank(_ name: String) -> Int? {
        let lowered = name.lowercased()
        if lowered == "readme" { return 2 }
        guard let dot = lowered.lastIndex(of: "."), lowered[..<dot] == "readme" else { return nil }
        switch lowered[lowered.index(after: dot)...] {
        case "md": return 0
        case "markdown": return 1
        case "txt": return 3
        default: return nil
        }
    }
}

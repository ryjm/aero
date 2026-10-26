import AeroKit
import Foundation
import UrgitKit

enum ForgeProblem: Equatable, Sendable {
    case gone(message: String)
    case rejected(message: String)
    case notUrgit(status: Int)
    case malformed(path: String)
    case transport
    case signedOut

    init(_ error: any Error) {
        switch error {
        case let UrgitError.rejected(status, message):
            self = status == 404 ? .gone(message: message) : .rejected(message: message)
        case let UrgitError.unexpectedStatus(status):
            self = .notUrgit(status: status)
        case let UrgitError.malformed(_, path, _):
            self = .malformed(path: path)
        case UrgitError.wrongCommit:
            self = .malformed(path: "$.commit")
        case AeroError.unauthorized:
            self = .signedOut
        default:
            self = .transport
        }
    }

    var title: String {
        switch self {
        case .gone: "Not found"
        case .rejected: "urgit refused the request"
        case .notUrgit: "urgit did not answer"
        case .malformed: "Unreadable reply"
        case .transport: "Ship unavailable"
        case .signedOut: "Sign in again"
        }
    }

    var message: String {
        switch self {
        case let .gone(message), let .rejected(message): message
        case let .notUrgit(status): "The ship answered with HTTP \(status) instead of urgit."
        case let .malformed(path): "Aero could not read the reply at \(path)."
        case .transport: "Check your connection and try again."
        case .signedOut: "Reconnect to your ship to continue."
        }
    }

    var offersWeb: Bool {
        switch self {
        case .notUrgit, .malformed: true
        case .gone, .rejected, .transport, .signedOut: false
        }
    }
}

enum Loadable<Value: Equatable & Sendable>: Equatable, Sendable {
    case loading
    case loaded(Value)
    case failed(ForgeProblem)
    case refreshing(Value)

    var value: Value? {
        switch self {
        case let .loaded(value), let .refreshing(value): value
        case .loading, .failed: nil
        }
    }
}

struct RepoCard: Equatable, Sendable, Identifiable {
    enum Listing: Equatable, Sendable {
        case pending
        case landed
        case unavailable
    }

    let repository: Repository
    let name: RepositoryName
    let description: String
    let visibility: Visibility
    let desk: Term?
    let branchCount: Int
    let head: RefName
    let listing: Listing
    let lastSubject: String?
    let lastWhen: Date?

    var id: RepositoryName { name }

    init(_ repository: Repository) {
        self.init(repository, listing: .pending, newest: nil)
    }

    init(_ repository: Repository, answer: Result<FileListing, any Error>) {
        switch answer {
        case let .success(listing):
            self.init(repository, listing: .landed, newest: FileTree(listing).lastCommit)
        case let .failure(error):
            if case .gone = ForgeProblem(error) {
                self.init(repository, listing: .unavailable, newest: nil)
            } else {
                self.init(repository, listing: .pending, newest: nil)
            }
        }
    }

    private init(_ repository: Repository, listing: Listing, newest: GitCommit?) {
        self.repository = repository
        name = repository.name
        description = repository.description
        visibility = repository.visibility
        if case let .bound(desk, _, _, _) = repository.binding {
            self.desk = desk
        } else {
            desk = nil
        }
        branchCount = repository.branches.count
        head = repository.head
        self.listing = listing
        lastSubject = newest?.subject
        lastWhen = newest.flatMap { $0.committer?.when?.instant ?? $0.author?.when?.instant }
    }
}

enum ReposState: Equatable, Sendable {
    case loading
    case empty
    case loaded([RepoCard])
    case failed(ForgeProblem)
    case refreshing([RepoCard])

    var cards: [RepoCard]? {
        switch self {
        case let .loaded(cards), let .refreshing(cards): cards
        case .loading, .empty, .failed: nil
        }
    }
}

enum ForgeTab: String, CaseIterable, Sendable {
    case code

    var title: String {
        switch self {
        case .code: "Code"
        }
    }
}

struct RepoState: Equatable, Sendable {
    let repository: Repository
    var revision: GitRevision
    var tab: ForgeTab = .code
    var tree: Loadable<FileTree> = .loading
}

enum FileDisplay: Equatable, Sendable {
    case text(lines: [String], omitted: Int)
    case binary(byteCount: Int)
    case tooLarge(byteCount: Int)
    case notLoaded

    static let lineCap = 20_000

    init(_ blob: Blob) {
        switch blob {
        case let .binary(data):
            self = .binary(byteCount: data.count)
        case let .text(text):
            self = Self.split(text)
        }
    }

    static func split(_ text: String) -> FileDisplay {
        var lines = text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map { slice -> String in
            let body = slice.last == 0x0D ? slice.dropLast() : slice[...]
            return String(decoding: body, as: UTF8.self)
        }
        if lines.last?.isEmpty == true {
            lines.removeLast()
        }
        let omitted = max(0, lines.count - lineCap)
        if omitted > 0 {
            lines.removeLast(omitted)
        }
        return .text(lines: lines, omitted: omitted)
    }
}

struct FileState: Equatable, Sendable {
    let path: FilePath
    let revision: GitRevision
    var body: Loadable<FileDisplay> = .loading
}

enum ForgeRoute: Equatable, Sendable {
    case repo(RepositoryName)
    case file(RepositoryName, FilePath)
}

struct ForgePath: Equatable, Sendable {
    private(set) var routes: [ForgeRoute] = []
    private(set) var directory: [String] = []

    var top: ForgeRoute? { routes.last }
    var isEmpty: Bool { routes.isEmpty }

    mutating func push(_ route: ForgeRoute) {
        if case .repo = route { directory = [] }
        routes.append(route)
    }

    mutating func enter(_ segment: String) {
        guard case .repo? = top else { return }
        directory.append(segment)
    }

    mutating func pop() {
        if case .repo? = top, !directory.isEmpty {
            directory.removeLast()
            return
        }
        guard !routes.isEmpty else { return }
        routes.removeLast()
        if routes.isEmpty { directory = [] }
    }

    var backTitle: String {
        switch top {
        case nil:
            return "Forge"
        case let .repo(name):
            if directory.count > 1 { return directory[directory.count - 2] }
            return directory.isEmpty ? "Forge" : name.value
        case let .file(name, _):
            return directory.last ?? name.value
        }
    }
}

struct ForgeScreenState: Equatable, Sendable {
    var repos: ReposState = .loading
    var repo: RepoState?
    var file: FileState?
    var path = ForgePath()
}

enum Age {
    static func describe(_ date: Date, from now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        guard seconds >= 60 else { return "now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours) h" }
        let days = hours / 24
        if days < 14 { return "\(days) d" }
        if days < 60 { return "\(days / 7) wk" }
        let months = days / 30
        if months < 24 { return "\(months) mo" }
        return "\(days / 365) yr"
    }
}

enum ByteSize {
    static func describe(_ count: Int) -> String {
        if count < 1024 { return "\(count) bytes" }
        if count < 1_048_576 { return "\(count / 1024) KB" }
        let tenths = count * 10 / 1_048_576
        return "\(tenths / 10).\(tenths % 10) MB"
    }
}

@MainActor enum ForgeLoader {
    static func repos(client: UrgitClient) async -> ReposState {
        do {
            let repositories = try await client.repositories()
            guard !repositories.isEmpty else { return .empty }
            return .loaded(repositories.map { RepoCard($0) })
        } catch {
            return .failed(ForgeProblem(error))
        }
    }

    static func upgrade(_ cards: [RepoCard], client: UrgitClient, update: @MainActor ([RepoCard]) -> Void) async {
        var cards = cards
        await withTaskGroup(of: (Int, Result<FileListing, any Error>).self) { group in
            var pending = cards.indices.filter { cards[$0].listing == .pending }.makeIterator()
            func enqueue(_ index: Int) {
                let name = cards[index].name
                let head = cards[index].head
                group.addTask {
                    guard !Task.isCancelled else { return (index, .failure(CancellationError())) }
                    do {
                        return (index, .success(try await client.files(name, at: .ref(head))))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            for _ in 0..<3 {
                if let index = pending.next() { enqueue(index) }
            }
            for await (index, listing) in group {
                if !Task.isCancelled, let following = pending.next() { enqueue(following) }
                guard !Task.isCancelled else { continue }
                cards[index] = RepoCard(cards[index].repository, answer: listing)
                update(cards)
            }
        }
    }

    static func tree(
        client: UrgitClient, repo: RepositoryName, at revision: GitRevision, update: @MainActor (Loadable<FileTree>) -> Void
    ) async {
        let loaded: Loadable<FileTree>
        do {
            loaded = .loaded(FileTree(try await client.files(repo, at: revision)))
        } catch {
            loaded = .failed(ForgeProblem(error))
        }
        guard !Task.isCancelled else { return }
        update(loaded)
    }

    static func file(
        client: UrgitClient, repo: RepositoryName, path: FilePath, at revision: GitRevision, update: @MainActor (Loadable<FileDisplay>) -> Void
    ) async {
        let loaded: Loadable<FileDisplay>
        do {
            loaded = .loaded(FileDisplay(try await client.file(repo, path, at: .git(revision)).blob))
        } catch {
            loaded = .failed(ForgeProblem(error))
        }
        guard !Task.isCancelled else { return }
        update(loaded)
    }
}

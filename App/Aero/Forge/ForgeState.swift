import AeroKit
import Foundation
import UrgitKit

enum ForgeProblem: Equatable, Sendable, Error {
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
    let owner: Ship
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
        owner = repository.owner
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
    case history

    var title: String {
        switch self {
        case .code: "Code"
        case .history: "History"
        }
    }
}

extension CommitID {
    var label: String {
        switch self {
        case let .git(oid): oid.short
        case let .clay(revision): "r\(revision.number)"
        }
    }
}

struct CommitRow: Equatable, Sendable, Identifiable {
    let id: CommitID
    let subject: String
    let author: String?
    let when: Date?
    let label: String
    let isMerge: Bool
    let mapped: ClayCommit.Mapped?
    let parents: [CommitID]
    let cell: CommitGraph<CommitID>.Row?

    init(_ summary: CommitSummary, cell: CommitGraph<CommitID>.Row? = nil) {
        id = summary.id
        subject = summary.subject
        author = summary.author?.name
        when = summary.committer?.when?.instant ?? summary.author?.when?.instant
        label = summary.id.label
        isMerge = summary.parents.count > 1
        if case let .clay(commit) = summary {
            mapped = commit.mapped
        } else {
            mapped = nil
        }
        parents = summary.parents
        self.cell = cell
    }

    var copyTitle: String {
        switch id {
        case .git: "Copy SHA"
        case .clay: "Copy revision"
        }
    }

    var copyText: String {
        switch id {
        case let .git(oid): oid.hex
        case .clay: label
        }
    }

    func refs(in repository: Repository) -> [CommitRef] {
        CommitRef.byCommit(in: repository)[id] ?? []
    }
}

enum CommitRef: Hashable, Sendable, Identifiable {
    case head
    case branch(String)
    case tag(String)

    var text: String {
        switch self {
        case .head: "HEAD"
        case let .branch(name), let .tag(name): name
        }
    }

    var spoken: String {
        switch self {
        case .head: "HEAD"
        case let .branch(name): "branch \(name)"
        case let .tag(name): "tag \(name)"
        }
    }

    var id: String {
        switch self {
        case .head: "head"
        case let .branch(name): "branch-\(name)"
        case let .tag(name): "tag-\(name)"
        }
    }

    static func byCommit(in repository: Repository) -> [CommitID: [CommitRef]] {
        var refs: [CommitID: [CommitRef]] = [:]
        if let head = repository.refs.first(where: { $0.name == repository.head }) {
            refs[.git(head.commit), default: []].append(.head)
        }
        for entry in repository.refs where entry.name.kind == .branch {
            refs[.git(entry.commit), default: []].append(.branch(entry.name.short))
        }
        for entry in repository.refs where entry.name.kind == .tag {
            refs[.git(entry.commit), default: []].append(.tag(entry.name.short))
        }
        return refs
    }
}

enum HistoryDay {
    static func title(for date: Date, now: Date, calendar: Calendar) -> String {
        let style = Date.FormatStyle(locale: calendar.locale ?? .autoupdatingCurrent, calendar: calendar, timeZone: calendar.timeZone)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case 0:
            return "Today"
        case 1:
            return "Yesterday"
        case 2...6:
            return date.formatted(style.weekday(.wide))
        default:
            if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
                return date.formatted(style.month(.abbreviated).day())
            }
            return date.formatted(style.month(.abbreviated).day().year())
        }
    }

    static func header(for row: CommitRow, after previous: CommitRow?, now: Date, calendar: Calendar) -> String? {
        guard let when = row.when else { return nil }
        if let earlier = previous?.when, calendar.isDate(earlier, inSameDayAs: when) { return nil }
        return title(for: when, now: now, calendar: calendar)
    }
}

enum AuthorGlyph {
    static let side = 5

    static func cells(for name: String) -> [Bool] {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in name.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        let half = (side + 1) / 2
        var bits = (0..<(side * half)).map { (hash >> UInt64($0 * 3 + 7)) & 1 == 1 }
        let center = (side / 2) * half + side / 2
        if !bits.contains(true) { bits[center] = true }
        if !bits.contains(false) { bits[center] = false }
        var cells: [Bool] = []
        cells.reserveCapacity(side * side)
        for row in 0..<side {
            for column in 0..<side {
                cells.append(bits[row * half + min(column, side - 1 - column)])
            }
        }
        return cells
    }
}

enum HistoryState: Equatable, Sendable {
    enum More: Equatable, Sendable {
        case end
        case capped(beyond: Int)
        case available(CommitCursor)
        case loading(CommitCursor)
        case failed(CommitCursor, ForgeProblem)

        init(_ next: CommitPage.Next, rows: Int) {
            switch next {
            case let .cursor(cursor): self = .available(cursor)
            case .end: self = .end
            case .capped: self = .capped(beyond: rows)
            }
        }
    }

    case idle
    case loading
    case empty
    case failed(ForgeProblem)
    case loaded(rows: [CommitRow], total: HistoryCount, more: More, frontier: CommitGraph<CommitID>.Frontier = CommitGraph<CommitID>.Frontier())

    static let laneLimit = 3

    init(_ page: CommitPage) {
        var graph = CommitGraph<CommitID>(laneLimit: Self.laneLimit)
        let rows = Self.layOut(page.commits, in: &graph)
        guard !rows.isEmpty else {
            self = .empty
            return
        }
        self = .loaded(rows: rows, total: page.total, more: More(page.next, rows: rows.count), frontier: graph.frontier)
    }

    enum Phase: Equatable, Sendable {
        case idle
        case loading
        case empty
        case failed
        case loaded
    }

    var phase: Phase {
        switch self {
        case .idle: .idle
        case .loading: .loading
        case .empty: .empty
        case .failed: .failed
        case .loaded: .loaded
        }
    }

    static func layOut(_ commits: [CommitSummary]) -> [CommitRow] {
        var graph = CommitGraph<CommitID>(laneLimit: laneLimit)
        return layOut(commits, in: &graph)
    }

    private static func layOut(_ commits: [CommitSummary], in graph: inout CommitGraph<CommitID>) -> [CommitRow] {
        let cells = graph.append(commits.map { CommitGraph<CommitID>.Entry(id: $0.id, parents: $0.parents) })
        return zip(commits, cells).map { CommitRow($0, cell: $1) }
    }

    var rows: [CommitRow]? {
        if case let .loaded(rows, _, _, _) = self { return rows }
        return nil
    }

    var loadingCursor: CommitCursor? {
        if case let .loaded(_, _, .loading(cursor), _) = self { return cursor }
        return nil
    }

    @discardableResult mutating func startMore() -> Bool {
        guard case let .loaded(rows, total, more, frontier) = self else { return false }
        switch more {
        case let .available(cursor), let .failed(cursor, _):
            self = .loaded(rows: rows, total: total, more: .loading(cursor), frontier: frontier)
            return true
        case .end, .capped, .loading:
            return false
        }
    }

    @discardableResult mutating func apply(_ result: Result<CommitPage, ForgeProblem>, from cursor: CommitCursor) -> Bool {
        guard case let .loaded(rows, total, .loading(loading), frontier) = self, loading == cursor else { return false }
        switch result {
        case let .success(page):
            var known = Set(rows.map(\.id))
            let fresh = page.commits.filter { known.insert($0.id).inserted }
            var graph = CommitGraph<CommitID>(continuing: frontier, laneLimit: Self.laneLimit)
            let merged = rows + Self.layOut(fresh, in: &graph)
            self = .loaded(rows: merged, total: page.total, more: More(page.next, rows: merged.count), frontier: graph.frontier)
        case let .failure(problem):
            self = .loaded(rows: rows, total: total, more: .failed(cursor, problem), frontier: frontier)
        }
        return true
    }
}

struct ReadmeDisplay: Equatable, Sendable {
    let path: FilePath
    let blocks: [MarkdownBlocks.Block]
    let truncated: Bool

    init?(path: FilePath, blob: Blob) {
        guard case let .text(text) = blob else { return nil }
        let parsed = MarkdownBlocks(text)
        guard !parsed.blocks.isEmpty else { return nil }
        self.path = path
        blocks = parsed.blocks
        truncated = parsed.truncated
    }
}

enum ReadmeState: Equatable, Sendable {
    case none
    case loading(FilePath)
    case loaded(ReadmeDisplay)
    case failed(FilePath, ForgeProblem)

    var path: FilePath? {
        switch self {
        case .none: nil
        case let .loading(path), let .failed(path, _): path
        case let .loaded(display): display.path
        }
    }

    var loadingPath: FilePath? {
        if case let .loading(path) = self { return path }
        return nil
    }
}

struct RefChoice: Equatable, Sendable, Identifiable {
    let name: RefName
    let isDefault: Bool
    let isCurrent: Bool

    var id: RefName { name }
}

struct RefList: Equatable, Sendable {
    let branches: [RefChoice]
    let tags: [RefChoice]

    static let searchAbove = 8

    init(_ repository: Repository, revision: GitRevision) {
        let current: RefName?
        if case let .ref(name) = revision {
            current = name
        } else {
            current = nil
        }
        func choice(_ entry: RefEntry) -> RefChoice {
            RefChoice(name: entry.name, isDefault: entry.name == repository.head, isCurrent: entry.name == current)
        }
        let branches = repository.branches.map(choice)
        self.branches = branches.filter(\.isDefault) + branches.filter { !$0.isDefault }
        tags = repository.tags.map(choice).sorted { $1.name < $0.name }
    }

    private init(branches: [RefChoice], tags: [RefChoice]) {
        self.branches = branches
        self.tags = tags
    }

    var count: Int { branches.count + tags.count }
    var isEmpty: Bool { count == 0 }
    var needsSearch: Bool { count > Self.searchAbove }

    func filtered(_ query: String) -> RefList {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return self }
        return RefList(
            branches: branches.filter { $0.name.short.lowercased().contains(needle) },
            tags: tags.filter { $0.name.short.lowercased().contains(needle) }
        )
    }
}

struct RepoState: Equatable, Sendable {
    let repository: Repository
    var revision: GitRevision
    var tab: ForgeTab = .code
    var directory: DirectoryPath = .root
    var tree: Loadable<FileTree> = .loading
    var history: HistoryState = .idle
    var readme: ReadmeState = .none
    var choosingRef = false

    var refs: RefList { RefList(repository, revision: revision) }

    var compared: (base: RefName, head: RefName)? {
        let list = refs
        let names = (list.branches + list.tags).map(\.name)
        let base = names.contains(repository.head) ? repository.head : names.first
        guard let base else { return nil }
        if case let .ref(current) = revision, current != base, names.contains(current) {
            return (base, current)
        }
        guard let head = names.first(where: { $0 != base }) else { return nil }
        return (base, head)
    }

    mutating func select(_ tab: ForgeTab) {
        self.tab = tab
        if tab == .history, history == .idle {
            history = .loading
        }
    }

    mutating func switchRef(_ ref: RefName) {
        choosingRef = false
        guard revision != .ref(ref) else { return }
        revision = .ref(ref)
        tree = .loading
        readme = .none
        history = tab == .history ? .loading : .idle
    }

    mutating func landHistory(_ loaded: HistoryState, for landed: GitRevision) {
        guard history == .loading, revision == landed else { return }
        history = loaded
    }

    mutating func land(_ loaded: Loadable<FileTree>) {
        tree = loaded
        if let tree = loaded.value, tree.children(at: directory) == nil {
            directory = .root
        }
        refreshReadme()
    }

    mutating func move(to target: DirectoryPath) {
        directory = target
        refreshReadme()
    }

    mutating func retryReadme() {
        if case let .failed(path, _) = readme {
            readme = .loading(path)
        }
    }

    private mutating func refreshReadme() {
        guard let tree = tree.value, let entry = tree.readme(at: directory) else {
            readme = .none
            return
        }
        if readme.path != entry.path {
            readme = .loading(entry.path)
        }
    }
}

struct HistoryLoadKey: Equatable {
    let route: ForgeRoute
    let revision: GitRevision
    let attempt: Int
    let phase: HistoryState.Phase
    let cursor: CommitCursor?

    init(route: ForgeRoute, revision: GitRevision, attempt: Int, history: HistoryState) {
        self.route = route
        self.revision = revision
        self.attempt = attempt
        phase = history.phase
        cursor = history.loadingCursor
    }
}

enum BlameState: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case off
        case loading
        case loaded
        case failed
    }

    case off
    case loading
    case loaded(BlameDisplay)
    case failed(ForgeProblem)

    var phase: Phase {
        switch self {
        case .off: .off
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }
}

struct BlameDisplay: Equatable, Sendable {
    enum Shown: Equatable, Sendable {
        case all
        case clippedAtCap(blamed: Int)
        case mismatched(blamed: Int, shown: Int)
    }

    struct Band: Equatable, Sendable, Identifiable {
        let lines: ClosedRange<Int>
        let commit: CommitRow
        let rank: Int

        var id: Int { lines.lowerBound }
    }

    let bands: [Band]
    let isComplete: Bool
    let shown: Shown

    init(_ blame: Blame, shownLines: Int, omitted: Int) {
        let rows = blame.sources.map { CommitRow($0) }
        let order = rows.indices.sorted { a, b in
            switch (rows[a].when, rows[b].when) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a < b
            }
        }
        var ranks = Array(repeating: 0, count: rows.count)
        for (position, index) in order.enumerated() {
            ranks[index] = position
        }
        bands = blame.runs.compactMap { run in
            guard rows.indices.contains(run.source), run.lines.lowerBound <= shownLines else { return nil }
            let lines = run.lines.lowerBound...min(run.lines.upperBound, shownLines)
            return Band(lines: lines, commit: rows[run.source], rank: ranks[run.source])
        }
        isComplete = blame.isComplete
        if blame.lineCount == shownLines + omitted {
            shown = omitted > 0 ? .clippedAtCap(blamed: blame.lineCount) : .all
        } else {
            shown = .mismatched(blamed: blame.lineCount, shown: shownLines)
        }
    }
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
            self = FileDisplay(TextLines(text))
        }
    }

    init(_ lines: TextLines) {
        var texts = lines.texts
        let omitted = max(0, texts.count - Self.lineCap)
        if omitted > 0 {
            texts.removeLast(omitted)
        }
        self = .text(lines: texts, omitted: omitted)
    }
}

struct FileState: Equatable, Sendable {
    let repository: RepositoryName
    let path: FilePath
    let revision: GitRevision
    var lastCommit: CommitRow?
    var body: Loadable<FileDisplay> = .loading
    var blame: BlameState = .off
    var highlight: ForgeHighlight?

    var canBlame: Bool {
        if case .text? = body.value { return true }
        return false
    }

    mutating func toggleBlame() {
        switch blame {
        case .off:
            if canBlame { blame = .loading }
        case .loading, .loaded, .failed:
            blame = .off
        }
    }

    mutating func retryBlame() {
        if case .failed = blame { blame = .loading }
    }

    mutating func reload() {
        body = .loading
        blame = .off
        highlight = nil
    }
}

enum DiffDisplay: Equatable, Sendable {
    case pending
    case patch(LineDiff.Patch)
    case identical(lineCount: Int)
    case endingsOnly(lineCount: Int)
    case binary(oldBytes: Int?, newBytes: Int?)
    case tooLarge(byteCount: Int)
    case notLoaded
    case exceeded(LineDiff.Exceeded, oldLineCount: Int, newLineCount: Int)

    init(_ outcome: LineDiff.Outcome, old: String, new: String) {
        switch outcome {
        case let .identical(lineCount): self = .identical(lineCount: lineCount)
        case let .endingsOnly(lineCount): self = .endingsOnly(lineCount: lineCount)
        case let .changed(patch): self = .patch(patch)
        case let .exceeded(exceeded):
            self = .exceeded(exceeded, oldLineCount: TextLines(old).lines.count, newLineCount: TextLines(new).lines.count)
        }
    }

    init(old: Body?, new: Body?) {
        let sides = [old, new].compactMap { $0 }
        if sides.contains(.notLoaded) {
            self = .notLoaded
        } else if sides.contains(where: \.isTooLarge) {
            self = .tooLarge(byteCount: sides.map(\.byteCount).max() ?? 0)
        } else if sides.contains(where: \.isBinary) {
            self = .binary(oldBytes: old?.inlineByteCount, newBytes: new?.inlineByteCount)
        } else {
            self = .pending
        }
    }
}

private extension Body {
    var byteCount: Int {
        switch self {
        case let .inline(blob): blob.byteCount
        case let .tooLarge(count): count
        case .notLoaded: 0
        }
    }

    var inlineByteCount: Int? {
        if case let .inline(blob) = self { return blob.byteCount }
        return nil
    }

    var text: String? {
        if case let .inline(.text(text)) = self { return text }
        return nil
    }

    var isBinary: Bool {
        if case .inline(.binary) = self { return true }
        return false
    }

    var isTooLarge: Bool {
        if case .tooLarge = self { return true }
        return false
    }
}

struct FileChangeRow: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable {
        case added
        case modified
        case deleted
    }

    let change: FileChange
    let kind: Kind
    var diff: DiffDisplay

    var id: FilePath { change.path }

    var counts: (added: Int, deleted: Int)? {
        if case let .patch(patch) = diff { return (added: patch.added, deleted: patch.deleted) }
        return nil
    }

    var texts: (old: String, new: String)? {
        switch change.kind {
        case let .added(new):
            guard let text = new.text else { return nil }
            return (old: "", new: text)
        case let .deleted(old):
            guard let text = old.text else { return nil }
            return (old: text, new: "")
        case let .modified(old, new):
            guard let before = old.text, let after = new.text else { return nil }
            return (old: before, new: after)
        }
    }

    init(_ change: FileChange) {
        self.change = change
        switch change.kind {
        case let .added(new):
            kind = .added
            diff = DiffDisplay(old: nil, new: new)
        case let .modified(old, new):
            kind = .modified
            diff = DiffDisplay(old: old, new: new)
        case let .deleted(old):
            kind = .deleted
            diff = DiffDisplay(old: old, new: nil)
        }
    }
}

struct CommitDisplay: Equatable, Sendable {
    let row: CommitRow
    let body: String
    let parents: [CommitID]
    var files: [FileChangeRow]
    let missing: Int

    init(_ detail: CommitDetail) {
        row = CommitRow(detail.commit)
        body = Self.body(of: detail.message, subject: detail.commit.subject)
        parents = detail.commit.parents
        files = detail.changes.items.map(FileChangeRow.init)
        missing = detail.changes.total - detail.changes.items.count
    }

    mutating func set(_ diff: DiffDisplay, at path: FilePath) {
        guard let index = files.firstIndex(where: { $0.id == path }) else { return }
        files[index].diff = diff
    }

    static func body(of message: String, subject: String) -> String {
        let trimmed = message.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let gap = trimmed.range(of: "\n\n") else {
            return trimmed == subject ? "" : trimmed
        }
        guard trimmed[..<gap.lowerBound] == subject else { return trimmed }
        return trimmed[gap.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct CommitState: Equatable, Sendable {
    let repository: RepositoryName
    let id: CommitID
    var detail: Loadable<CommitDisplay> = .loading
}

struct DiffState: Equatable, Sendable {
    let repository: RepositoryName
    let commit: CommitID
    let path: FilePath
}

enum ForgeRoute: Equatable, Sendable {
    case repo(RepositoryName)
    case file(RepositoryName, FilePath)
    case commit(RepositoryName, CommitID)
    case diff(RepositoryName, CommitID, FilePath)
    case branches(RepositoryName)
    case compare(RepositoryName)
}

enum ForgeLevel: Equatable, Sendable {
    case repo(RepoState)
    case file(FileState)
    case commit(CommitState)
    case diff(DiffState)
    case branches(BranchesState)
    case compare(CompareState)

    var route: ForgeRoute {
        switch self {
        case let .repo(repo): .repo(repo.repository.name)
        case let .file(file): .file(file.repository, file.path)
        case let .commit(commit): .commit(commit.repository, commit.id)
        case let .diff(diff): .diff(diff.repository, diff.commit, diff.path)
        case let .branches(branches): .branches(branches.repository.name)
        case let .compare(compare): .compare(compare.repository.name)
        }
    }

    var title: String {
        switch self {
        case let .repo(repo):
            repo.tab == .history ? repo.repository.name.value : (repo.directory.name ?? repo.repository.name.value)
        case let .file(file):
            file.path.name
        case let .commit(commit):
            commit.id.label
        case let .diff(diff):
            diff.path.name
        case .branches:
            "Branches"
        case .compare:
            "Compare"
        }
    }

    var repo: RepoState? {
        get {
            if case let .repo(state) = self { return state }
            return nil
        }
        set {
            if let newValue, case .repo = self { self = .repo(newValue) }
        }
    }

    var file: FileState? {
        get {
            if case let .file(state) = self { return state }
            return nil
        }
        set {
            if let newValue, case .file = self { self = .file(newValue) }
        }
    }

    var commit: CommitState? {
        get {
            if case let .commit(state) = self { return state }
            return nil
        }
        set {
            if let newValue, case .commit = self { self = .commit(newValue) }
        }
    }

    var diff: DiffState? {
        if case let .diff(state) = self { return state }
        return nil
    }

    var branches: BranchesState? {
        get {
            if case let .branches(state) = self { return state }
            return nil
        }
        set {
            if let newValue, case .branches = self { self = .branches(newValue) }
        }
    }

    var compare: CompareState? {
        get {
            if case let .compare(state) = self { return state }
            return nil
        }
        set {
            if let newValue, case .compare = self { self = .compare(newValue) }
        }
    }
}

struct ForgeStack: Equatable, Sendable {
    private(set) var levels: [ForgeLevel] = []

    var routes: [ForgeRoute] { levels.map(\.route) }
    var top: ForgeLevel? { levels.last }
    var isEmpty: Bool { levels.isEmpty }

    var backTitle: String {
        guard let top = levels.last else { return "Forge" }
        if case let .repo(repo) = top {
            guard let parent = Self.folderAbove(repo) else { return "Forge" }
            return parent.name ?? repo.repository.name.value
        }
        return levels.dropLast().last?.title ?? "Forge"
    }

    private static func folderAbove(_ repo: RepoState) -> DirectoryPath? {
        guard repo.tab == .code else { return nil }
        return repo.directory.parent
    }

    var repository: RepositoryName? { repo?.repository.name }
    var repo: RepoState? { levels.lazy.compactMap(\.repo).first }
    var file: FileState? { levels.lazy.compactMap(\.file).first }
    var commit: CommitState? { levels.lazy.compactMap(\.commit).first }
    var branches: BranchesState? { levels.lazy.compactMap(\.branches).first }
    var compare: CompareState? { levels.lazy.compactMap(\.compare).first }

    @discardableResult mutating func openRepo(_ repository: Repository, at revision: GitRevision) -> Bool {
        guard levels.isEmpty else { return false }
        levels.append(.repo(RepoState(repository: repository, revision: revision)))
        return true
    }

    @discardableResult mutating func enter(_ directory: DirectoryPath) -> Bool {
        guard case let .repo(repo)? = levels.last else { return false }
        var entered = repo
        entered.move(to: directory)
        levels[levels.count - 1] = .repo(entered)
        return true
    }

    @discardableResult mutating func openFile(_ path: FilePath) -> Bool {
        guard case let .repo(repo)? = levels.last else { return false }
        let last = repo.tree.value?.file(at: path)?.lastCommit.map { CommitRow(.git($0)) }
        levels.append(.file(FileState(repository: repo.repository.name, path: path, revision: repo.revision, lastCommit: last)))
        return true
    }

    @discardableResult mutating func openCommit(_ id: CommitID) -> Bool {
        switch levels.last {
        case let .repo(repo)?:
            levels.append(.commit(CommitState(repository: repo.repository.name, id: id)))
        case let .file(file)?:
            levels.append(.commit(CommitState(repository: file.repository, id: id)))
        case let .compare(compare)?:
            levels.append(.commit(CommitState(repository: compare.repository.name, id: id)))
        case .commit?, .diff?, .branches?, nil:
            return false
        }
        return true
    }

    @discardableResult mutating func openBranches() -> Bool {
        guard case let .repo(repo)? = levels.last else { return false }
        levels.append(.branches(BranchesState(repository: repo.repository)))
        return true
    }

    @discardableResult mutating func openCompare() -> Bool {
        guard case let .repo(repo)? = levels.last, let compared = repo.compared else { return false }
        levels.append(.compare(CompareState(repository: repo.repository, base: compared.base, head: compared.head)))
        return true
    }

    @discardableResult mutating func openCompare(base: RefName, head: RefName) -> Bool {
        guard case let .branches(branches)? = levels.last else { return false }
        levels.append(.compare(CompareState(repository: branches.repository, base: base, head: head)))
        return true
    }

    @discardableResult mutating func openDiff(_ path: FilePath) -> Bool {
        guard case let .commit(commit)? = levels.last, let display = commit.detail.value,
              display.files.contains(where: { $0.id == path })
        else {
            return false
        }
        levels.append(.diff(DiffState(repository: commit.repository, commit: commit.id, path: path)))
        return true
    }

    mutating func pop() {
        guard let top = levels.last else { return }
        if case let .repo(repo) = top, let parent = Self.folderAbove(repo) {
            var left = repo
            left.move(to: parent)
            levels[levels.count - 1] = .repo(left)
            return
        }
        levels.removeLast()
    }

    @discardableResult mutating func update(route: ForgeRoute, _ change: (inout ForgeLevel) -> Void) -> Bool {
        guard let index = levels.firstIndex(where: { $0.route == route }) else { return false }
        change(&levels[index])
        return true
    }
}

struct ForgeScreenState: Equatable, Sendable {
    var repos: ReposState = .loading
    var stack = ForgeStack()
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

    static func readme(
        client: UrgitClient, repo: RepositoryName, path: FilePath, at revision: GitRevision, update: @MainActor (ReadmeState) -> Void
    ) async {
        let loaded: ReadmeState
        do {
            let content = try await client.file(repo, path, at: .git(revision))
            if let display = ReadmeDisplay(path: path, blob: content.blob) {
                loaded = .loaded(display)
            } else {
                loaded = .none
            }
        } catch {
            loaded = .failed(path, ForgeProblem(error))
        }
        guard !Task.isCancelled else { return }
        update(loaded)
    }

    static func history(
        client: UrgitClient, repo: RepositoryName, at revision: GitRevision, update: @MainActor (HistoryState) -> Void
    ) async {
        let loaded: HistoryState
        do {
            loaded = HistoryState(try await client.commits(repo, at: revision))
        } catch {
            loaded = .failed(ForgeProblem(error))
        }
        guard !Task.isCancelled else { return }
        update(loaded)
    }

    static func more(client: UrgitClient, cursor: CommitCursor, update: @MainActor (Result<CommitPage, ForgeProblem>) -> Void) async {
        let result: Result<CommitPage, ForgeProblem>
        do {
            result = .success(try await client.commits(cursor))
        } catch {
            result = .failure(ForgeProblem(error))
        }
        guard !Task.isCancelled else { return }
        update(result)
    }

    static func commit(
        client: UrgitClient, repo: RepositoryName, id: CommitID, update: @MainActor (Loadable<CommitDisplay>) -> Void
    ) async {
        let loaded: Loadable<CommitDisplay>
        do {
            loaded = .loaded(CommitDisplay(try await client.commit(repo, id)))
        } catch {
            loaded = .failed(ForgeProblem(error))
        }
        guard !Task.isCancelled else { return }
        update(loaded)
    }

    nonisolated static func diffs(
        _ files: [FileChangeRow], limits: LineDiff.Limits, update: @MainActor (FilePath, DiffDisplay) -> Void
    ) async {
        for row in files {
            guard case .pending = row.diff, let texts = row.texts else { continue }
            guard !Task.isCancelled else { return }
            let outcome = LineDiff.compare(old: texts.old, new: texts.new, limits: limits) { Task.isCancelled }
            guard !Task.isCancelled else { return }
            await update(row.id, DiffDisplay(outcome, old: texts.old, new: texts.new))
        }
    }

    static func highlight(_ lines: [String], language: Syntax.Language) async -> ForgeHighlight? {
        let work = Task.detached(priority: .userInitiated) {
            ForgeHighlight.make(lines: lines, language: language) { Task.isCancelled }
        }
        return await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }

    static func blame(
        client: UrgitClient, repo: RepositoryName, path: FilePath, at revision: GitRevision, shownLines: Int, omitted: Int,
        update: @MainActor (BlameState) -> Void
    ) async {
        let loaded: BlameState
        do {
            loaded = .loaded(BlameDisplay(try await client.blame(repo, path, at: .git(revision)), shownLines: shownLines, omitted: omitted))
        } catch {
            loaded = .failed(ForgeProblem(error))
        }
        guard !Task.isCancelled else { return }
        update(loaded)
    }
}

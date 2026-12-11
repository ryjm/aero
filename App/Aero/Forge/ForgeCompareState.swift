import AeroKit
import Foundation
import UrgitKit

enum BranchCounts: Equatable, Sendable {
    case pending
    case loaded(Divergence<CommitID>)
    case failed
}

struct BranchRow: Equatable, Sendable, Identifiable {
    let name: RefName
    let isDefault: Bool
    let subject: String?
    let when: Date?
    var counts: BranchCounts = .pending

    var id: RefName { name }

    var countsText: String? {
        guard !isDefault, case let .loaded(divergence) = counts else { return nil }
        return DivergenceText.describe(divergence)
    }

    func spoken(age: String?) -> String {
        [name.short, isDefault ? "default" : nil, subject, age, countsText].compactMap { $0 }.joined(separator: ", ")
    }
}

enum DivergenceText {
    static func describe(_ divergence: Divergence<CommitID>) -> String {
        let parts = [part(divergence.ahead, "ahead"), part(divergence.behind, "behind")].compactMap { $0 }
        if !parts.isEmpty { return parts.joined(separator: ", ") }
        return divergence.isSettled ? "Up to date" : "Too far apart to count"
    }

    static func number(_ count: Divergence<CommitID>.Count) -> String {
        ForgeHistoryView.grouped(count.value) + (count.isCapped ? "+" : "")
    }

    private static func part(_ count: Divergence<CommitID>.Count, _ word: String) -> String? {
        guard count.value > 0 else { return nil }
        return "\(number(count)) \(word)"
    }
}

struct BranchesState: Equatable, Sendable {
    let repository: Repository
    var rows: Loadable<[BranchRow]> = .loading

    init(repository: Repository) {
        self.repository = repository
    }

    static func order(_ rows: [BranchRow]) -> [BranchRow] {
        rows.sorted { a, b in
            if a.isDefault != b.isDefault { return a.isDefault }
            switch (a.when, b.when) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.name < b.name
            }
        }
    }

    func needsCounts(for name: RefName) -> Bool {
        guard let row = rows.value?.first(where: { $0.name == name }), !row.isDefault else { return false }
        return row.counts == .pending
    }

    mutating func land(_ counts: BranchCounts, for name: RefName) {
        guard var list = rows.value, let index = list.firstIndex(where: { $0.name == name }), !list[index].isDefault else { return }
        list[index].counts = counts
        rows = .loaded(list)
    }
}

enum CompareSide: String, Identifiable, Sendable {
    case base
    case head

    var id: String { rawValue }

    var title: String {
        switch self {
        case .base: "Base"
        case .head: "Head"
        }
    }
}

struct CompareDisplay: Equatable, Sendable {
    let base: RefName
    let head: RefName
    let ahead: Divergence<CommitID>.Count
    let isEven: Bool
    let comparesFiles: Bool
    let commits: [CommitRow]
    private(set) var files: [FileChangeRow]
    let total: Int
    private let indexByPath: [FilePath: Int]

    var missing: Int { total - files.count }

    init(base: RefName, head: RefName, report: DivergenceReport, comparison: Comparison?) {
        let compared = report.diffBase == nil ? nil : comparison
        self.base = base
        self.head = head
        ahead = report.divergence.ahead
        isEven = report.divergence.isSettled && report.divergence.ahead.value == 0 && report.divergence.behind.value == 0
        comparesFiles = compared != nil
        commits = HistoryState.layOut(report.commits)
        files = compared?.changes.items.map(FileChangeRow.init) ?? []
        total = compared?.changes.total ?? 0
        indexByPath = Dictionary(zip(files.lazy.map(\.id), files.indices), uniquingKeysWith: { first, _ in first })
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.base == rhs.base && lhs.head == rhs.head && lhs.ahead == rhs.ahead &&
            lhs.isEven == rhs.isEven && lhs.comparesFiles == rhs.comparesFiles &&
            lhs.commits == rhs.commits && lhs.files == rhs.files && lhs.total == rhs.total
    }

    mutating func set(_ diff: DiffDisplay, at path: FilePath) {
        guard let index = indexByPath[path] else { return }
        files[index].diff = diff
    }

    var summary: String {
        if !ahead.isCapped, ahead.value == 0 {
            return "Nothing to compare. \(head.short) has no commits beyond \(base.short)"
        }
        let commitCount: String
        if ahead.isCapped, ahead.value == 0 {
            commitCount = "Commits too far apart to count"
        } else {
            let noun = ahead.value == 1 && !ahead.isCapped ? "commit" : "commits"
            commitCount = "\(DivergenceText.number(ahead)) \(noun)"
        }
        guard comparesFiles else {
            return "\(commitCount). No common commit with \(base.short) found to compare files from"
        }
        var parts = [commitCount]
        parts.append(total == 1 ? "1 file changed" : "\(ForgeHistoryView.grouped(total)) files changed")
        if !files.contains(where: { $0.diff == .pending }) {
            let counted = files.compactMap(\.counts)
            if !counted.isEmpty {
                parts.append("+\(counted.reduce(0) { $0 + $1.added }) −\(counted.reduce(0) { $0 + $1.deleted })")
            }
        }
        return parts.joined(separator: ", ")
    }
}

enum CompareLoad: Equatable, Sendable {
    case same
    case loading
    case loaded(CompareDisplay)
    case failed(ForgeProblem)

    var display: CompareDisplay? {
        if case let .loaded(display) = self { return display }
        return nil
    }
}

struct CompareState: Equatable, Sendable {
    let repository: Repository
    private(set) var base: RefName
    private(set) var head: RefName
    var picking: CompareSide?
    var load: CompareLoad

    init(repository: Repository, base: RefName, head: RefName) {
        self.repository = repository
        self.base = base
        self.head = head
        load = base == head ? .same : .loading
    }

    var sameMessage: String {
        "\(base.short) and \(head.short) are the same"
    }

    func ref(for side: CompareSide) -> RefName {
        switch side {
        case .base: base
        case .head: head
        }
    }

    func refs(for side: CompareSide) -> RefList {
        RefList(repository, revision: .ref(ref(for: side)))
    }

    mutating func swap() {
        (base, head) = (head, base)
        restart()
    }

    mutating func choose(_ ref: RefName, for side: CompareSide) {
        picking = nil
        guard self.ref(for: side) != ref else { return }
        switch side {
        case .base: base = ref
        case .head: head = ref
        }
        restart()
    }

    mutating func land(_ loaded: CompareLoad, base landedBase: RefName, head landedHead: RefName) {
        guard load == .loading, base == landedBase, head == landedHead else { return }
        load = loaded
    }

    mutating func retry() {
        if case .failed = load { restart() }
    }

    private mutating func restart() {
        load = base == head ? .same : .loading
    }
}

struct DivergenceReport: Equatable, Sendable {
    let divergence: Divergence<CommitID>
    let commits: [CommitSummary]

    var diffBase: GitOID? {
        guard !divergence.ahead.isCapped, divergence.ahead.value > 0, case let .git(oid)? = divergence.mergeBase else { return nil }
        return oid
    }
}

actor ForgeCommitPages {
    private enum Key: Hashable {
        case first(RepositoryName, GitOID)
        case next(CommitCursor)
    }

    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<CommitPage, any Error>]
    }

    private var landed: [Key: CommitPage] = [:]
    private var flights: [Key: Flight] = [:]

    func first(_ client: UrgitClient, repo: RepositoryName, at tip: GitOID) async throws -> CommitPage {
        try await page(.first(repo, tip)) { try await client.commits(repo, at: .commit(tip)) }
    }

    func next(_ client: UrgitClient, cursor: CommitCursor) async throws -> CommitPage {
        try await page(.next(cursor)) { try await client.commits(cursor) }
    }

    private func page(_ key: Key, fetch: @escaping @Sendable () async throws -> CommitPage) async throws -> CommitPage {
        if let page = landed[key] { return page }
        try Task.checkCancellation()
        let waiter = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                join(key, waiter: waiter, continuation: continuation, fetch: fetch)
            }
        } onCancel: {
            Task { await self.leave(key, waiter: waiter) }
        }
    }

    private func join(
        _ key: Key, waiter: UUID, continuation: CheckedContinuation<CommitPage, any Error>,
        fetch: @escaping @Sendable () async throws -> CommitPage
    ) {
        if var flight = flights[key] {
            flight.waiters[waiter] = continuation
            flights[key] = flight
            return
        }
        let id = UUID()
        let task = Task { [weak self] in
            let result: Result<CommitPage, any Error>
            do {
                result = .success(try await fetch())
            } catch {
                result = .failure(error)
            }
            await self?.land(result, for: key, flight: id)
        }
        flights[key] = Flight(id: id, task: task, waiters: [waiter: continuation])
    }

    private func leave(_ key: Key, waiter: UUID) {
        guard var flight = flights[key], let continuation = flight.waiters.removeValue(forKey: waiter) else { return }
        continuation.resume(throwing: CancellationError())
        if flight.waiters.isEmpty {
            flight.task.cancel()
            flights[key] = nil
        } else {
            flights[key] = flight
        }
    }

    private func land(_ result: Result<CommitPage, any Error>, for key: Key, flight id: UUID) {
        guard let flight = flights[key], flight.id == id else { return }
        flights[key] = nil
        if case let .success(page) = result { landed[key] = page }
        for continuation in flight.waiters.values {
            continuation.resume(with: result)
        }
    }
}

extension ForgeLoader {
    static let branchTipWidth = 4

    static func branchTips(client: UrgitClient, pages: ForgeCommitPages, repository: Repository) async -> Loadable<[BranchRow]> {
        let branches = repository.branches
        guard !branches.isEmpty else { return .loaded([]) }
        let name = repository.name
        var tips: [RefName: Result<CommitSummary?, ForgeProblem>] = [:]
        await withTaskGroup(of: (RefName, Result<CommitSummary?, ForgeProblem>).self) { group in
            var pending = branches.makeIterator()
            func enqueue(_ entry: RefEntry) {
                group.addTask {
                    do {
                        return (entry.name, .success(try await pages.first(client, repo: name, at: entry.commit).commits.first))
                    } catch {
                        return (entry.name, .failure(ForgeProblem(error)))
                    }
                }
            }
            for _ in 0..<branchTipWidth {
                if let entry = pending.next() { enqueue(entry) }
            }
            for await (ref, tip) in group {
                tips[ref] = tip
                if !Task.isCancelled, let following = pending.next() { enqueue(following) }
            }
        }
        let problems = branches.compactMap { entry -> ForgeProblem? in
            guard case let .failure(problem)? = tips[entry.name] else { return nil }
            return problem
        }
        if let problem = problems.first, problems.count == branches.count {
            return .failed(problem)
        }
        let rows = branches.map { entry in
            let tip = (try? tips[entry.name]?.get()) ?? nil
            return BranchRow(
                name: entry.name, isDefault: entry.name == repository.head, subject: tip.map { CommitSubject.shortened($0.subject) },
                when: tip?.committer?.when?.instant ?? tip?.author?.when?.instant
            )
        }
        return .loaded(BranchesState.order(rows))
    }

    static func counts(client: UrgitClient, pages: ForgeCommitPages, repository: Repository, for name: RefName) async -> BranchCounts {
        guard let head = repository.branches.first(where: { $0.name == name })?.commit, let base = repository.headCommit else {
            return .failed
        }
        switch await divergence(client: client, pages: pages, repo: repository.name, head: head, base: base) {
        case let .success(report): return .loaded(report.divergence)
        case .failure: return .failed
        }
    }

    static func divergence(
        client: UrgitClient, pages: ForgeCommitPages, repo: RepositoryName, head: GitOID, base: GitOID,
        budget: Int = Divergence<CommitID>.standardBudget
    ) async -> Result<DivergenceReport, ForgeProblem> {
        do {
            async let headFirst = pages.first(client, repo: repo, at: head)
            async let baseFirst = pages.first(client, repo: repo, at: base)
            var headPages = [try await headFirst]
            var basePages = [try await baseFirst]
            while true {
                try Task.checkCancellation()
                let headCommits = headPages.flatMap(\.commits)
                let baseCommits = basePages.flatMap(\.commits)
                let divergence = Divergence<CommitID>(head: headCommits.map(entry), base: baseCommits.map(entry), budget: budget)
                let headNext = Self.cursor(after: headPages, shown: headCommits.count, budget: budget)
                let baseNext = Self.cursor(after: basePages, shown: baseCommits.count, budget: budget)
                if divergence.isSettled || (headNext == nil && baseNext == nil) {
                    var byID: [CommitID: CommitSummary] = [:]
                    for commit in headCommits where byID[commit.id] == nil {
                        byID[commit.id] = commit
                    }
                    return .success(DivergenceReport(divergence: divergence, commits: divergence.aheadCommits.compactMap { byID[$0] }))
                }
                async let headMore = Self.page(client, pages: pages, cursor: headNext)
                async let baseMore = Self.page(client, pages: pages, cursor: baseNext)
                if let page = try await headMore { headPages.append(page) }
                if let page = try await baseMore { basePages.append(page) }
            }
        } catch {
            return .failure(ForgeProblem(error))
        }
    }

    static func compare(client: UrgitClient, pages: ForgeCommitPages, repo: RepositoryName, base: RefName, head: RefName) async -> CompareLoad {
        guard base != head else { return .same }
        let refs: [RefEntry]
        do {
            refs = try await client.repository(repo).refs
        } catch {
            return .failed(ForgeProblem(error))
        }
        func tip(_ name: RefName) -> GitOID? {
            refs.first { $0.name == name }?.commit
        }
        guard let baseTip = tip(base), let headTip = tip(head) else {
            return .failed(.gone(message: "\(tip(base) == nil ? base.short : head.short) is no longer in \(repo.value)"))
        }
        let report: DivergenceReport
        switch await divergence(client: client, pages: pages, repo: repo, head: headTip, base: baseTip) {
        case let .success(measured): report = measured
        case let .failure(problem): return .failed(problem)
        }
        guard let mergeBase = report.diffBase else {
            return .loaded(CompareDisplay(base: base, head: head, report: report, comparison: nil))
        }
        do {
            let comparison = try await client.compare(repo, base: .commit(mergeBase), head: .commit(headTip))
            return .loaded(CompareDisplay(base: base, head: head, report: report, comparison: comparison))
        } catch {
            return .failed(ForgeProblem(error))
        }
    }

    private static func entry(_ commit: CommitSummary) -> CommitGraph<CommitID>.Entry {
        CommitGraph<CommitID>.Entry(id: commit.id, parents: commit.parents)
    }

    private static func cursor(after pages: [CommitPage], shown: Int, budget: Int) -> CommitCursor? {
        guard shown < budget, case let .cursor(cursor)? = pages.last?.next else { return nil }
        return cursor
    }

    private static func page(_ client: UrgitClient, pages: ForgeCommitPages, cursor: CommitCursor?) async throws -> CommitPage? {
        guard let cursor else { return nil }
        return try await pages.next(client, cursor: cursor)
    }
}

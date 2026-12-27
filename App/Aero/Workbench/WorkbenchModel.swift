import Foundation
import Observation
import SwiftUI

enum WorkbenchLoad<Value: Sendable>: Sendable {
    case idle, loading, loaded(Value), failed(WorkbenchProblem)
}

enum WorkbenchRunState: Equatable, Sendable {
    case idle, running, result(WorkbenchResult), failure(WorkbenchProblem)
}

@MainActor @Observable
final class WorkbenchModel {
    let adapter: any WorkbenchAdapter
    var app: WorkbenchApp { adapter.app }
    private(set) var reference: WorkbenchLoad<[ReferenceSection]> = .idle
    private(set) var children: [String: WorkbenchLoad<[ReferenceItem]>] = [:]
    var expansions: Set<String> = []
    private(set) var retryingSections: Set<String> = []
    private(set) var document: WorkbenchDocument?
    var draft = ""
    private(set) var opening = false
    private(set) var openingItemID: String?
    private(set) var pendingDiscard: ReferenceItem?
    var focusLine: Int?
    private(set) var openProblem: WorkbenchProblem?
    private(set) var runState: WorkbenchRunState = .idle
    var ring = PaneRing()
    @ObservationIgnored private var runToken = UUID()
    @ObservationIgnored private var openToken = UUID()
    @ObservationIgnored private var referenceLoad: Task<Void, Never>?
    @ObservationIgnored private var lastItem: ReferenceItem?

    init(adapter: any WorkbenchAdapter) { self.adapter = adapter }
    var edited: Bool { document.map { $0.editable && draft != $0.text } ?? false }
    var canRun: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var problem: WorkbenchProblem? {
        switch runState {
        case let .failure(problem), let .result(.problem(problem)): problem
        default: nil
        }
    }

    /// The load belongs to the model, so leaving its page neither cancels it nor shows its sections as failed.
    func loadReference() async {
        if let referenceLoad { return await referenceLoad.value }
        reference = .loading
        let load = Task {
            do { reference = .loaded(try await adapter.reference()) }
            catch { reference = .failed(WorkbenchProblem.friendly(error)) }
            referenceLoad = nil
        }
        referenceLoad = load
        await load.value
    }

    func retrySection(_ section: ReferenceSection) async {
        guard !retryingSections.contains(section.id) else { return }
        retryingSections.insert(section.id)
        defer { retryingSections.remove(section.id) }
        let replacement: [ReferenceSection]
        do { replacement = try await adapter.retrySection(section) }
        catch {
            var failed = section
            failed.problem = .friendly(error)
            replacement = [failed]
        }
        guard case var .loaded(sections) = reference,
              let index = sections.firstIndex(where: { $0.id == section.id }) else { return }
        sections.replaceSubrange(index...index, with: replacement)
        reference = .loaded(sections)
    }

    func expand(_ item: ReferenceItem, retry: Bool = false) async {
        guard item.expandable else { return }
        if expansions.contains(item.id), !retry {
            expansions.remove(item.id)
            if let lastItem, openingItemID == lastItem.id,
               lastItem.path.starts(with: item.path), lastItem.path.count > item.path.count {
                openToken = UUID()
                opening = false
                openingItemID = nil
                openProblem = nil
            }
            return
        }
        expansions.insert(item.id)
        if case .loaded = children[item.id], !retry { return }
        if case .loading = children[item.id] { return }
        children[item.id] = .loading
        do { children[item.id] = .loaded(try await adapter.children(of: item)) }
        catch { children[item.id] = .failed(WorkbenchProblem.friendly(error)) }
    }

    func requestOpen(_ item: ReferenceItem) async {
        if edited { pendingDiscard = item }
        else { await open(item) }
    }

    func confirmDiscard(_ confirmed: ReferenceItem? = nil) async {
        guard let item = confirmed ?? pendingDiscard else { return }
        pendingDiscard = nil
        await open(item)
    }

    func cancelDiscard() { pendingDiscard = nil }

    func stepPane(_ delta: Int) { ring.position += delta }

    func showInEditor(line: Int?) {
        focusLine = line
        ring.jump(to: .editor)
    }

    func open(_ item: ReferenceItem) async {
        let token = UUID()
        openToken = token
        let startingDraft = draft
        pendingDiscard = nil
        focusLine = nil
        lastItem = item
        openingItemID = item.id
        opening = true
        openProblem = nil
        do {
            let next = try await adapter.open(item)
            guard openToken == token else { return }
            guard draft == startingDraft else {
                opening = false
                pendingDiscard = item
                return
            }
            runToken = UUID()
            document = next
            draft = next.text
            runState = .idle
            opening = false
            ring.jump(to: .editor)
            if app.action == .preview { await run(moveToResult: false) }
        } catch {
            guard openToken == token else { return }
            opening = false
            openProblem = .friendly(error)
        }
    }

    func retryOpen() async { if let lastItem { await requestOpen(lastItem) } }
    func revert() { draft = document?.text ?? "" }

    func run(moveToResult: Bool = true) async {
        guard canRun || app.action == .preview else { return }
        let token = UUID()
        runToken = token
        let source = draft
        let opened = document
        runState = .running
        if moveToResult {
            ring.position += AppRing.modulo(WorkbenchPane.result.rawValue - ring.pane.rawValue, count: 3)
        }
        do {
            let result = try await adapter.run(source, document: opened)
            guard runToken == token else { return }
            if case let .problem(problem) = result { runState = .failure(problem) }
            else { runState = .result(result) }
        } catch {
            guard runToken == token else { return }
            runState = .failure(.friendly(error))
        }
    }
}

@MainActor @Observable
final class WorkbenchSession {
    private(set) var models: [WorkbenchModel]
    var ring: AppRing
    private(set) var direction = 1
    var current: WorkbenchModel { models[ring.index] }
    private let selection: @MainActor (WorkbenchApp.ID) -> Void

    init(adapters: [any WorkbenchAdapter], startingAt id: WorkbenchApp.ID = .obelisk, selection: @escaping @MainActor (WorkbenchApp.ID) -> Void = { _ in }) {
        self.selection = selection
        precondition(!adapters.isEmpty)
        precondition(Set(adapters.map { $0.app.id }).count == adapters.count)
        models = adapters.map { WorkbenchModel(adapter: $0) }
        ring = AppRing(count: adapters.count, position: adapters.firstIndex { $0.app.id == id } ?? 0)
    }

    func include(_ adapters: [any WorkbenchAdapter]) {
        let selected = current.app.id
        var merged = models
        for adapter in adapters where !merged.contains(where: { $0.app.id == adapter.app.id }) {
            merged.append(WorkbenchModel(adapter: adapter))
        }
        guard merged.count != models.count else { return }
        let ordered = WorkbenchApp.ID.allCases.compactMap { id in merged.first { $0.app.id == id } }
        withTransaction(Transaction(animation: nil)) {
            models = ordered
            ring = AppRing(count: ordered.count, position: ordered.firstIndex { $0.app.id == selected } ?? 0)
        }
    }

    func move(_ delta: Int) {
        let previous = current.app.id
        guard ring.canSwipe else { return }
        withTransaction(Transaction(animation: nil)) { direction = delta >= 0 ? 1 : -1 }
        ring.move(delta)
        if current.app.id != previous { selection(current.app.id) }
    }

    func switchTo(_ id: WorkbenchApp.ID) {
        let previous = current.app.id
        guard let index = models.firstIndex(where: { $0.app.id == id }) else { return }
        let target = ring.target(for: index)
        if target != ring.position {
            withTransaction(Transaction(animation: nil)) { direction = target > ring.position ? 1 : -1 }
        }
        ring.position = target
        if current.app.id != previous { selection(current.app.id) }
    }
}

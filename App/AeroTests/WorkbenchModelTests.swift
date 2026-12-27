import Foundation
import Testing
@testable import Aero

actor ControlledWorkbench: WorkbenchAdapter {
    nonisolated let app: WorkbenchApp
    private var pending: [String: CheckedContinuation<WorkbenchResult, Never>] = [:]
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]
    private var referenceAttempts = 0
    let failFirstReference: Bool
    let gateOpen: Bool
    let gatePreview: Bool
    let failFirstChildren: Bool
    private var childAttempts = 0
    private var opens: [String: CheckedContinuation<WorkbenchDocument, any Error>] = [:]
    private var openWaiters: [String: CheckedContinuation<Void, Never>] = [:]

    init(app: WorkbenchApp = .obelisk, failFirstReference: Bool = false, gateOpen: Bool = false, gatePreview: Bool = false, failFirstChildren: Bool = false) {
        self.app = app
        self.failFirstReference = failFirstReference
        self.gateOpen = gateOpen
        self.gatePreview = gatePreview
        self.failFirstChildren = failFirstChildren
    }

    func reference() async throws -> [ReferenceSection] {
        referenceAttempts += 1
        if failFirstReference, referenceAttempts == 1 {
            throw WorkbenchProblem(title: "Offline", message: "Try again", retryable: true)
        }
        return [ReferenceSection(id: "files", title: "Files", items: [Self.item])]
    }
    func children(of item: ReferenceItem) async throws -> [ReferenceItem] {
        childAttempts += 1
        if failFirstChildren, childAttempts == 1 {
            throw WorkbenchProblem(title: "Offline", message: "Try again", retryable: true)
        }
        return [Self.item]
    }
    func childrenCallCount() -> Int { childAttempts }
    func open(_ item: ReferenceItem) async throws -> WorkbenchDocument {
        if gateOpen {
            return try await withCheckedThrowingContinuation { continuation in
                opens[item.id] = continuation
                openWaiters.removeValue(forKey: item.id)?.resume()
            }
        }
        return WorkbenchDocument(title: item.title, path: item.path, text: "original", editable: app.id != .heathcliff)
    }
    func run(_ source: String, document: WorkbenchDocument?) async throws -> WorkbenchResult {
        if app.id == .heathcliff, !gatePreview { return .html("<p>preview</p>") }
        return await withCheckedContinuation { continuation in
            pending[source] = continuation
            waiting.removeValue(forKey: source)?.resume()
        }
    }
    func started(_ source: String) async {
        if pending[source] != nil { return }
        await withCheckedContinuation { waiting[source] = $0 }
    }
    func finish(_ source: String) { pending.removeValue(forKey: source)?.resume(returning: .text(source)) }
    func openStarted(_ id: String) async {
        if opens[id] != nil { return }
        await withCheckedContinuation { openWaiters[id] = $0 }
    }
    func finishOpen(_ item: ReferenceItem, fails: Bool = false) {
        guard let continuation = opens.removeValue(forKey: item.id) else { return }
        if fails { continuation.resume(throwing: WorkbenchProblem(title: "Offline", message: "Try again")) }
        else {
            continuation.resume(returning: WorkbenchDocument(title: item.title, path: item.path, text: item.id, editable: app.id != .heathcliff))
        }
    }
    nonisolated static let item = ReferenceItem(id: "file", title: "test.urql", kind: .file)
}

@MainActor
struct WorkbenchModelTests {
    @Test func openMovesToEditorAndRevertRestoresSource() async {
        let model = WorkbenchModel(adapter: ControlledWorkbench())
        await model.open(ControlledWorkbench.item)
        #expect(model.ring.pane == .editor)
        model.draft = "changed"
        #expect(model.edited)
        model.revert()
        #expect(model.draft == "original")
        #expect(!model.edited)
    }

    @Test func runMovesToResultAndStaleRunIsIgnored() async {
        let adapter = ControlledWorkbench()
        let model = WorkbenchModel(adapter: adapter)
        model.draft = "old"
        let old = Task { await model.run() }
        await adapter.started("old")
        #expect(model.ring.pane == .result)
        #expect(model.ring.position == 3002)
        model.draft = "new"
        let new = Task { await model.run() }
        await adapter.started("new")
        await adapter.finish("new")
        await new.value
        #expect(model.runState == .result(.text("new")))
        await adapter.finish("old")
        await old.value
        #expect(model.runState == .result(.text("new")))
    }

    @Test func openingInvalidatesAnOlderRun() async {
        let adapter = ControlledWorkbench()
        let model = WorkbenchModel(adapter: adapter)
        model.draft = "old"
        let old = Task { await model.run() }
        await adapter.started("old")
        await model.open(ControlledWorkbench.item)
        await adapter.finish("old")
        await old.value
        #expect(model.runState == .idle)
        #expect(model.document?.title == "test.urql")
    }

    @Test func heathcliffAutomaticallyPreviewsWithoutLeavingSource() async {
        let model = WorkbenchModel(adapter: ControlledWorkbench(app: .heathcliff))
        await model.open(ControlledWorkbench.item)
        #expect(model.ring.pane == .editor)
        #expect(model.document?.editable == false)
        #expect(model.runState == .result(.html("<p>preview</p>")))
    }

    @Test func appSwitchRetainsDraftPaneAndResult() async {
        let adapter = ControlledWorkbench()
        let session = WorkbenchSession(adapters: [adapter, ControlledWorkbench(app: .graphViz)])
        let model = session.current
        await model.open(ControlledWorkbench.item)
        model.draft = "edited"
        let run = Task { await model.run() }
        await adapter.started("edited")
        await adapter.finish("edited")
        await run.value
        session.switchTo(.graphViz)
        #expect(session.current.document == nil)
        session.switchTo(.obelisk)
        #expect(session.current === model)
        #expect(model.edited)
        #expect(model.ring.pane == .result)
        #expect(model.runState == .result(.text("edited")))
    }

    @Test func referenceFailureCanRetry() async {
        let model = WorkbenchModel(adapter: ControlledWorkbench(failFirstReference: true))
        await model.loadReference()
        guard case .failed = model.reference else { Issue.record("Expected failure"); return }
        await model.loadReference()
        guard case let .loaded(sections) = model.reference else { Issue.record("Expected loaded"); return }
        #expect(sections.count == 1)
    }
    @Test func untitledDraftDoesNotOfferRevert() {
        let model = WorkbenchModel(adapter: ControlledWorkbench())
        model.draft = "SELECT 1;"
        #expect(!model.edited)
    }

    @Test func editedDraftRequiresDiscardAndCancelKeepsIt() async {
        let model = WorkbenchModel(adapter: ControlledWorkbench())
        await model.open(ControlledWorkbench.item)
        model.draft = "changed"
        let other = ReferenceItem(id: "other", title: "other.urql", kind: .file)
        await model.requestOpen(other)
        #expect(model.pendingDiscard == other)
        #expect(model.document?.title == "test.urql")
        #expect(model.draft == "changed")
        model.cancelDiscard()
        #expect(model.pendingDiscard == nil)
        #expect(model.draft == "changed")
        await model.requestOpen(other)
        await model.confirmDiscard()
        #expect(model.document?.title == "other.urql")
        #expect(model.draft == "original")
        #expect(model.pendingDiscard == nil)
    }

    @Test(arguments: [false, true])
    func olderOpenCannotReplaceNewerSuccess(fails: Bool) async {
        let adapter = ControlledWorkbench(gateOpen: true)
        let model = WorkbenchModel(adapter: adapter)
        let a = ReferenceItem(id: "a", title: "a.urql", kind: .file)
        let b = ReferenceItem(id: "b", title: "b.urql", kind: .file)
        let old = Task { await model.open(a) }
        await adapter.openStarted(a.id)
        #expect(model.openingItemID == a.id)
        #expect(model.opening)
        let new = Task { await model.open(b) }
        await adapter.openStarted(b.id)
        #expect(model.openingItemID == b.id)
        await adapter.finishOpen(b)
        await new.value
        await adapter.finishOpen(a, fails: fails)
        await old.value
        #expect(model.document?.title == b.title)
        #expect(model.draft == "b")
        #expect(model.openProblem == nil)
        #expect(!model.opening)
        #expect(model.openingItemID == b.id)
    }

    @Test func olderAutoPreviewCannotReplaceNewDocument() async {
        let adapter = ControlledWorkbench(app: .heathcliff, gateOpen: true, gatePreview: true)
        let model = WorkbenchModel(adapter: adapter)
        let a = ReferenceItem(id: "a", title: "a.md", kind: .file)
        let b = ReferenceItem(id: "b", title: "b.md", kind: .file)
        let old = Task { await model.open(a) }
        await adapter.openStarted(a.id)
        await adapter.finishOpen(a)
        await adapter.started("a")
        let new = Task { await model.open(b) }
        await adapter.openStarted(b.id)
        await adapter.finishOpen(b)
        await adapter.started("b")
        await adapter.finish("b")
        await new.value
        await adapter.finish("a")
        await old.value
        #expect(model.document?.title == b.title)
        #expect(model.runState == .result(.text("b")))
        #expect(model.ring.pane == .editor)
    }

    @Test func openFailureStaysOnItsRowAndRetrySucceeds() async {
        let adapter = ControlledWorkbench(gateOpen: true)
        let model = WorkbenchModel(adapter: adapter)
        let item = ControlledWorkbench.item
        let open = Task { await model.requestOpen(item) }
        await adapter.openStarted(item.id)
        await adapter.finishOpen(item, fails: true)
        await open.value
        #expect(model.openingItemID == item.id)
        #expect(model.openProblem != nil)
        #expect(!model.opening)
        let retry = Task { await model.retryOpen() }
        await adapter.openStarted(item.id)
        #expect(model.openProblem == nil)
        await adapter.finishOpen(item)
        await retry.value
        #expect(model.document?.title == item.title)
    }

    @Test func expansionRetriesThenCachesAcrossCollapse() async {
        let adapter = ControlledWorkbench(failFirstChildren: true)
        let model = WorkbenchModel(adapter: adapter)
        let folder = ReferenceItem(id: "folder", title: "folder", kind: .folder)
        await model.expand(folder)
        guard case .failed = model.children[folder.id] else { Issue.record("Expected failure"); return }
        await model.expand(folder, retry: true)
        guard case let .loaded(items) = model.children[folder.id] else { Issue.record("Expected children"); return }
        #expect(items == [ControlledWorkbench.item])
        await model.expand(folder)
        #expect(!model.expansions.contains(folder.id))
        await model.expand(folder)
        #expect(model.expansions.contains(folder.id))
        #expect(await adapter.childrenCallCount() == 2)
    }

    @Test func showInEditorRequestsProblemLine() {
        let model = WorkbenchModel(adapter: ControlledWorkbench())
        model.ring.jump(to: .result)
        model.showInEditor(line: 3)
        #expect(model.ring.pane == .editor)
        #expect(model.focusLine == 3)
    }

    @Test func tileDirectionUsesShortestPathAndSwipeKeepsItsDirection() {
        let session = WorkbenchSession(adapters: [ControlledWorkbench(), ControlledWorkbench(app: .graphViz), ControlledWorkbench(app: .heathcliff)])
        session.switchTo(.heathcliff)
        #expect(session.direction == -1)
        session.switchTo(.obelisk)
        #expect(session.direction == 1)
        session.move(-1)
        #expect(session.current.app.id == .heathcliff)
        #expect(session.direction == -1)
    }

    @Test func failedOpenKeepsCurrentRunAlive() async {
        let adapter = ControlledWorkbench(gateOpen: true)
        let model = WorkbenchModel(adapter: adapter)
        model.draft = "running"
        let run = Task { await model.run() }
        await adapter.started("running")
        let open = Task { await model.open(ControlledWorkbench.item) }
        await adapter.openStarted(ControlledWorkbench.item.id)
        #expect(model.runState == .running)
        await adapter.finishOpen(ControlledWorkbench.item, fails: true)
        await open.value
        #expect(model.runState == .running)
        await adapter.finish("running")
        await run.value
        #expect(model.runState == .result(.text("running")))
    }

    @Test func editsDuringOpenRequireDiscardBeforeReplacement() async {
        let adapter = ControlledWorkbench(gateOpen: true)
        let model = WorkbenchModel(adapter: adapter)
        let first = ControlledWorkbench.item
        let initial = Task { await model.open(first) }
        await adapter.openStarted(first.id)
        await adapter.finishOpen(first)
        await initial.value
        let other = ReferenceItem(id: "other", title: "other.txt", kind: .file)
        let open = Task { await model.requestOpen(other) }
        await adapter.openStarted(other.id)
        model.draft = "typed while loading"
        await adapter.finishOpen(other)
        await open.value
        #expect(model.pendingDiscard == other)
        #expect(model.document?.title == first.title)
        #expect(model.draft == "typed while loading")
        #expect(!model.opening)
        let confirm = Task { await model.confirmDiscard() }
        await adapter.openStarted(other.id)
        await adapter.finishOpen(other)
        await confirm.value
        #expect(model.pendingDiscard == nil)
        #expect(model.document?.title == other.title)
        #expect(model.draft == "other")
    }

    @Test(arguments: [false, true])
    func collapsingParentClearsOpenStateAndIgnoresLateCompletion(failsBeforeCollapse: Bool) async {
        let adapter = ControlledWorkbench(gateOpen: true)
        let model = WorkbenchModel(adapter: adapter)
        let folder = ReferenceItem(id: "scripts", title: "scripts", kind: .folder, path: ["scripts"])
        let item = ReferenceItem(id: "scripts/nested/file/txt", title: "file.txt", kind: .file, path: ["scripts", "nested", "file", "txt"])
        await model.expand(folder)
        let open = Task { await model.open(item) }
        await adapter.openStarted(item.id)
        if failsBeforeCollapse {
            await adapter.finishOpen(item, fails: true)
            await open.value
            #expect(model.openProblem != nil)
        }
        await model.expand(folder)
        #expect(model.openingItemID == nil)
        #expect(model.openProblem == nil)
        #expect(!model.opening)
        if !failsBeforeCollapse {
            await adapter.finishOpen(item)
            await open.value
            #expect(model.document == nil)
            #expect(model.openingItemID == nil)
        }
    }

    @Test func adjustablePaneStepsWrapBothWays() {
        let model = WorkbenchModel(adapter: ControlledWorkbench())
        model.stepPane(-1)
        #expect(model.ring.pane == .result)
        #expect(model.ring.position == 2999)
        model.stepPane(1)
        #expect(model.ring.pane == .reference)
        model.stepPane(1)
        #expect(model.ring.pane == .editor)
        model.stepPane(1)
        #expect(model.ring.pane == .result)
        model.stepPane(1)
        #expect(model.ring.pane == .reference)
    }

}

private actor SlowReference: WorkbenchAdapter {
    nonisolated let app = WorkbenchApp.obelisk
    nonisolated let started = AsyncStream<Void>.makeStream()
    nonisolated let released = AsyncStream<Void>.makeStream()

    func reference() async throws -> [ReferenceSection] {
        started.continuation.finish()
        for await _ in released.stream {}
        var section = ReferenceSection(id: "files", title: "Files", items: [])
        if Task.isCancelled { section.problem = WorkbenchProblem(title: "Ship unavailable", message: "", retryable: true) }
        return [section]
    }
    func children(of item: ReferenceItem) async throws -> [ReferenceItem] { [] }
    func open(_ item: ReferenceItem) async throws -> WorkbenchDocument { throw CancellationError() }
    func run(_ source: String, document: WorkbenchDocument?) async throws -> WorkbenchResult { throw CancellationError() }
}

@MainActor @Test func leavingTheReferenceWhileItLoadsDoesNotFailItsSections() async throws {
    let adapter = SlowReference()
    let model = WorkbenchModel(adapter: adapter)
    let page = Task { await model.loadReference() }
    for await _ in adapter.started.stream {}
    page.cancel()
    let returned = Task { await model.loadReference() }
    adapter.released.continuation.finish()
    await page.value
    await returned.value
    guard case let .loaded(sections) = model.reference else {
        Issue.record("The reference did not finish loading")
        return
    }
    #expect(sections.map(\.id) == ["files"])
    #expect(sections.allSatisfy { $0.problem == nil })
}

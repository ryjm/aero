import SwiftUI

@MainActor
struct WorkbenchPager: View {
    nonisolated static let space = "workbench-pager"
    nonisolated static let inset: CGFloat = TaskLook.selected.sheet ? 0 : 30
    @Bindable var model: WorkbenchModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.workbenchReduceMotion) private var forcedReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || forcedReduceMotion }
    @State private var paneOpacity = 1.0
    @State private var outgoingPane: WorkbenchPane?
    @State private var scrollPosition: Int?
    @State private var width: CGFloat = 0
    @State private var held: Int?

    init(model: WorkbenchModel) {
        self.model = model
        _scrollPosition = State(initialValue: model.ring.position)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { reader in
                ZStack {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 16) {
                            ForEach(0..<6000, id: \.self) { index in
                                WorkbenchPanel(model: model, pane: PaneRing(position: index).pane, visible: index == model.ring.position, crossfading: outgoingPane != nil)
                                    .frame(width: max(1, geometry.size.width - 2 * Self.inset), height: geometry.size.height)
                                    .id(index)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, Self.inset, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                    .scrollPosition(id: $scrollPosition, anchor: .center)
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .opacity(paneOpacity)
                    if let outgoingPane {
                        WorkbenchPanel(model: model, pane: outgoingPane, visible: false, crossfading: true)
                            .frame(width: max(1, geometry.size.width - 2 * Self.inset), height: geometry.size.height)
                            .opacity(1 - paneOpacity)
                    }
                }
                .animation(LogbookMotion.fade, value: paneOpacity)
                .coordinateSpace(.named(Self.space))
                .task(id: width) {
                    guard let position = held else { return }
                    do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                    withTransaction(Self.still) {
                        scrollPosition = position
                        model.ring.position = position
                        reader.scrollTo(position, anchor: .center)
                    }
                    held = nil
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { resized(to: $0) }
        .padding(.vertical, TaskLook.selected.sheet ? 0 : 12)
        .confirmationDialog("Discard edits to \(model.document?.title ?? "Untitled")?", isPresented: Binding(
            get: { model.pendingDiscard != nil },
            set: { if !$0 { model.cancelDiscard() } }
        ), titleVisibility: .visible, presenting: model.pendingDiscard) { item in
            Button("Discard", role: .destructive) { Task { await model.confirmDiscard(item) } }
            Button("Keep Editing") { model.cancelDiscard() }
        }
        .sensoryFeedback(.selection, trigger: model.ring.pane)
        .onChange(of: model.ring.position) { previous, next in
            guard scrollPosition != next else { return }
            if reduceMotion, PaneRing(position: previous).pane != PaneRing(position: next).pane {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    outgoingPane = PaneRing(position: previous).pane
                    paneOpacity = 0
                }
            }
            withAnimation(reduceMotion ? nil : ChromeMotion.morph) { scrollPosition = next }
        }
        .onChange(of: scrollPosition) { _, next in
            guard let next, held == nil else { return }
            model.ring.position = next
        }
        .task(id: outgoingPane) {
            guard outgoingPane != nil else { return }
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
            paneOpacity = 1
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            outgoingPane = nil
        }
        .task(id: model.ring.position) {
            let position = model.ring.position
            guard position < 300 || position > 5700 else { return }
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                let middle = model.ring.recentered()
                scrollPosition = middle
                model.ring.position = middle
            }
        }
        .task {
            if case .idle = model.reference { await model.loadReference() }
        }
    }

    private static var still: Transaction {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        return transaction
    }

    private func resized(to next: CGFloat) {
        guard next != width else { return }
        let first = width == 0
        width = next
        guard !first else { return }
        let position = held ?? model.ring.position
        held = position
        withTransaction(Self.still) { scrollPosition = position }
    }
}

@MainActor
struct WorkbenchPanel: View {
    let model: WorkbenchModel
    let pane: WorkbenchPane
    let visible: Bool
    var crossfading = false
    @State private var resting = false

    private var contentReady: Bool {
        switch pane {
        case .reference:
            switch model.reference {
            case .idle, .loading: return false
            case .loaded, .failed: return true
            }
        case .editor: return !model.opening
        case .result: return model.runState != .running
        }
    }

    private var settled: Bool { resting && !crossfading && contentReady }

    var body: some View {
        Group {
            switch pane {
            case .reference: WorkbenchReferenceView(model: model)
            case .editor: WorkbenchEditorView(model: model, active: visible)
            case .result: WorkbenchResultView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.shore)
        .clipShape(RoundedRectangle(cornerRadius: TaskLook.selected.sheet ? 0 : 28, style: .continuous))
        .shadow(color: .black.opacity(TaskLook.selected.sheet ? 0 : 0.16), radius: 12, y: 5)
        .onGeometryChange(for: Bool.self) { proxy in
            abs(proxy.frame(in: .named(WorkbenchPager.space)).minX - WorkbenchPager.inset) < 0.5
        } action: { resting = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityValue(visible ? (settled ? "settled" : "settling") : "")
        .accessibilityIdentifier(visible ? "workbench-pane-\(pane.identifier)" : "workbench-neighbor")
        .accessibilityHidden(!visible)
        .allowsHitTesting(visible)
    }
}

private struct WorkbenchReduceMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var workbenchReduceMotion: Bool {
        get { self[WorkbenchReduceMotionKey.self] }
        set { self[WorkbenchReduceMotionKey.self] = newValue }
    }
}

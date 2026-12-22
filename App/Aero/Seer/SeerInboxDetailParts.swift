import SwiftUI

struct SeerInboxStamp: Equatable, Sendable {
    let epoch: SeerEpoch
    let revision: Int
    let generation = UUID()
}

protocol SeerInboxDetailSnapshot: Sendable {
    static var missing: String { get }
    var waiting: Bool { get }
    var stamp: SeerInboxStamp { get }
    func sameContent(as other: Self) -> Bool
    static func read(_ client: SeerClient, id: String, stamp: SeerInboxStamp) async throws -> Self?
}

@MainActor @Observable
final class SeerInboxDetailRead<Value: SeerInboxDetailSnapshot> {
    var value: Value?
    var problem: String?
    var revision: Int?
    var request = 0

    func publish(_ next: Value?, revision: Int) {
        if let value, let next, self.revision == revision, value.stamp.epoch == next.stamp.epoch, value.sameContent(as: next) {
            return
        }
        value = next
        self.revision = revision
        problem = next == nil ? Value.missing : nil
    }

    func shows(_ stamp: SeerInboxStamp) -> Bool {
        problem == nil && revision == stamp.revision && value?.stamp.generation == stamp.generation
    }

    func refresh() {
        revision = nil
        request += 1
    }
}

struct SeerInboxDetailForm<Value: SeerInboxDetailSnapshot, Fields: View>: View {
    let store: SeerStore
    let id: String
    let isPresented: SeerPresentationCheck
    let read: SeerInboxDetailRead<Value>
    @ViewBuilder let fields: (Value) -> Fields
    @Environment(\.scenePhase) private var phase
    @Environment(\.seerOpenWeb) private var openWeb

    private struct Key: Equatable {
        let active: Bool
        let id: String
        let request: Int
        let revision: Int
    }

    private var key: Key { Key(active: phase == .active && isPresented(), id: id, request: read.request, revision: store.contentRevision) }

    var body: some View {
        Form {
            if store.inboxWaitsForPreviousForm, !store.hasOutstandingAssistantOrInboxForm {
                Button("Check previous request") { _ = store.checkPreviousInboxRequest() }
            }
            if let problem = read.problem {
                Section {
                    Text(problem).foregroundStyle(SeerTone.danger)
                    Button("Reload", action: read.refresh)
                    if let openWeb { Button("Open Inbox on the web") { if isPresented() { openWeb(.inbox) } } }
                }
            }
            if let data = read.value {
                if read.problem == nil, read.revision != store.contentRevision { ProgressView("Refreshing…") }
                fields(data)
            } else if read.problem == nil { ProgressView("Loading…") }
        }
        .lineLimit(nil)
        .tint(Color(uiColor: .label))
        .scrollDismissesKeyboard(.interactively)
        .seerSourceSheets(store: store, isPresented: isPresented)
        .refreshable { if isPresented() { read.refresh() } }
        .onChange(of: phase) { if phase != .active { read.refresh() } }
        .task(id: key) { [key] in
            guard key.active else { return }
            while !Task.isCancelled, self.key == key {
                do {
                    let stamp = try await SeerInboxStamp(epoch: store.client.currentEpoch(), revision: key.revision)
                    let next = try await Value.read(store.client, id: id, stamp: stamp)
                    guard !Task.isCancelled, self.key == key else { return }
                    read.publish(next, revision: key.revision)
                    guard next?.waiting == true else { return }
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    guard !Task.isCancelled, self.key == key else { return }
                    read.revision = nil
                    read.problem = SeerStore.describe(error)
                    return
                }
            }
        }
    }
}

struct SeerResolvedRow: View {
    let message: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    var body: some View {
        Text(verbatim: message)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(reduceMotion || visible ? 1 : 0)
            .onAppear {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { visible = true }
            }
    }
}

enum SeerInboxPreview: Equatable, Sendable {
    case loaded(SeerPlanPreview), unavailable(String)

    var plan: SeerPlanPreview? { if case let .loaded(plan) = self { plan } else { nil } }

    static func read(_ fetch: @Sendable () async throws -> SeerPlanPreview) async throws -> Self {
        do { return .loaded(try await fetch()) }
        catch {
            try Task.checkCancellation()
            return .unavailable(SeerStore.describe(error))
        }
    }
}

struct SeerInboxEffects: View {
    enum Mismatch { case proposal, change }
    let id: String
    let preview: SeerInboxPreview
    let mismatch: Mismatch?
    let reload: () -> Void
    let openWeb: (() -> Void)?

    var body: some View {
        switch preview {
        case let .unavailable(message):
            problem("Preview unavailable. " + message)
        case let .loaded(plan):
            if let message = plan.problem { problem(message) }
            else if let mismatch {
                switch mismatch {
                case .proposal: problem("This preview no longer matches the suggestion. Reload before approving.")
                case .change: problem("This preview no longer matches the change request. Reject it and request an updated plan.", recoverable: false)
                }
            }
            ForEach(plan.diffs) { diff in
                VStack(alignment: .leading, spacing: 8) {
                    Text(diff.label).font(.headline).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("seer-preview-\(id)-\(diff.id)")
                    comparison(diff)
                    if diff.reviewEffect == "queued", diff.operation == "create-card" {
                        Text("Also queues it for review.").font(.subheadline)
                    } else if diff.reviewEffect == "removed" {
                        Text("This removes it from the review queue.")
                    }
                    if diff.learningState == "removed-with-entity" {
                        Text("Related review progress is removed.").font(.subheadline.weight(.semibold)).foregroundStyle(SeerTone.danger)
                    } else if diff.operation == "edit-card" || diff.operation == "rename-stack" {
                        Text("Review progress is preserved.").font(.subheadline.weight(.semibold))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private func comparison(_ diff: SeerPlanPreview.Diff) -> some View {
        if let before = diff.before, let after = diff.after, before.title != after.title {
            field("Current title", value: Text(verbatim: before.title))
            field("Proposed title", value: Text(verbatim: after.title), proposed: true)
        } else if let title = (diff.after ?? diff.before)?.title, !title.isEmpty {
            Text(verbatim: title).font(.headline)
        }
        if !diff.card.isEmpty {
            compare("question", before: diff.before?.front, after: diff.after?.front)
            compare("answer", before: diff.before?.back, after: diff.after?.back)
        }
    }

    @ViewBuilder private func compare(_ name: String, before: String?, after: String?) -> some View {
        if let before, let after, before != after {
            let current = SeerNote(body: before)
            let proposed = SeerNote(body: after)
            field("Current " + name, value: note(current, comparedTo: proposed))
            field("Proposed " + name, value: note(proposed, comparedTo: current), proposed: true)
        } else if let text = after ?? before {
            field(name.capitalized, value: note(SeerNote(body: text)))
        }
    }

    private func note(_ note: SeerNote, comparedTo other: SeerNote? = nil) -> Text {
        let preview = note.preview(comparedTo: other)
        return Text(preview.display).accessibilityLabel(preview.spoken)
    }

    private func field(_ label: String, value: Text, proposed: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline.weight(.semibold))
                .foregroundStyle(proposed ? SeerTone.ok : .secondary)
            value
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    @ViewBuilder private func problem(_ message: String, recoverable: Bool = true) -> some View {
        Text(message).foregroundStyle(SeerTone.danger).accessibilityIdentifier("seer-preview-problem-\(id)")
        if recoverable {
            Button("Reload preview", action: reload)
            if let openWeb { Button("Open Inbox on the web", action: openWeb) }
        }
    }
}

struct SeerPlanDetails: View {
    let id: String
    let plan: SeerPlanPreview

    var body: some View {
        Text("Plan: \(plan.digest)").textSelection(.enabled)
            .accessibilityIdentifier("seer-plan-details-\(id)")
        ForEach(plan.diffs) { diff in
            Text(diff.card.isEmpty ? "Stack: \(diff.stack)" : "Stack: \(diff.stack) · Card: \(diff.card)")
                .textSelection(.enabled)
                .accessibilityIdentifier("seer-plan-target-\(id)-\(diff.id)")
        }
    }
}

struct SeerInboxDecision: Identifiable {
    let id = UUID()
    let title: String
    let confirm: String
    let message: String
    var allowsReason = false
    let choice: SeerInboxChoice
    let action: (String) -> SeerAction
    let current: SeerPresentationCheck
    var done: () -> Void = {}
}

struct SeerInboxDecisionSheet: View {
    let store: SeerStore
    let decision: SeerInboxDecision
    let isPresented: SeerPresentationCheck
    @State private var reason = ""

    var body: some View {
        SeerFormSheet(store: store, title: decision.title, confirm: decision.confirm,
                      action: reason.utf16.count <= 1024 ? decision.action(reason) : nil, dirty: !reason.isEmpty,
                      destructive: true, canSubmit: { isPresented() && decision.current() },
                      inboxForm: SeerInboxForm(choice: decision.choice, shows: { action in
                          isPresented() && decision.current() && action == decision.action(reason)
                      }), done: { _, _ in decision.done() }) {
            SeerReadingLabel(text: decision.message, id: "seer-confirm-consequence", alignment: .left)
            if decision.allowsReason {
                TextField("Reason (optional)", text: $reason, axis: .vertical)
                    .accessibilityIdentifier("seer-rejection-reason")
                if reason.utf16.count > 1024 { Text("The reason is too long. Shorten it to reject the suggestion.") }
            }
            if !decision.current(), !store.mutationPending, !store.mutationUnknown {
                Text("Close this sheet and review the current request.")
            }
        }
    }
}

import AeroKit
import SwiftUI

struct SeerSourceForm {
    let choice: SeerPresentedSourceChoice
    let shows: @MainActor (SeerAssistantAction) -> Bool

    @MainActor func submit(_ action: SeerAssistantAction, in store: SeerStore,
                           while presented: @escaping @MainActor () -> Bool) -> Task<SeerMutationOutcome, Never>? {
        choice.submit(action, in: store, while: { presented() && shows(action) })
    }

    /// Check result is always read-only. Only the draft waiting for this operation can use it to finish editing.
    @MainActor static func checkResult(for operation: SeerOperationID?, in store: SeerStore) -> Task<SeerMutationOutcome, Never>? {
        let own = operation != nil && operation == store.unknownAssistantOperation
        let check = store.checkMutation()
        return own ? check : nil
    }
}

struct SeerInboxForm {
    let choice: SeerInboxChoice
    let shows: @MainActor (SeerAction) -> Bool
    var creation: SeerInboxCreationConsent? = nil

    @MainActor func submit(_ action: SeerAction, in store: SeerStore,
                           while presented: @escaping @MainActor () -> Bool) -> Task<SeerMutationOutcome, Never>? {
        func start() -> Task<SeerMutationOutcome, Never>? {
            store.submitInbox(action, for: choice, while: { presented() && shows(action) })
        }
        if let creation { return creation.submit(start) }
        return start()
    }

    @MainActor static func checkResult(for operation: SeerOperationID?, in store: SeerStore) -> Task<SeerMutationOutcome, Never>? {
        let own = operation != nil && operation == store.unknownInboxOperation
        let check = store.checkMutation()
        return own ? check : nil
    }
}

/// Takes a typed intent, not an async write closure: both submit and receipt recovery go through the store's admission gate.
struct SeerFormSheet<Fields: View>: View {
    let store: SeerStore
    let title: String
    let confirm: String
    let action: SeerAction?
    let dirty: Bool
    /// The stack the draft was started on: the form goes only to that stack, as the learner chose it.
    var chosen: SeerChoice? = nil
    var sourceForm: SeerSourceForm? = nil
    var destructive = false
    var canSubmit: SeerPresentationCheck = { true }
    var inboxForm: SeerInboxForm? = nil
    var done: (SeerReceipt, Bool) -> Void = { _, _ in }
    @ViewBuilder let fields: Fields
    @Environment(\.dismiss) private var dismiss
    @Environment(\.seerOpenSettings) private var openSettings
    @State private var instance = UUID()
    @State private var observing = false
    @State private var unknownOperation: SeerOperationID?
    private enum Exit: Hashable { case close, settings }
    @State private var discard: Exit?
    @State private var stoppedWaiting = false
    @State private var problem: String?
    @State private var errors = 0
    @State private var focusedError = 0
    @AccessibilityFocusState private var problemFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                editor.onChange(of: errors) {
                    scroll.scrollTo(store.mutationUnknown ? "seer-form-check-mutation" : "seer-form-problem", anchor: .top)
                }
            }
            .navigationDestination(item: $discard) { destination in
                SeerConfirmation(title: "Discard draft?", message: store.mutationPending || stoppedWaiting
                                 ? "Your edits will be lost. Discarding does not cancel the request."
                                 : "Your edits will be lost.",
                                 action: destination == .settings ? "Discard and open Settings" : "Discard",
                                 identifier: "seer-discard-draft", cancelTitle: "Keep editing",
                                 cancel: { discard = nil }, confirm: { exit(destination) })
                    .navigationBarBackButtonHidden()
            }
        }
        .interactiveDismissDisabled(dirty)
        .onAppear { store.mutationFormPresented = true }
        .onDisappear {
            store.mutationFormPresented = false
            instance = UUID()
        }
        .sensoryFeedback(.error, trigger: errors)
    }

    private var editor: some View {
        Form {
            if store.mutationUnknown {
                Section {
                    Button("Check result") {
                        if isInboxForm || store.unknownInboxOperation != nil {
                            observe(SeerInboxForm.checkResult(for: unknownOperation, in: store))
                        } else if sourceForm != nil || store.unknownAssistantOperation != nil {
                            observe(SeerSourceForm.checkResult(for: unknownOperation, in: store))
                        } else {
                            observe(store.checkMutation())
                        }
                    }
                        .accessibilityIdentifier("seer-form-check-mutation")
                        .id("seer-form-check-mutation")
                    Button("Stop waiting") {
                        store.stopWaitingForMutation()
                        unknownOperation = nil
                        stoppedWaiting = true
                        problem = nil
                    }
                    .accessibilityIdentifier("seer-form-stop-waiting")
                } footer: {
                    Text("Stopping does not cancel the request.")
                        .foregroundStyle(Color(uiColor: .label))
                }
                .disabled(observing)
            } else if isInboxForm, store.inboxWaitsForPreviousForm {
                Button("Check previous request") { _ = store.checkPreviousInboxRequest() }
            } else if sourceForm != nil, store.assistantWaitsForPreviousForm {
                Button("Check previous request") { _ = store.checkAssistantRequest() }
            } else if observing || store.mutationPending {
                ProgressView("Waiting for your ship")
            }
            if let message = problem ?? (store.mutationUnknown || stoppedWaiting ? store.mutationMessage : nil) {
                Section {
                    Text(message)
                        .foregroundStyle(SeerTone.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityFocused($problemFocused)
                        .accessibilityIdentifier("seer-form-problem")
                        .id("seer-form-problem")
                        .task(id: errors) {
                            guard discard == nil, focusedError != errors else { return }
                            focusedError = errors
                            problemFocused = true
                            store.didPresentMutationOutcome()
                        }
                }
                if store.mutationNeedsSettings, openSettings != nil {
                    Button("Open Settings") { requestExit(.settings) }
                        .accessibilityIdentifier("seer-form-open-settings")
                }
            }
            if stoppedWaiting, let readProblem = store.readProblem {
                SeerLibraryReload(store: store, problem: readProblem)
            }
            fields.disabled(observing || store.libraryActionsDisabled)
            if destructive && !observing && !store.mutationPending {
                submitButton
                    .buttonStyle(SeerDestructiveButtonStyle())
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SeerSheetClose(title: store.mutationPending ? "Close" : "Cancel") { requestExit(.close) }
            }
            if !destructive && !observing && !store.mutationPending {
                ToolbarItem(placement: .confirmationAction) { submitButton }
            }
        }
    }

    private var isInboxForm: Bool { inboxForm != nil || sourceForm?.choice.isInbox == true || action?.isInboxCommand == true }

    private var submitDisabled: Bool {
        if let sourceForm { return sourceForm.choice.actionsDisabled(in: store) }
        if isInboxForm { return inboxForm == nil || store.inboxActionsDisabled || inboxForm?.creation?.consumed == true }
        return store.libraryActionsDisabled
    }

    private var submitButton: some View {
        Button(role: destructive ? .destructive : nil) {
            guard !observing, canSubmit(), let action else { return }
            let origin = instance
            if let inboxForm {
                observe(inboxForm.submit(action, in: store, while: { origin == instance && discard == nil }))
            } else if let sourceForm {
                guard case let .assistant(assistant) = action else { return }
                observe(sourceForm.submit(assistant, in: store, while: { origin == instance && discard == nil }))
            } else {
                observe(store.submit(action, chosen: chosen))
            }
        } label: {
            if destructive {
                Text(confirm)
            } else {
                Label(confirm, systemImage: "checkmark").labelStyle(.iconOnly)
            }
        }
        .accessibilityShowsLargeContentViewer { Text(confirm) }
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(action == nil || observing || !canSubmit() || submitDisabled)
        .accessibilityIdentifier("seer-form-confirm")
    }

    private func requestExit(_ destination: Exit) {
        guard dirty else { exit(destination); return }
        // Returning from the decision must not restore a keyboard over the draft actions.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        discard = destination
    }

    private func exit(_ destination: Exit) {
        leave()
        if destination == .settings { openSettings?() }
    }

    private func leave() {
        instance = UUID()
        dismiss()
    }

    private func observe(_ task: Task<SeerMutationOutcome, Never>?) {
        guard let task else { return }
        stoppedWaiting = false
        let origin = instance
        observing = true
        problemFocused = false
        problem = nil
        Task {
            let outcome = await task.value
            guard origin == instance else { return }
            observing = false
            switch outcome {
            case let .confirmed(receipt, refreshed):
                if inboxForm?.creation != nil {
                    // Navigation belongs to the confirmed composer, not to the next sheet or a dismissed one.
                    guard discard == nil else { return }
                    done(receipt, refreshed)
                    leave()
                } else {
                    leave()
                    done(receipt, refreshed)
                }
            case let .refused(message), let .notSent(message):
                report(message)
            case .unknown:
                unknownOperation = isInboxForm ? store.unknownInboxOperation : store.unknownAssistantOperation
                report(store.mutationMessage ?? "The result is unknown. Check the original request.")
            }
        }
    }

    private func report(_ message: String) {
        problem = message
        errors += 1
    }
}

struct SeerFormSubmitStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color(uiColor: enabled ? .systemBackground : .label))
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color(uiColor: enabled ? .label : .tertiarySystemFill), in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

private let idRule = "Start with a lowercase letter. Use only lowercase letters, digits and hyphens."

struct SeerField<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            control.accessibilityLabel(label)
        }
    }
}

private struct SeerSingleLineField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, axis: .vertical)
            .focused($focused)
            .submitLabel(.done)
            .onSubmit { focused = false }
            .onChange(of: focused) {
                if !focused {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text != trimmed { text = trimmed }
                }
            }
            .onChange(of: text) { _, value in
                if value.contains(where: \.isNewline) {
                    text = value.split(whereSeparator: \.isNewline).joined(separator: " ")
                    focused = false
                }
            }
    }
}

struct SeerNewStackSheet: View {
    let store: SeerStore
    let created: (StackKey) -> Void
    @State private var title = ""
    @State private var id = ""
    @State private var editedID = false

    private var name: StackName? { try? StackName(id.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var action: SeerAction? {
        let display = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !display.isEmpty else { return nil }
        return .newStack(id: name, title: display)
    }

    var body: some View {
        SeerFormSheet(store: store, title: "New stack", confirm: "Create", action: action,
                      dirty: !title.isEmpty || !id.isEmpty, done: { _, refreshed in
            if refreshed, let name { created(StackKey(owner: store.our, name: name)) }
        }) {
            Section {
                SeerField(label: "Display name") {
                    SeerSingleLineField(text: $title)
                        .accessibilityIdentifier("seer-new-stack-title")
                        .onChange(of: title) {
                            if !editedID { id = title.isEmpty ? "" : SeerSlug.make(from: title, fallback: "stack") }
                        }
                }
                SeerField(label: "Stack ID") {
                    SeerSingleLineField(text: Binding(get: { id }, set: { id = $0; editedID = true }))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.body.monospaced())
                        .accessibilityIdentifier("seer-new-stack-id")
                }
            } footer: {
                Text(id.isEmpty ? "Enter a permanent stack ID." : name == nil ? idRule : "The stack ID is permanent.")
                    .foregroundStyle(Color(uiColor: .label))
            }
        }
    }
}

struct SeerFollowSheet: View {
    let store: SeerStore
    @State private var ship = ""
    @State private var stack = ""
    @FocusState private var focus: Field?
    @State private var leftShip = false
    @State private var leftStack = false
    private enum Field { case ship, stack }

    private var owner: Ship? {
        let text = ship.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Ship(text.hasPrefix("~") ? text : "~" + text)
    }
    private var name: StackName? { try? StackName(stack.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var shipError: String? {
        if owner == store.our { return "Choose another ship. Your stacks are already in Library." }
        return owner == nil && leftShip ? "Enter a valid ship name, such as ~nec." : nil
    }
    private var stackError: String? { name == nil && leftStack ? "Invalid stack ID. " + idRule : nil }
    private var action: SeerAction? {
        guard let owner, owner != store.our, let name else { return nil }
        return .follow(ship: owner, stack: name)
    }

    var body: some View {
        SeerFormSheet(store: store, title: "Follow a stack", confirm: "Follow", action: action,
                      dirty: !ship.isEmpty || !stack.isEmpty) {
            Section {
                SeerField(label: "Ship") {
                    TextField("", text: $ship)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.asciiCapable)
                        .focused($focus, equals: .ship)
                        .submitLabel(.next).onSubmit { focus = .stack }
                        .accessibilityIdentifier("seer-follow-ship")
                }
                if let shipError {
                    SeerReadingLabel(text: shipError, alignment: .left, ink: UIColor(SeerTone.danger))
                }
                SeerField(label: "Stack ID") {
                    TextField("", text: $stack)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .stack)
                        .onSubmit { focus = nil }
                        .accessibilityIdentifier("seer-follow-stack")
                }
                if let stackError {
                    SeerReadingLabel(text: stackError, alignment: .left, ink: UIColor(SeerTone.danger))
                }
            } footer: {
                SeerReadingLabel(text: "The stack appears under Shared when its ship answers.", textStyle: .footnote, alignment: .left)
            }
            .onChange(of: focus) { previous, _ in
                switch previous {
                case .ship:
                    leftShip = true
                    if let shipError { AccessibilityNotification.Announcement(shipError).post() }
                case .stack:
                    leftStack = true
                    if let stackError { AccessibilityNotification.Announcement(stackError).post() }
                case nil: break
                }
            }
        }
    }
}

/// A draft on the stack it was started on (`chosen`).
struct SeerAddCardSheet: View {
    let store: SeerStore
    let chosen: SeerChoice
    @State private var title = ""
    @State private var id = ""
    @State private var editedID = false
    @State private var front = ""
    @State private var back = ""

    private var name: ItemName? { try? ItemName(id.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var action: SeerAction? {
        let display = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !display.isEmpty, !front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return .newItem(stack: chosen.stack.name, id: name, title: display, front: front, back: back)
    }

    var body: some View {
        SeerFormSheet(store: store, title: "Add a card", confirm: "Add", action: action,
                      dirty: !title.isEmpty || !id.isEmpty || !front.isEmpty || !back.isEmpty, chosen: chosen) {
            Section {
                SeerField(label: "Title") {
                    SeerSingleLineField(text: $title)
                        .accessibilityIdentifier("seer-card-title")
                        .onChange(of: title) {
                            if !editedID { id = title.isEmpty ? "" : SeerSlug.make(from: title, fallback: "card") }
                        }
                }
                SeerField(label: "Card ID") {
                    SeerSingleLineField(text: Binding(get: { id }, set: { id = $0; editedID = true }))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.body.monospaced())
                        .accessibilityIdentifier("seer-card-id")
                }
            } footer: {
                if !id.isEmpty && name == nil { Text(idRule).foregroundStyle(Color(uiColor: .label)) }
            }
            Section {
                SeerField(label: "Question") {
                    TextField("", text: $front, axis: .vertical).lineLimit(3...10)
                        .accessibilityIdentifier("seer-card-front-field")
                }
            }
            Section {
                SeerField(label: "Answer") {
                    TextField("", text: $back, axis: .vertical).lineLimit(3...12)
                        .accessibilityIdentifier("seer-card-back-field")
                }
            }
        }
    }
}

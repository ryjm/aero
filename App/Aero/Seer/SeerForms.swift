import AeroKit
import SwiftUI

struct SeerSourceForm {
    let choice: SeerPresentedSourceChoice
    let shows: @MainActor (SeerAssistantAction) -> Bool

    @MainActor func submit(_ action: SeerAssistantAction, in store: SeerStore,
                           while presented: @escaping @MainActor () -> Bool) -> Task<SeerMutationOutcome, Never>? {
        choice.submit(action, in: store, while: { presented() && shows(action) })
    }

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

struct SeerFormSheet<Fields: View>: View {
    let store: SeerStore
    let title: String
    let confirm: String
    let action: SeerAction?
    let dirty: Bool
    var chosen: SeerChoice? = nil
    var keyboardAction: (title: String, perform: () -> Void)? = nil
    var showsConfirmTitle = false
    var focusEditor: (@MainActor () -> Void)? = nil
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
            .background {
                if let focusEditor { SeerEditorFocus(activate: focusEditor) }
            }
            .navigationDestination(item: $discard) { destination in
                let message = discardMessage(for: destination)
                let action = destination == .settings ? "Discard and open Settings" : (message == nil ? "Discard draft" : "Discard")
                SeerConfirmation(title: "Discard draft?", message: message, action: action,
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
                    .buttonStyle(SeerButtonStyle(.destructive))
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
            if let keyboardAction {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(keyboardAction.title, action: keyboardAction.perform)
                        .accessibilityIdentifier("seer-form-keyboard-action")
                }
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
            guard !observing, discard == nil, canSubmit(), let action else { return }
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
            if destructive || showsConfirmTitle {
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

    private func discardMessage(for destination: Exit) -> String? {
        if store.mutationPending || stoppedWaiting {
            return "Your edits will be lost. Discarding does not cancel the request."
        }
        if destination == .settings || destructive || isInboxForm || sourceForm != nil || observing {
            return "Your edits will be lost."
        }
        return nil
    }

    private func requestExit(_ destination: Exit) {
        guard dirty else { exit(destination); return }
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

private let idRule = "Start with a lowercase letter. Use only lowercase letters, digits and hyphens."

struct SeerField<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SeerReadingLabel(text: label, textStyle: .headline, alignment: .left)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            control.accessibilityLabel(label)
        }
    }
}

private struct SeerEditorFocus: UIViewControllerRepresentable {
    let activate: @MainActor () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.activate = activate
    }

    final class Controller: UIViewController {
        var activate: (@MainActor () -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            activate?()
        }
    }
}

private enum SeerLibraryField { case title, id, question, answer }

private struct SeerSingleLineField: View {
    @Binding var text: String
    let field: SeerLibraryField
    let focus: FocusState<SeerLibraryField?>.Binding

    var body: some View {
        TextField("", text: $text, axis: .vertical)
            .focused(focus, equals: field)
            .submitLabel(.done)
            .onSubmit { focus.wrappedValue = nil }
            .onChange(of: focus.wrappedValue) { previous, _ in
                guard previous == field else { return }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if text != trimmed { text = trimmed }
            }
            .onChange(of: text) { _, value in
                if value.contains(where: \.isNewline) {
                    text = value.split(whereSeparator: \.isNewline).joined(separator: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    focus.wrappedValue = nil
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
    @FocusState private var focus: SeerLibraryField?

    private var name: StackName? { try? StackName(id.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var action: SeerAction? {
        let display = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !display.isEmpty else { return nil }
        return .newStack(id: name, title: display)
    }

    var body: some View {
        SeerFormSheet(store: store, title: "New stack", confirm: "Create", action: action,
                      dirty: !title.isEmpty || !id.isEmpty, focusEditor: {
            if title.isEmpty && id.isEmpty && focus == nil { focus = .title }
        }, done: { _, refreshed in
            if refreshed, let name { created(StackKey(owner: store.our, name: name)) }
        }) {
            Section {
                SeerField(label: "Display name") {
                    SeerSingleLineField(text: $title, field: .title, focus: $focus)
                        .accessibilityIdentifier("seer-new-stack-title")
                        .onChange(of: title) {
                            if !editedID { id = title.isEmpty ? "" : SeerSlug.make(from: title, fallback: "stack") }
                        }
                }
                SeerField(label: "Stack ID") {
                    SeerSingleLineField(text: Binding(get: { id }, set: { id = $0; editedID = true }), field: .id, focus: $focus)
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

extension StackKey {
    init?(followAddress: String) {
        let parts = followAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let owner = Ship(parts[0].lowercased()),
              let name = try? StackName(String(parts[1])) else { return nil }
        self.init(owner: owner, name: name)
    }
}

struct SeerFollowSheet: View {
    let store: SeerStore
    @State private var ship = ""
    @State private var stack = ""
    @FocusState private var focus: Field?
    @State private var checkedShip: String?
    @State private var checkedStack: String?
    private enum Field { case ship, stack }

    private var owner: Ship? {
        let text = ship.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Ship(text.hasPrefix("~") ? text : "~" + text)
    }
    private var name: StackName? { try? StackName(stack.trimmingCharacters(in: .whitespacesAndNewlines)) }

    private var address: StackKey? {
        guard let key = StackKey(followAddress: ship),
              stack.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == key.name else { return nil }
        return key
    }

    private func splitAddress() {
        guard let key = address else { return }
        ship = key.owner.name
        stack = key.name.rawValue
    }

    private var shipError: String? {
        if let key = StackKey(followAddress: ship), !stack.isEmpty, name != key.name {
            return "The address uses a different stack ID. Clear Stack ID or enter only the ship."
        }
        if owner == store.our { return "Choose another ship. Your stacks are already in Library." }
        return owner == nil && !ship.isEmpty && checkedShip == ship ? "Enter a valid ship name, such as ~nec." : nil
    }
    private var stackError: String? { name == nil && checkedStack != nil ? "Invalid stack ID. " + idRule : nil }
    private var action: SeerAction? {
        if let address, address.owner != store.our {
            return .follow(ship: address.owner, stack: address.name)
        }
        guard let owner, owner != store.our, let name else { return nil }
        return .follow(ship: owner, stack: name)
    }

    var body: some View {
        SeerFormSheet(store: store, title: "Follow a stack", confirm: "Follow", action: action,
                      dirty: !ship.isEmpty || !stack.isEmpty, focusEditor: {
            if shipError != nil || (ship.isEmpty && checkedShip == nil) { focus = .ship }
            else if stackError != nil { focus = .stack }
        }) {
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
                        .onChange(of: stack) { if stack.isEmpty { splitAddress() } }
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
                splitAddress()
                switch previous {
                case .ship:
                    guard checkedShip != ship else { return }
                    checkedShip = ship
                    if let shipError { AccessibilityNotification.Announcement(shipError).post() }
                case .stack:
                    guard checkedStack != stack else { return }
                    checkedStack = stack
                    if let stackError { AccessibilityNotification.Announcement(stackError).post() }
                case nil: break
                }
            }
        }
    }
}

struct SeerAddCardSheet: View {
    let store: SeerStore
    let chosen: SeerChoice
    @State private var title = ""
    @State private var id = ""
    @State private var editedID = false
    @State private var front = ""
    @State private var back = ""
    @FocusState private var focus: SeerLibraryField?

    private var keyboardAction: (title: String, perform: () -> Void)? {
        switch focus {
        case .question: return ("Next", { focus = .answer })
        case .answer: return ("Done", { focus = nil })
        case .title, .id, nil: return nil
        }
    }

    private var name: ItemName? { try? ItemName(id.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var action: SeerAction? {
        let display = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !display.isEmpty, !front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return .newItem(stack: chosen.stack.name, id: name, title: display, front: front, back: back)
    }

    var body: some View {
        SeerFormSheet(store: store, title: "Add a card", confirm: "Add", action: action,
                      dirty: !title.isEmpty || !id.isEmpty || !front.isEmpty || !back.isEmpty, chosen: chosen,
                      keyboardAction: keyboardAction, focusEditor: {
            if title.isEmpty && id.isEmpty && front.isEmpty && back.isEmpty && focus == nil { focus = .title }
        }) {
            Section {
                SeerField(label: "Title") {
                    SeerSingleLineField(text: $title, field: .title, focus: $focus)
                        .accessibilityIdentifier("seer-card-title")
                        .onChange(of: title) {
                            if !editedID { id = title.isEmpty ? "" : SeerSlug.make(from: title, fallback: "card") }
                        }
                }
                SeerField(label: "Question") {
                    TextField("", text: $front, axis: .vertical).lineLimit(2...10)
                        .focused($focus, equals: .question)
                        .accessibilityIdentifier("seer-card-front-field")
                }
                SeerField(label: "Answer") {
                    TextField("", text: $back, axis: .vertical).lineLimit(2...12)
                        .focused($focus, equals: .answer)
                        .accessibilityIdentifier("seer-card-back-field")
                }
                SeerField(label: "Card ID") {
                    SeerSingleLineField(text: Binding(get: { id }, set: { id = $0; editedID = true }), field: .id, focus: $focus)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.body.monospaced())
                        .accessibilityIdentifier("seer-card-id")
                }
            } footer: {
                if !id.isEmpty && name == nil { Text(idRule).foregroundStyle(Color(uiColor: .label)) }
            }
        }
    }
}

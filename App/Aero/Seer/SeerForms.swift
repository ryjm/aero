import AeroKit
import SwiftUI

/// Takes a typed intent, not an async write closure: both submit and receipt recovery go through the store's admission gate.
struct SeerFormSheet<Fields: View>: View {
    let store: SeerStore
    let title: String
    let confirm: String
    let action: SeerAction?
    let dirty: Bool
    var done: (SeerReceipt, Bool) -> Void = { _, _ in }
    @ViewBuilder let fields: Fields
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var instance = UUID()
    @State private var observing = false
    @State private var discard = false
    @State private var problem: String?
    @State private var errors = 0
    @AccessibilityFocusState private var problemFocused: Bool

    var body: some View {
        NavigationStack {
            if discard {
                SeerConfirmation(title: "Discard draft?", message: "Your unsent changes will be lost.",
                                 action: "Discard", identifier: "seer-discard-draft", cancelTitle: "Keep editing",
                                 cancel: { discard = false }, confirm: leave)
            } else {
                editor
            }
        }
        .interactiveDismissDisabled(dirty && !store.mutationPending)
        .onDisappear { instance = UUID() }
        .sensoryFeedback(.error, trigger: errors)
    }

    private var editor: some View {
        Form {
            fields.disabled(observing || store.libraryActionsDisabled)
            if let message = problem ?? (store.mutationUnknown ? store.mutationMessage : nil) {
                Section {
                    Text(message)
                        .foregroundStyle(SeerTone.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityFocused($problemFocused)
                        .accessibilityIdentifier("seer-form-problem")
                }
            }
            if store.mutationUnknown {
                Button("Check result") { observe(store.checkMutation()) }
                    .disabled(observing)
                    .accessibilityIdentifier("seer-check-mutation")
            } else if observing || store.mutationPending {
                ProgressView("Waiting for your ship")
            } else if typeSize.isAccessibilitySize {
                submitButton
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(store.mutationPending ? "Close" : "Cancel") {
                    if dirty && !store.mutationPending { discard = true } else { leave() }
                }
                .keyboardShortcut(.cancelAction)
            }
            if !typeSize.isAccessibilitySize {
                ToolbarItem(placement: .confirmationAction) { submitButton }
            }
        }
    }

    private var submitButton: some View {
        Button(confirm) {
            guard !observing, let action else { return }
            observe(store.submit(action))
        }
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(action == nil || observing || store.libraryActionsDisabled)
        .accessibilityIdentifier("seer-form-confirm")
    }

    private func leave() {
        instance = UUID()
        dismiss()
    }

    private func observe(_ task: Task<SeerMutationOutcome, Never>?) {
        guard let task else { return }
        let origin = instance
        observing = true
        problem = nil
        Task {
            let outcome = await task.value
            guard origin == instance else { return }
            observing = false
            switch outcome {
            case let .confirmed(receipt, refreshed):
                leave()
                done(receipt, refreshed)
            case let .refused(message), let .notSent(message):
                report(message)
            case .unknown:
                report(store.mutationMessage ?? "The result is unknown. Check the original request.")
            }
        }
    }

    private func report(_ message: String) {
        problem = message
        errors += 1
        problemFocused = true
        AccessibilityNotification.Announcement(message).post()
    }
}

private let idRule = "Start with a lowercase letter. Use only lowercase letters, digits and hyphens."

private struct SeerField<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            control.accessibilityLabel(label)
        }
    }
}

struct SeerNewStackSheet: View {
    let store: SeerStore
    let created: (StackKey) -> Void
    @State private var title = ""
    @State private var id = ""
    @State private var editedID = false

    private var name: StackName? { try? StackName(id) }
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
                    TextField("", text: $title)
                        .accessibilityIdentifier("seer-new-stack-title")
                        .onChange(of: title) {
                            if !editedID { id = title.isEmpty ? "" : SeerSlug.make(from: title, fallback: "stack") }
                        }
                }
                SeerField(label: "Stack ID") {
                    TextField("", text: Binding(get: { id }, set: { id = $0; editedID = true }))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.body.monospaced())
                        .accessibilityIdentifier("seer-new-stack-id")
                }
            } footer: {
                Text(!id.isEmpty && name == nil ? idRule : "The stack ID is permanent.")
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
                    TextField("Ship", text: $ship, prompt: Text("~sampel-palnet").foregroundColor(.primary))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.asciiCapable)
                        .focused($focus, equals: .ship)
                        .submitLabel(.next).onSubmit { focus = .stack }
                        .accessibilityIdentifier("seer-follow-ship")
                }
                if let shipError { Text(shipError).foregroundStyle(SeerTone.danger) }
                SeerField(label: "Stack ID") {
                    TextField("Stack ID", text: $stack, prompt: Text("urbit-basics").foregroundColor(.primary))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .stack)
                        .onSubmit { focus = nil }
                        .accessibilityIdentifier("seer-follow-stack")
                }
                if let stackError { Text(stackError).foregroundStyle(SeerTone.danger) }
            } footer: {
                Text("The stack appears under Shared when its ship answers.").foregroundStyle(Color(uiColor: .label))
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

struct SeerAddCardSheet: View {
    let store: SeerStore
    let stack: StackName
    @State private var title = ""
    @State private var id = ""
    @State private var editedID = false
    @State private var front = ""
    @State private var back = ""

    private var name: ItemName? { try? ItemName(id) }
    private var action: SeerAction? {
        let display = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !display.isEmpty, !front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return .newItem(stack: stack, id: name, title: display, front: front, back: back)
    }

    var body: some View {
        SeerFormSheet(store: store, title: "Add a card", confirm: "Add", action: action,
                      dirty: !title.isEmpty || !id.isEmpty || !front.isEmpty || !back.isEmpty) {
            Section {
                SeerField(label: "Title") {
                    TextField("", text: $title)
                        .accessibilityIdentifier("seer-card-title")
                        .onChange(of: title) {
                            if !editedID { id = title.isEmpty ? "" : SeerSlug.make(from: title, fallback: "card") }
                        }
                }
                SeerField(label: "Card ID") {
                    TextField("", text: Binding(get: { id }, set: { id = $0; editedID = true }))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.body.monospaced())
                        .accessibilityIdentifier("seer-card-id")
                }
            } footer: {
                if !id.isEmpty && name == nil { Text(idRule).foregroundStyle(Color(uiColor: .label)) }
            }
            Section {
                TextField("", text: $front, axis: .vertical).lineLimit(3...10)
                    .accessibilityLabel("Question")
                    .accessibilityIdentifier("seer-card-front-field")
            } header: {
                Text("Question").foregroundStyle(Color(uiColor: .label))
            }
            Section {
                TextField("", text: $back, axis: .vertical).lineLimit(3...12)
                    .accessibilityLabel("Answer")
                    .accessibilityIdentifier("seer-card-back-field")
            } header: {
                Text("Answer").foregroundStyle(Color(uiColor: .label))
            }
        }
    }
}

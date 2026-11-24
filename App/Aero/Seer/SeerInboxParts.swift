import SwiftUI

struct SeerDraftCardsSheet: View {
    let store: SeerStore
    let isPresented: () -> Bool
    @Environment(\.scenePhase) private var phase
    @State private var title = ""
    @State private var goal = ""
    @State private var source = ""

    private var limitProblem: String? {
        if title.utf8.count > 1_024 { return "Use a topic of 1,024 bytes or less." }
        if goal.utf8.count > 131_072 { return "Use a goal of 128 KB or less." }
        if source.utf8.count > 131_072 { return "Use a source description of 128 KB or less." }
        return nil
    }

    private var action: SeerAction? {
        let topic = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard limitProblem == nil, !topic.isEmpty, !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return .inbox(.beginCapture(title: topic, goal: goal, source: source.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    var body: some View {
        SeerFormSheet(store: store, title: "Draft new cards", confirm: "Create draft", action: action,
                      dirty: !title.isEmpty || !goal.isEmpty || !source.isEmpty,
                      canSubmit: { isPresented() && phase == .active }) {
            Section {
                SeerField(label: "Topic") {
                    TextField("", text: $title, axis: .vertical)
                        .accessibilityIdentifier("seer-draft-title")
                }
                SeerField(label: "What do you want to learn?") {
                    TextField("", text: $goal, axis: .vertical)
                        .lineLimit(2...)
                        .accessibilityIdentifier("seer-draft-goal")
                }
                SeerField(label: "Source (optional)") {
                    TextField("", text: $source, axis: .vertical)
                        .accessibilityIdentifier("seer-draft-source")
                }
                if let limitProblem { Text(limitProblem).foregroundStyle(SeerTone.danger) }
            } footer: {
                Text("Open the draft in Inbox to attach sources and review suggested cards.")
                    .foregroundStyle(Color(uiColor: .label))
            }
        }
    }
}

struct SeerRequestChangeSheet: View {
    let store: SeerStore
    let isPresented: () -> Bool
    @Environment(\.scenePhase) private var phase
    @State private var prompt = ""
    @State private var target = "library"
    @State private var modelID: String?
    @State private var models: [SeerModel]?
    @State private var initialModelID: String?
    @State private var loaded: ReadKey?
    @State private var problem: String?
    @State private var retry = 0

    private struct ReadKey: Equatable {
        let active: Bool
        let revision: Int
        let retry: Int
    }

    private var readKey: ReadKey { ReadKey(active: phase == .active, revision: store.contentRevision, retry: retry) }
    private var ready: Bool { isPresented() && readKey.active && readKey == loaded }
    private var dirty: Bool { !prompt.isEmpty || target != "library" || (modelID != nil && modelID != initialModelID) }
    private var action: SeerAction? {
        guard ready, let modelID, models?.contains(where: { $0.id == modelID }) == true,
              !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, prompt.utf8.count <= 131_072 else { return nil }
        return .inbox(.requestChange(prompt: prompt, target: target, model: modelID))
    }

    var body: some View {
        SeerFormSheet(store: store, title: "Request a change", confirm: "Create request", action: action, dirty: dirty,
                      canSubmit: { ready }) {
            Section {
                SeerField(label: "What should change?") {
                    TextField("", text: $prompt, axis: .vertical)
                        .lineLimit(2...)
                        .accessibilityIdentifier("seer-change-prompt")
                }
                if prompt.utf8.count > 131_072 { Text("Use a request of 128 KB or less.").foregroundStyle(SeerTone.danger) }
                Picker("Change", selection: $target) {
                    Text("My library").tag("library")
                    Text("Seer itself").tag("desk")
                }
                .pickerStyle(.inline)
                .accessibilityIdentifier("seer-change-target")
            } footer: {
                Text(target == "desk" ? "A written proposal for a developer. It won’t change Seer or your library."
                     : "Library edits need your approval before they’re applied.")
                    .foregroundStyle(Color(uiColor: .label))
            }
            Section {
                if let problem {
                    Text(problem).foregroundStyle(SeerTone.danger)
                    Button("Reload assistants") { retry += 1 }
                } else if let models, !models.isEmpty {
                    Picker("Assistant", selection: $modelID) {
                        if modelID == nil { Text("Select an assistant").tag(String?.none) }
                        ForEach(models) { model in
                            Text(model.optionLabel).fixedSize(horizontal: false, vertical: true).tag(Optional(model.id))
                        }
                    }
                    .pickerStyle(.inline)
                    .accessibilityIdentifier("seer-change-model")
                } else if models != nil {
                    Text("Connect an assistant in Settings to request a change.")
                } else {
                    ProgressView("Loading assistants")
                }
            } footer: {
                Text("Creating a request does not contact the assistant. Sending it later may incur provider charges.")
                    .foregroundStyle(Color(uiColor: .label))
            }
        }
        .task(id: readKey) { [key = readKey] in
            guard !Task.isCancelled, isPresented(), key == readKey else { return }
            guard key.active else { loaded = nil; return }
            do {
                let options = try await store.client.models()
                guard !Task.isCancelled, isPresented(), readKey == key else { return }
                if initialModelID == nil {
                    initialModelID = options.first?.id
                    modelID = initialModelID
                } else if let modelID, !options.contains(where: { $0.id == modelID }) {
                    self.modelID = nil
                }
                models = options
                loaded = key
                problem = nil
            } catch {
                guard !Task.isCancelled, isPresented(), readKey == key else { return }
                loaded = nil
                problem = SeerStore.describe(error)
            }
        }
    }
}

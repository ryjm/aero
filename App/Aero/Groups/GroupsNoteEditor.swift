import AeroKit
import SwiftUI

struct NoteSheetHost: ViewModifier {
    @Bindable var desk: GroupsNoteDesk

    func body(content: Content) -> some View {
        content.sheet(item: $desk.presented) { sheet in
            GroupsNoteEditor(sheet: sheet, desk: desk)
        }
    }
}

struct NewNoteButton: View {
    let target: NoteSheet
    let desk: GroupsNoteDesk

    var body: some View {
        Button("New note", systemImage: "square.and.pencil") {
            desk.open(target.nest, title: target.title)
        }
        .accessibilityIdentifier("groups-toolbar-new-note")
    }
}

enum NoteField: Hashable {
    case title
    case cover
    case body
}

struct GroupsNoteEditor: View {
    let sheet: NoteSheet
    let desk: GroupsNoteDesk
    @State private var draft: NoteDraft
    @State private var mode: NoteMode
    @State private var coverOpen: Bool
    @State private var confirming = false
    @FocusState private var focus: NoteField?

    init(sheet: NoteSheet, desk: GroupsNoteDesk) {
        self.sheet = sheet
        self.desk = desk
        let saved = desk.draft(sheet.nest)
        _draft = State(initialValue: saved)
        _mode = State(initialValue: sheet.mode)
        _coverOpen = State(initialValue: !saved.cover.isEmpty)
    }

    private var nest: ChannelNest { sheet.nest }
    private var phase: NotePhase { desk.phase(nest) }
    private var posting: Bool { phase == .posting }

    private var reason: String? {
        guard !posting, !draft.isBlank else { return nil }
        return draft.issue?.reason
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                NoteModePicker(mode: $mode)
                page
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .top, spacing: 0) {
                NoteStatus(phase: phase, reason: reason, retry: post)
            }
            .navigationTitle(sheet.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarItems }
        }
        .tint(Lantern.color)
        .interactiveDismissDisabled(posting)
        .onChange(of: draft) { _, value in
            desk.setDraft(value, for: nest)
        }
        .accessibilityIdentifier("groups-note-editor")
    }

    @ViewBuilder private var page: some View {
        switch mode {
        case .write:
            NoteWriteForm(draft: $draft, coverOpen: $coverOpen, focus: $focus, formatting: focus == .body)
                .disabled(posting)
        case .preview:
            NotePreview(draft: draft, author: desk.me, now: Date())
        }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", systemImage: "xmark") { cancel() }
                .labelStyle(.iconOnly)
                .disabled(posting)
                .accessibilityIdentifier("groups-note-cancel")
                .confirmationDialog("Discard this note?", isPresented: $confirming, titleVisibility: .hidden) {
                    Button("Discard", role: .destructive) { desk.discard(nest) }
                    Button("Keep Editing", role: .cancel) {}
                }
        }
        ToolbarItem(placement: .confirmationAction) {
            NotePostButton(posting: posting, issue: draft.issue, post: post)
        }
    }

    private func cancel() {
        if draft.isBlank {
            desk.close()
        } else {
            confirming = true
        }
    }

    private func post() {
        focus = nil
        desk.setDraft(draft, for: nest)
        let desk = desk
        let nest = nest
        Task { await desk.post(nest) }
    }
}

private struct NotePostButton: View {
    let posting: Bool
    let issue: NoteDraftIssue?
    let post: @MainActor () -> Void

    var body: some View {
        if posting {
            ProgressView()
                .accessibilityLabel("Posting…")
                .accessibilityIdentifier("groups-note-posting")
        } else {
            Button("Post note", systemImage: "arrow.up.circle.fill") { post() }
                .labelStyle(.iconOnly)
                .disabled(issue != nil)
                .accessibilityHint(issue?.reason ?? "")
                .accessibilityIdentifier("groups-note-post")
        }
    }
}

private struct NoteModePicker: View {
    @Binding var mode: NoteMode

    var body: some View {
        Picker("Mode", selection: $mode) {
            Text("Write").tag(NoteMode.write)
            Text("Preview").tag(NoteMode.preview)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: NoteType.column)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("groups-note-mode")
    }
}

private struct NoteStatus: View {
    let phase: NotePhase
    let reason: String?
    let retry: @MainActor () -> Void

    var body: some View {
        switch phase {
        case .failed:
            failed
        case .editing, .posting:
            if let reason {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: NoteType.column, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("groups-note-reason")
            }
        }
    }

    private var failed: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                message
                Spacer(minLength: 8)
                retryButton
            }
            VStack(alignment: .leading, spacing: 8) {
                message
                retryButton
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groups-note-failed")
    }

    private var message: some View {
        Label("Couldn't post your note. Your ship didn't answer.", systemImage: "exclamationmark.circle")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var retryButton: some View {
        Button("Retry") { retry() }
            .buttonStyle(.borderedProminent)
            .font(.footnote.weight(.semibold))
            .fixedSize()
            .accessibilityIdentifier("groups-note-retry")
    }
}

private struct NoteWriteForm: View {
    @Binding var draft: NoteDraft
    @Binding var coverOpen: Bool
    var focus: FocusState<NoteField?>.Binding
    let formatting: Bool

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                NoteTitleField(title: $draft.title, focus: focus)
                NoteCoverField(cover: $draft.cover, open: $coverOpen, focus: focus)
                    .padding(.top, 6)
                NoteBodyField(text: $draft.body, focus: focus, formatting: formatting)
                    .padding(.top, 22)
            }
            .frame(maxWidth: NoteType.column, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .task {
            if draft.isBlank { focus.wrappedValue = .title }
        }
    }
}

private struct NoteTitleField: View {
    @Binding var title: String
    var focus: FocusState<NoteField?>.Binding

    var body: some View {
        TextField("Title", text: $title, axis: .vertical)
            .font(NoteType.title)
            .focused(focus, equals: .title)
            .submitLabel(.next)
            .onChange(of: title) { _, value in
                guard value.contains(where: { $0.isNewline }) else { return }
                title = value.filter { !$0.isNewline }
                focus.wrappedValue = .body
            }
            .accessibilityIdentifier("groups-note-title-field")
    }
}

private struct NoteCoverField: View {
    @Binding var cover: String
    @Binding var open: Bool
    var focus: FocusState<NoteField?>.Binding

    var body: some View {
        if open {
            expanded
        } else {
            add
        }
    }

    private var add: some View {
        Button {
            open = true
            focus.wrappedValue = .cover
        } label: {
            Label("Add cover", systemImage: "photo")
                .font(.subheadline)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("groups-note-add-cover")
    }

    private var expanded: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                TextField("Cover image link", text: $cover)
                    .font(.subheadline)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused(focus, equals: .cover)
                    .onSubmit { focus.wrappedValue = .body }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("groups-note-cover-field")
                Button {
                    cover = ""
                    open = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove cover")
                .accessibilityIdentifier("groups-note-remove-cover")
            }
            if let url = NoteDraft.coverURL(cover) {
                ImageBlock(src: url, ratio: 16.0 / 9.0, alt: "Cover")
            }
        }
    }
}

private struct NoteBodyField: View {
    @Binding var text: String
    var focus: FocusState<NoteField?>.Binding
    let formatting: Bool

    var body: some View {
        editor
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Write your note")
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    @ViewBuilder private var editor: some View {
        if #available(iOS 18.0, *) {
            SelectingBodyEditor(text: $text, focus: focus, formatting: formatting)
        } else {
            PlainBodyEditor(text: $text, focus: focus, formatting: formatting)
        }
    }
}

private struct NoteBodyStyle: ViewModifier {
    var focus: FocusState<NoteField?>.Binding

    func body(content: Content) -> some View {
        content
            .font(.body)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .focused(focus, equals: .body)
            .frame(minHeight: 240, alignment: .topLeading)
            .padding(.horizontal, -5)
            .accessibilityLabel("Note")
            .accessibilityIdentifier("groups-note-body")
    }
}

@available(iOS 18.0, *)
private struct SelectingBodyEditor: View {
    @Binding var text: String
    var focus: FocusState<NoteField?>.Binding
    let formatting: Bool
    @State private var selection: TextSelection?

    var body: some View {
        TextEditor(text: $text, selection: $selection)
            .modifier(NoteBodyStyle(focus: focus))
            .toolbar {
                NoteFormatBar(visible: formatting) { format in apply(format) }
            }
    }

    private func apply(_ format: NoteFormat) {
        var range: Range<Int>?
        if let selection, case let .selection(indices) = selection.indices {
            range = NoteOffsets.offsets(indices, in: text)
        }
        let edit = format.apply(to: text, selection: range)
        text = edit.text
        selection = TextSelection(range: NoteOffsets.indices(edit.selection, in: edit.text))
    }
}

private struct PlainBodyEditor: View {
    @Binding var text: String
    var focus: FocusState<NoteField?>.Binding
    let formatting: Bool

    var body: some View {
        TextEditor(text: $text)
            .modifier(NoteBodyStyle(focus: focus))
            .toolbar {
                NoteFormatBar(visible: formatting) { format in
                    text = format.apply(to: text, selection: nil).text
                }
            }
    }
}

private struct NoteFormatBar: ToolbarContent {
    let visible: Bool
    let apply: @MainActor (NoteFormat) -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            if visible {
                ForEach(NoteFormat.allCases) { format in
                    Button(format.label, systemImage: format.symbol) { apply(format) }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityIdentifier("groups-note-format-\(format.rawValue)")
                }
                Spacer()
            }
        }
    }
}

private struct NotePreview: View {
    let draft: NoteDraft
    let author: Ship?
    let now: Date

    var body: some View {
        ScrollView(.vertical) {
            if let message {
                NoteArticle(title: title, cover: NoteDraft.coverURL(draft.cover), message: message, now: now)
                    .frame(maxWidth: NoteType.column, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityIdentifier("groups-note-preview")
    }

    private var title: String? {
        let clean = draft.cleanTitle
        return clean.isEmpty ? nil : clean
    }

    private var message: Message? {
        guard let author, let id = PostID("0") else { return nil }
        return Message(
            id: id,
            author: Author(ship: author),
            sent: now,
            content: GroupsPostsWire.story(GroupsNoteMarkdown.story(draft.body)),
            reactions: []
        )
    }
}

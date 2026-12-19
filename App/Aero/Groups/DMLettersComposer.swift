import AeroKit
import SwiftUI

struct DMLetterComposer: View {
    let store: DMConversation
    let parent: DMLetter?
    let title: String
    @FocusState private var focused: Bool
    @State private var sent = false
    @Environment(\.groupsNames) private var names
    @Environment(\.dynamicTypeSize) private var typeSize

    private var draft: Binding<String> {
        Binding(
            get: { store.draft(parent?.id) },
            set: { store.setDraft($0, parent: parent?.id) }
        )
    }

    private var identifier: String {
        parent == nil ? "groups-dm-composer" : "groups-dm-reply-composer"
    }

    private var placeholder: String {
        let recipient = parent?.message.map { names.name($0.author) } ?? title
        if typeSize.isAccessibilitySize || recipient.count > 22 {
            return parent == nil ? "Message" : "Reply"
        }
        return parent == nil ? "Write to \(recipient)" : "Reply to \(recipient)"
    }

    var body: some View {
        let ready = ComposerRules.showsSend(text: draft.wrappedValue, me: store.me, sending: store.sending)
        VStack(spacing: GroupsStyle.Space.tight) {
            if let error = store.error {
                HStack {
                    Text(error)
                        .font(GroupsStyle.meta)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        store.error = nil
                    } label: {
                        Image(systemName: "xmark")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Dismiss")
                }
                .padding(.leading, GroupsStyle.Space.inset)
                .background(.regularMaterial, in: .rect(cornerRadius: GroupsStyle.Radius.surface))
            }
            ComposerEntry(
                placeholder: placeholder, text: draft, focused: $focused,
                shown: ready, identifier: identifier, height: 44, sending: store.sending
            ) {
                let message = draft.wrappedValue
                Task {
                    if await store.send(message, parent: parent?.id) { sent.toggle() }
                }
            }
            .padding(3)
            .modifier(LetterGlass())
        }
        .padding(.horizontal, GroupsStyle.Space.regular)
        .padding(.vertical, GroupsStyle.Space.compact)
        .frame(maxWidth: 680)
        .sensoryFeedback(GroupsStyle.Haptic.send, trigger: sent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

private struct LetterGlass: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
        if #available(iOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(Color(.separator).opacity(0.38), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        }
    }
}

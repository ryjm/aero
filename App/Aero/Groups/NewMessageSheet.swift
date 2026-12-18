import AeroKit
import SwiftUI
import UIKit

struct NewMessageSheet: View {
    private let names: GroupsNames
    private let contacts: [Ship]
    private let start: @MainActor ([Ship]) async throws -> Void
    @State private var recipients: NewMessageRecipients
    @State private var starting = false
    @State private var failed = false
    @State private var submitted = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass

    private static let failure = "Couldn’t start the conversation. Try again."

    init(names: GroupsNames, me: Ship, start: @escaping @MainActor ([Ship]) async throws -> Void) {
        self.names = names
        contacts = NewMessageRecipients.contacts(names, excluding: me)
        self.start = start
        _recipients = State(initialValue: NewMessageRecipients(me: me))
    }

    var body: some View {
        let matches = recipients.matches(contacts, names: names)
        let targets = recipients.targets(matching: matches)
        let pin = heightClass != .compact && !typeSize.isAccessibilitySize
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: pin ? [.sectionHeaders] : []) {
                heading
                Section {
                    suggestions(matches)
                } header: {
                    recipientField(matches: matches)
                        .padding(.vertical, GroupsStyle.Space.compact)
                        .background(.background)
                }
            }
            .padding(.horizontal, GroupsStyle.Space.inset)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { startButton(targets) }
        .disabled(starting)
        .interactiveDismissDisabled(starting)
        .presentationDragIndicator(.visible)
        .environment(\.shipProfiles, names.contacts)
        .tint(Lantern.color)
        .sensoryFeedback(.selection, trigger: recipients.selected)
        .sensoryFeedback(GroupsStyle.Haptic.failure, trigger: failed) { _, failed in failed }
        .onChange(of: recipients) {
            submitted = false
            failed = false
        }
    }

    private var heading: some View {
        HStack(spacing: GroupsStyle.Space.compact) {
            Text("New message")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, GroupsStyle.Space.tight)
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                closeIcon
            }
            .buttonStyle(.plain)
            .font(.title2)
            .accessibilityLabel("Cancel")
            .accessibilityIdentifier("groups-new-message-cancel")
        }
        .padding(.top, GroupsStyle.Space.regular)
    }

    private var closeIcon: some View {
        Image(systemName: "xmark.circle.fill")
            .foregroundStyle(.secondary)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func recipientField(matches: [Ship]) -> some View {
        let stacked = typeSize >= .xxLarge || recipients.selected.count > 2
        return VStack(alignment: .leading, spacing: 0) {
            if stacked { tokens }
            HStack(spacing: GroupsStyle.Space.compact) {
                Text("To:")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                if !stacked { tokens.layoutPriority(1) }
                TextField(recipients.selected.isEmpty ? "Name or @p" : "@p", text: $recipients.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focused)
                    .frame(minWidth: 80, minHeight: 44)
                    .onSubmit {
                        submitted = true
                        recipients.commit(matching: matches)
                        focused = true
                    }
                    .accessibilityLabel("To")
                    .accessibilityHint("Search contacts or enter a ship name.")
                    .accessibilityIdentifier("groups-new-message-to")
                if !recipients.query.isEmpty {
                    Button {
                        recipients.query = ""
                        focused = true
                    } label: {
                        closeIcon
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("groups-new-message-clear")
                }
            }
        }
        .padding(.horizontal, GroupsStyle.Space.regular)
        .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: GroupsStyle.Radius.surface))
    }

    @ViewBuilder private var tokens: some View {
        if !recipients.selected.isEmpty {
            ViewThatFits(in: .horizontal) {
                tokenRow
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) { tokenRow }
                        .scrollIndicators(.hidden)
                        .onChange(of: recipients.selected, initial: true) { _, selected in
                            if let ship = selected.last { proxy.scrollTo(ship, anchor: .trailing) }
                        }
                }
            }
        }
    }

    private var tokenRow: some View {
        HStack(spacing: GroupsStyle.Space.tight) {
            ForEach(recipients.selected, id: \.self) { ship in
                token(ship)
                    .id(ship)
            }
        }
    }

    private func token(_ ship: Ship) -> some View {
        Button {
            recipients.remove(ship)
        } label: {
            HStack(spacing: GroupsStyle.Space.tight) {
                GroupsAvatar(subject: .author(Author(ship: ship)), size: 22)
                Text(names.name(ship))
                    .font(GroupsStyle.preview.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 210)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, GroupsStyle.Space.tight)
            .padding(.trailing, GroupsStyle.Space.compact)
            .padding(.vertical, GroupsStyle.Space.tight)
            .background(.background, in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(spoken(ship))")
        .accessibilityIdentifier("groups-new-message-token-\(ship.name)")
    }

    @ViewBuilder private func suggestions(_ matches: [Ship]) -> some View {
        if recipients.selected.contains(recipients.me) || recipients.address.map({ !recipients.canChoose($0) }) == true {
            hint("Your ship is already included in group DMs.")
        } else if matches.isEmpty {
            hint("Enter a valid ship name, such as ~zod.", error: submitted)
        } else if recipients.query.isEmpty {
            GroupsSectionHeader(title: "Contacts")
                .padding(GroupsStyle.Space.tight)
        } else if submitted && recipients.targets(matching: matches) == nil {
            hint("Choose a contact or enter a full ship name.", error: true)
        }
        ForEach(matches, id: \.self) { ship in
            contact(ship)
        }
    }

    private func hint(_ text: String, error: Bool = false) -> some View {
        Text(text)
            .font(GroupsStyle.meta)
            .foregroundStyle(error ? Color.red : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(GroupsStyle.Space.tight)
            .accessibilityIdentifier("groups-new-message-hint")
    }

    private func spoken(_ ship: Ship) -> String {
        let title = names.name(ship)
        return title == ship.name ? title : "\(title), \(ship.name)"
    }

    private func contact(_ ship: Ship) -> some View {
        let selected = recipients.selected.contains(ship)
        let avatar = GroupsAvatar(subject: .author(Author(ship: ship)), size: 40)
        let check = Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .foregroundStyle(selected ? Lantern.color : Color(.tertiaryLabel))
            .animation(GroupsStyle.Motion.snappy.animation(reduceMotion: reduceMotion), value: selected)
        return Button {
            recipients.toggle(ship)
        } label: {
            VStack(alignment: .leading, spacing: GroupsStyle.Space.tight) {
                HStack(spacing: GroupsStyle.Space.regular) {
                    avatar
                    if typeSize.isAccessibilitySize {
                        Spacer()
                    } else {
                        identity(ship)
                    }
                    check
                }
                if typeSize.isAccessibilitySize { identity(ship) }
            }
            .padding(.vertical, GroupsStyle.Space.compact)
            .padding(.horizontal, GroupsStyle.Space.tight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!recipients.canChoose(ship))
        .accessibilityLabel(spoken(ship))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("groups-new-message-contact-\(ship.name)")
    }

    private func identity(_ ship: Ship) -> some View {
        let title = names.name(ship)
        return VStack(alignment: .leading, spacing: GroupsStyle.Space.hairline) {
            Text(title)
                .font(GroupsStyle.rowTitle.weight(.medium))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            if title != ship.name {
                Text(ship.name)
                    .font(GroupsStyle.meta.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func startButton(_ targets: [Ship]?) -> some View {
        let count = targets?.count ?? recipients.selected.count
        let label = count > 1 ? "Start group DM · \(count.formatted())" : "Start DM"
        let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
        return VStack(spacing: GroupsStyle.Space.compact) {
            if failed {
                Text(Self.failure)
                    .font(GroupsStyle.meta)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("groups-new-message-error")
            }
            Button {
                if let targets { begin(targets) }
            } label: {
                HStack {
                    if starting { ProgressView().tint(Color(.systemBackground)) }
                    Text(label)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, GroupsStyle.Space.inset)
                .padding(.vertical, GroupsStyle.Space.regular)
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(targets == nil ? Color.secondary : Color(.systemBackground))
                .background(targets == nil ? Color(.tertiarySystemFill) : Lantern.color, in: shape)
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .disabled(targets == nil)
            .accessibilityLabel(starting ? "Starting conversation" : label)
            .accessibilityIdentifier("groups-new-message-start")
        }
        .padding(.vertical, GroupsStyle.Space.compact)
        .padding(.horizontal, GroupsStyle.Space.inset)
        .background(.background)
    }

    private func begin(_ targets: [Ship]) {
        guard !starting else { return }
        focused = false
        starting = true
        failed = false
        Task {
            do {
                try await start(targets)
                dismiss()
            } catch {
                starting = false
                failed = true
                AccessibilityNotification.Announcement(Self.failure).post()
            }
        }
    }
}

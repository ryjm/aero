import AeroKit
import SwiftUI
import UrgitKit

struct ForgeRefSheet: View {
    let refs: RefList
    var title = "Switch branch"
    let choose: @MainActor (RefName) -> Void
    let close: @MainActor () -> Void
    @State private var query = ""
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            Group {
                if refs.needsSearch {
                    list.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Branch or tag")
                } else {
                    list
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Close", systemImage: "xmark", action: close)
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("forge-branches-close")
                }
            }
            .modifier(SideToolbars(followsSideStatus: false))
        }
        .tint(.tide)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(ForgeInk.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-branches")
    }

    private var shown: RefList { refs.filtered(query) }

    private var list: some View {
        List {
            if shown.isEmpty {
                Text(refs.isEmpty ? "No branches yet" : "No branch or tag matches")
                    .font(.subheadline)
                    .foregroundStyle(ForgeInk.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("forge-branches-empty")
            }
            if !shown.branches.isEmpty {
                Section("Branches") {
                    ForEach(shown.branches) { choice in
                        row(choice)
                            .listRowBackground(ForgeInk.wash)
                    }
                }
            }
            if !shown.tags.isEmpty {
                Section("Tags") {
                    ForEach(shown.tags) { choice in
                        row(choice)
                            .listRowBackground(ForgeInk.wash)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ForgeInk.surface)
    }

    private func naming(_ choice: RefChoice) -> some View {
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(large ? choice.name.short.softWrapped : choice.name.short)
                .font(.body.weight(choice.isCurrent ? .semibold : .regular))
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            if choice.isDefault {
                Text("default")
                    .font(.footnote)
                    .foregroundStyle(ForgeInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func label(_ choice: RefChoice) -> String {
        let name = choice.name.kind == .tag ? "Tag \(choice.name.short)" : choice.name.short
        return choice.isDefault ? "\(name), default" : name
    }

    private func row(_ choice: RefChoice) -> some View {
        Button {
            choose(choice.name)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                naming(choice)
                Spacer(minLength: 0)
                if choice.isCurrent {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.tide)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label(choice))
        .accessibilityAddTraits(choice.isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("forge-ref-\(choice.name.full)")
    }
}

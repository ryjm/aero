import SwiftUI

extension StackKey {
    var address: String { "\(owner.name)/\(name.rawValue)" }
}

extension SeerStore {
    var libraryActionsDisabled: Bool { mutationPending || !acceptsLibraryWrites }
}

struct SeerLibraryReload: View {
    let store: SeerStore
    var problem: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem { Text(problem).fixedSize(horizontal: false, vertical: true) }
            Button("Reload") { Task { await store.refreshLibrary() } }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("seer-reload-library")
        }
    }
}

/// The receipt belongs to the module, not to the screen that sent the form.
struct SeerMutationStatus: View {
    let store: SeerStore
    @State private var hidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if store.mutationPending || (!hidden && store.mutationMessage != nil) {
                ViewThatFits(in: .vertical) {
                    notice.fixedSize(horizontal: false, vertical: true)
                    ScrollView { notice }.frame(height: 170)
                }
                .frame(maxHeight: 170)
                .fixedSize(horizontal: false, vertical: true)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: store.mutationPending)
        .onChange(of: store.mutationPending) { if store.mutationPending { hidden = false } }
        .onChange(of: store.mutationMessage) {
            hidden = false
            if let message = store.mutationMessage { AccessibilityNotification.Announcement(message).post() }
        }
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let message = store.mutationMessage, !store.mutationPending || store.mutationUnknown {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("seer-notice")
            }
            if store.mutationUnknown {
                Button("Check result") { _ = store.checkMutation() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("seer-check-mutation")
            } else if store.mutationPending {
                ProgressView(store.mutationMessage ?? "Waiting for your ship")
            } else {
                Button("Dismiss") { hidden = true }
            }
        }
        .font(.subheadline)
        .foregroundStyle(Color(uiColor: .label))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

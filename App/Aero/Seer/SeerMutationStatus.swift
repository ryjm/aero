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
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.seerOpenSettings) private var openSettings

    var body: some View {
        Group {
            if !store.mutationFormPresented && (store.mutationPending || (!hidden && store.mutationMessage != nil)) {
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
        .onChange(of: store.mutationMessage) { hidden = false }
        .onChange(of: store.mutationOutcomeMessage) { _, message in
            if !store.mutationFormPresented, let message {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    private var outcomeMessage: String? {
        store.mutationPending && !store.mutationUnknown ? nil : store.mutationMessage
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 6) {
            if typeSize.isAccessibilitySize { actions }
            if let message = outcomeMessage {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("seer-notice")
            }
            if !typeSize.isAccessibilitySize { actions }
        }
        .font(.subheadline)
        .foregroundStyle(Color(uiColor: .label))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var actions: some View {
        if store.mutationUnknown {
            ViewThatFits(in: .horizontal) {
                HStack { recoveryButtons }.fixedSize()
                VStack(alignment: .leading) { recoveryButtons }
            }
            .buttonStyle(.bordered)
        } else if store.mutationPending {
            ProgressView(store.mutationMessage ?? "Waiting for your ship")
        } else {
            if store.mutationNeedsSettings, let openSettings {
                Button("Open Settings", action: openSettings)
                    .accessibilityIdentifier("seer-library-settings")
            }
            Button("Dismiss") { hidden = true }
        }
    }

    @ViewBuilder private var recoveryButtons: some View {
        Button("Check result") { _ = store.checkMutation() }
            .accessibilityIdentifier("seer-check-mutation")
        Button("Stop waiting") { store.stopWaitingForMutation() }
            .accessibilityHint("Releases this request and reloads the library. Its outcome is still unknown.")
            .accessibilityIdentifier("seer-stop-waiting")
    }
}

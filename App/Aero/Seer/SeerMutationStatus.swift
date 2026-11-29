import SwiftUI
import UIKit

extension StackKey {
    var address: String { "\(owner.name)/\(name.rawValue)" }
}

extension SeerStore {
    var libraryActionsDisabled: Bool { mutationPending || !acceptsLibraryWrites || history.retirementHold != nil || hasOutstandingAssistantOrInboxForm }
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

private struct SeerSheetMutationStatus: ViewModifier {
    let store: SeerStore
    @State private var visit = UUID()

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { SeerMutationStatus(store: store, owner: visit) }
            .onAppear { if !store.mutationSheets.contains(visit) { store.mutationSheets.append(visit) } }
            .onDisappear { store.mutationSheets.removeAll { $0 == visit } }
    }
}

extension View {
    func seerSheetMutationStatus(_ store: SeerStore) -> some View {
        modifier(SeerSheetMutationStatus(store: store))
    }
}

/// The receipt belongs to the module, not to the screen that sent the form.
struct SeerMutationStatus: View {
    let store: SeerStore
    var openReview: (() -> Void)?
    var owner: UUID?
    @State private var hidden = false
    @State private var showingDetails = false
    @State private var settingsAfterDismissal = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.seerOpenSettings) private var openSettings

    private var visible: Bool { !store.mutationFormPresented && store.mutationSheets.last == owner }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if visible, store.review.hasPendingIntent, let openReview {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Library edits are paused while your answer is unconfirmed.")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("seer-grade-lock-reason")
                    Button("Open Review", action: openReview)
                        .buttonStyle(SeerSecondaryButtonStyle())
                        .accessibilityIdentifier("seer-grade-lock-review")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            if visible, store.assistantWaitsForPreviousForm, owner != nil || store.hasOutstandingAssistantOrInboxForm {
                Button("Check previous request") { _ = store.checkAssistantRequest() }
                    .buttonStyle(SeerSecondaryButtonStyle())
                    .accessibilityHint("Reads the original result without sending another request.")
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
            }
            if visible && (store.mutationPending || (!hidden && store.mutationMessage != nil)) {
                if typeSize.isAccessibilitySize {
                    Button(detailTitle) { showingDetails = true }
                        .buttonStyle(SeerSecondaryButtonStyle())
                        .accessibilityHint("Opens the request details and available actions.")
                        .accessibilityIdentifier("seer-library-status-details")
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                } else {
                    notice(inSheet: false)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .sheet(isPresented: $showingDetails, onDismiss: {
            if settingsAfterDismissal {
                settingsAfterDismissal = false
                openSettings?()
            }
        }) {
            NavigationStack {
                notice(inSheet: true)
                    .navigationTitle("Library request")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            SeerSheetClose(title: "Close") { showingDetails = false }
                        }
                    }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: store.mutationPending)
        .onChange(of: store.mutationPending) { if store.mutationPending { hidden = false } }
        .onChange(of: store.mutationMessage) { hidden = false }
        .onChange(of: visible ? store.pendingMutationAnnouncement : nil, initial: true) { _, message in
            if let message {
                store.didPresentMutationOutcome()
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    private var detailTitle: String {
        if store.mutationUnknown { return "Unconfirmed request" }
        if store.mutationNeedsSettings { return "Receipt limit" }
        if store.mutationPending { return "Request pending" }
        return "Request result"
    }

    private var outcomeMessage: String? {
        store.mutationPending && !store.mutationUnknown ? nil : store.mutationMessage
    }

    @ViewBuilder private func outcomeText(_ style: UIFont.TextStyle) -> some View {
        if let message = outcomeMessage {
            SeerReadingLabel(text: message, id: "seer-notice", textStyle: style, alignment: .left)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func notice(inSheet: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if inSheet {
                actions
                ScrollView { outcomeText(.body) }
                    .scrollBounceBehavior(.basedOnSize)
                    .accessibilitySortPriority(1)
            } else {
                outcomeText(.subheadline)
                actions
            }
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
            .buttonStyle(SeerSecondaryButtonStyle())
        } else if store.mutationPending {
            ProgressView(store.mutationMessage ?? "Waiting for your ship")
        } else {
            if store.mutationNeedsSettings, let openSettings {
                Button("Open Settings") {
                    if showingDetails {
                        settingsAfterDismissal = true
                        showingDetails = false
                    } else {
                        openSettings()
                    }
                }
                .buttonStyle(SeerSecondaryButtonStyle())
                .accessibilityIdentifier("seer-library-settings")
            }
            Button("Dismiss") {
                showingDetails = false
                hidden = true
            }
            .buttonStyle(SeerSecondaryButtonStyle())
            .accessibilityIdentifier("seer-library-dismiss")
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

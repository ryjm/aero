import SwiftUI

/// Keep the consequence and the named destructive action in the same scrollable form at AX sizes.
struct SeerConfirmation: View {
    let title: String
    let message: String
    let action: String
    let identifier: String
    var cancelTitle = "Cancel"
    var enabled = true
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        Form {
            Text(message)
                .foregroundStyle(Color(uiColor: .label))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("seer-confirm-consequence")
            Button(role: .destructive, action: confirm) {
                Text(action)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(SeerTone.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(!enabled)
            .accessibilityIdentifier(identifier)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(cancelTitle, action: cancel).keyboardShortcut(.cancelAction)
            }
        }
    }
}

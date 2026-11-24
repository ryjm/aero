import SwiftUI

/// A toolbar control uses the large content viewer when the navigation bar cannot grow.
struct SeerSheetClose: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "xmark")
                .labelStyle(.iconOnly)
        }
        .accessibilityShowsLargeContentViewer { Text(title) }
        .keyboardShortcut(.cancelAction)
    }
}

/// Keep the consequence and the named destructive action in the same scrollable form at AX sizes.
struct SeerConfirmation: View {
    let title: String
    let message: String
    let action: String
    let identifier: String
    var cancelTitle: String? = nil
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
            if let cancelTitle {
                Button(cancelTitle, action: cancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if cancelTitle == nil {
                ToolbarItem(placement: .cancellationAction) {
                    SeerSheetClose(title: "Cancel", action: cancel)
                }
            }
        }
    }
}

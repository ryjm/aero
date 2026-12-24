import SwiftUI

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

struct SeerConfirmation: View {
    let title: String
    let message: String?
    let action: String
    let identifier: String
    var cancelTitle: String? = nil
    var disabledReason: String? = nil
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if cancelTitle != nil {
                    SeerReadingLabel(text: title, id: "seer-confirm-title", heading: true, alignment: .left)
                }
                if let message {
                    SeerReadingLabel(text: message, id: "seer-confirm-consequence", alignment: .left)
                }
                Button(action, role: .destructive, action: confirm)
                    .buttonStyle(SeerButtonStyle(.destructive))
                    .disabled(disabledReason != nil)
                    .accessibilityIdentifier(identifier)
                if let disabledReason {
                    SeerReadingLabel(text: disabledReason, textStyle: .footnote, alignment: .left)
                }
                if let cancelTitle {
                    Button(cancelTitle, action: cancel)
                        .buttonStyle(SeerButtonStyle(.quiet))
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle(cancelTitle == nil ? title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(cancelTitle == nil ? .automatic : .hidden, for: .navigationBar)
        .toolbar {
            if cancelTitle == nil {
                ToolbarItem(placement: .cancellationAction) {
                    SeerSheetClose(title: "Cancel", action: cancel)
                }
            }
        }
    }
}

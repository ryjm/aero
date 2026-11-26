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
    var disabledReason: String? = nil
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SeerReadingLabel(text: message, id: "seer-confirm-consequence", alignment: .left)
                Button(action, role: .destructive, action: confirm)
                    .buttonStyle(SeerDestructiveButtonStyle())
                    .disabled(disabledReason != nil)
                    .accessibilityIdentifier(identifier)
                if let disabledReason {
                    SeerReadingLabel(text: disabledReason, textStyle: .footnote, alignment: .left)
                }
                if let cancelTitle {
                    Button(cancelTitle, action: cancel)
                        .buttonStyle(SeerSecondaryButtonStyle())
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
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

private struct SeerDestructiveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(enabled ? .white : Color(uiColor: .label))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(enabled ? SeerTone.destructiveFill : Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

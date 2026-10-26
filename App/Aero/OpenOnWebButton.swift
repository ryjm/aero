import SwiftUI

struct OpenOnWebButton: View {
    let openWeb: @MainActor () async -> Void
    @State private var requested = false

    var body: some View {
        Button("Open on web") { requested = true }
            .disabled(requested)
            .task(id: requested) {
                if requested { await openWeb() }
            }
    }
}

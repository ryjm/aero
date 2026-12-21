#if DEBUG
import AeroKit
import SwiftUI

struct TallyModule: NativeScreen {
    let id: ModuleID
    let version: ModuleVersion

    init() throws {
        id = try ModuleID("tally")
        version = try ModuleVersion("1.0.0")
    }

    @MainActor func makeView(_ context: NativeContext) -> AnyView {
        AnyView(TallyScreen(access: context.access, openWeb: context.openWeb).id(context.id))
    }
}

private struct TallyScreen: View {
    let access: any ShipAccess
    let openWeb: @MainActor () async -> Void
    @State private var count: Int64?
    @State private var sending = false
    @State private var unconfirmed = false

    var body: some View {
        VStack {
            if let count {
                TallyCounter(count: count) {
                    sending = true
                    Task { await increment() }
                }
                .disabled(sending)
            } else {
                ProgressView("Connecting to Tally")
            }
        }
        .navigationTitle("Tally")
        .navigationBarTitleDisplayMode(.inline)
        .task { await watch() }
        .alert("Couldn't confirm the change", isPresented: $unconfirmed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check the count before adding again.")
        }
    }

    private func increment() async {
        defer { sending = false }
        do {
            try await access.poke(app: Term("tally"), mark: Term("json"), json: .string("increment"))
        } catch {
            unconfirmed = true
        }
    }

    private func watch() async {
        do {
            let app = try Term("tally")
            let path = try ShipPath("/count")
            let watch = try await access.subscribe(app: app, path: path, ship: nil)
            var latest: Int64 = 0
            for try await event in watch.events {
                if Task.isCancelled { return }
                let value: JSONValue
                switch event {
                case let .fact(_, json, _): value = json
                case .interrupted:
                    count = nil
                    continue
                case .watchAck(_, .ok): value = try await access.scry(app: app, path: path)
                case .kick, .watchAck(_, .err), .pokeAck: continue
                }
                guard case let .int(number) = value, number >= 0 else { break }
                latest = max(latest, number)
                count = latest
            }
        } catch is CancellationError {
            return
        } catch {
            count = nil
        }
        if !Task.isCancelled { await openWeb() }
    }
}

private struct TallyCounter: View {
    let count: Int64
    let add: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var size = 88.0

    var body: some View {
        VStack(spacing: 28) {
            Text(count, format: .number)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.18)
                .accessibilityLabel("Count")
                .accessibilityValue(count.formatted())
            Button("Add 1", action: add)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding()
    }
}

#Preview("Tally") {
    @Previewable @State var count: Int64 = 0
    TallyCounter(count: count) { count += 1 }
}
#endif

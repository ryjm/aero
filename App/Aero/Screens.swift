import AeroKit
import SwiftUI

struct ShellView: View {
    let shell: ShipShell
    @State private var urlText = ""
    @State private var codeText = ""

    var body: some View {
        NavigationStack {
            switch shell.connection {
            case .signedOut:
                connectForm(failure: nil, busy: false)
            case .connecting:
                connectForm(failure: nil, busy: true)
            case let .failed(_, failure):
                connectForm(failure: failure, busy: false)
            case let .ready(address, _, list):
                ChargeListView(shell: shell, address: address, list: list)
            }
        }
        .onChange(of: shell.connection) { _, next in
            if case let .failed(address, _) = next, urlText.isEmpty {
                urlText = address.url.absoluteString
            }
        }
    }

    private func connectForm(failure: ConnectionFailure?, busy: Bool) -> some View {
        ConnectForm(
            shell: shell,
            failure: failure,
            busy: busy,
            urlText: $urlText,
            codeText: $codeText
        )
    }
}

private struct ConnectForm: View {
    let shell: ShipShell
    let failure: ConnectionFailure?
    let busy: Bool
    @Binding var urlText: String
    @Binding var codeText: String

    var body: some View {
        Form {
            if let failure {
                Text(failureMessage(failure))
            }
            if busy {
                ProgressView("Connecting")
            }
            TextField("Ship URL", text: $urlText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("ship-url")
            SecureField("Access code", text: $codeText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("access-code")
            Button("Connect") {
                let submittedURL = urlText
                let submittedCode = codeText
                codeText = ""
                Task { await shell.connect(urlText: submittedURL, codeText: submittedCode) }
            }
        }
    }

    private func failureMessage(_ failure: ConnectionFailure) -> String {
        switch failure {
        case .rejected:
            return "That code was rejected."
        case .unreachable:
            return "The ship could not be reached."
        case .storage:
            return "The saved code could not be removed."
        }
    }
}

struct ChargeListView: View {
    let shell: ShipShell
    let address: ShipAddress
    let list: ChargeList

    var body: some View {
        List {
            switch list {
            case .loading:
                ProgressView()
            case let .loaded(charges):
                ForEach(charges, id: \.desk) { charge in
                    Button {
                        Task { await shell.open(charge) }
                    } label: {
                        ChargeRow(charge: charge, ship: address.url)
                    }
                    .buttonStyle(.plain)
                }
            case .failed:
                Text("The charge list could not be loaded.")
            }
        }
        .navigationTitle("Apps")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Disconnect") {
                    Task { await shell.disconnect() }
                }
            }
        }
        .navigationDestination(isPresented: showingOpened) {
            if let opened = shell.opened {
                OpenedView(opened: opened)
            }
        }
    }

    private var showingOpened: Binding<Bool> {
        Binding(
            get: { shell.opened != nil },
            set: { presented in
                if !presented {
                    Task { await shell.closeOpened() }
                }
            }
        )
    }
}

private struct OpenedView: View {
    let opened: Opened

    var body: some View {
        switch opened {
        case let .native(screen, context):
            screen.makeView(context)
        case let .web(seed):
            ShipWebView(seed: seed)
                .id(seed.token)
        }
    }
}

struct ChargeRow: View {
    let charge: Charge
    let ship: URL

    var body: some View {
        HStack(spacing: 12) {
            if let swatch = DocketColor(charge.color) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(red: swatch.red, green: swatch.green, blue: swatch.blue))
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
            }
            if let icon = iconURL(charge.image, on: ship) {
                AsyncImage(url: icon)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            }
            Text(charge.title)
        }
    }
}

struct DocketColor: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    init?(_ raw: String) {
        guard raw.hasPrefix("0x") else { return nil }
        let digits = String(raw.dropFirst(2).filter { $0 != "." })
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        red = Double((value >> 16) & 0xff) / 255
        green = Double((value >> 8) & 0xff) / 255
        blue = Double(value & 0xff) / 255
    }
}

func iconURL(_ image: String?, on ship: URL) -> URL? {
    guard let image, !image.isEmpty else { return nil }
    let resolved: URL?
    if let absolute = URL(string: image), absolute.scheme != nil {
        resolved = absolute
    } else {
        resolved = URL(string: image, relativeTo: ship)?.absoluteURL
    }
    guard let resolved else { return nil }
    let scheme = resolved.scheme?.lowercased()
    guard scheme == "http" || scheme == "https" else { return nil }
    guard !resolved.path.lowercased().hasSuffix(".svg") else { return nil }
    return resolved
}

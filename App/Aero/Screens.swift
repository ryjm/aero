import AeroKit
import SwiftUI

struct ShellView: View {
    let shell: ShipShell
    @State private var urlText = ""
    @State private var codeText = ""

    var body: some View {
        NavigationStack {
            if case let .ready(address, ship, list) = shell.connection {
                ChargeListView(shell: shell, address: address, ship: ship, list: list)
            } else {
                connectForm(failure: failure, busy: busy)
            }
        }
        .onChange(of: shell.connection) { _, next in
            if case let .failed(address, _) = next, urlText.isEmpty {
                urlText = address.url.absoluteString
            }
        }
    }

    private var failure: ConnectionFailure? {
        if case let .failed(_, failure) = shell.connection { return failure }
        return nil
    }

    private var busy: Bool {
        if case .connecting = shell.connection { return true }
        return false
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        OceanPage {
            Headline(text: "Aero", detail: "Your ship, in your pocket.")
        } content: {
            fields
                .padding(20)
                .glassPanel()
        }
        .sensoryFeedback(trigger: failure.map(failureMessage)) { _, next in
            next == nil ? nil : .error
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let failure {
                Label(failureMessage(failure), systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Field(title: "Ship URL") {
                TextField("Ship URL", text: $urlText, prompt: Text(verbatim: "https://sampel-palnet.arvo.network"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .accessibilityIdentifier("ship-url")
            }
            Field(title: "Access code") {
                SecureField("Access code", text: $codeText, prompt: Text(verbatim: "sampel-ticlyt-migfun-falmel"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("access-code")
            }
            Button {
                let submittedURL = urlText
                let submittedCode = codeText
                codeText = ""
                Task { await shell.connect(urlText: submittedURL, codeText: submittedCode) }
            } label: {
                HStack(spacing: 10) {
                    if busy {
                        ProgressView()
                            .tint(Color(.systemBackground))
                    }
                    Text(busy ? "Connecting" : "Connect")
                        .contentTransition(reduceMotion ? .opacity : .numericText())
                }
                .animation(reduceMotion ? OceanSpring.fade : OceanSpring.morph, value: busy)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color(.systemBackground))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .disabled(busy)
            .accessibilityLabel("Connect")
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

private struct Field<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            content
                .font(.body)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

private struct Headline: View {
    let text: String
    let detail: String
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 46

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RevealText(text: text)
                .font(.system(size: size, design: .serif))
                .tracking(-0.5)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.headline.weight(.regular))
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: OceanScrim.spread, style: .continuous)
                .fill(Color.black.opacity(OceanScrim.opacity))
                .padding(-OceanScrim.spread)
                .blur(radius: OceanScrim.blur)
                .accessibilityHidden(true)
        }
    }
}

enum OceanScrim {
    static let opacity = 0.58
    static let blur: CGFloat = 16
    static let spread: CGFloat = 32
    static let lightVeil = 0.06
    static let darkVeil = 0.4
    static let coverage = 0.977

    static func backdrop(over water: DocketColor, veil: Double) -> DocketColor {
        let keep = (1 - veil) * (1 - opacity * coverage)
        return DocketColor(red: water.red * keep, green: water.green * keep, blue: water.blue * keep)
    }
}

private struct OceanPage<Header: View, Content: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                        .padding(.top, 28)
                        .padding(.horizontal, 4)
                    Spacer(minLength: 40)
                    content
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            ZStack(alignment: .top) {
                OceanBackground()
                LinearGradient(stops: [.init(color: .black.opacity(0.6), location: 0), .init(color: .black.opacity(0.45), location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 440)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
        }
        .tint(.tide)
    }
}

private extension View {
    @ViewBuilder
    func hiddenTitle() -> some View {
        if #available(iOS 18.0, *) {
            toolbar(removing: .title)
        } else {
            navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    func glassPanel() -> some View {
        if #available(iOS 26.0, *) {
            background(Color.shore, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        } else {
            background(Color.shore, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        }
    }
}

extension Color {
    static let shore = Color(UIColor { traits in
        let shore = traits.userInterfaceStyle == .dark ? DocketColor.shoreDark : DocketColor.shoreLight
        return UIColor(red: shore.red, green: shore.green, blue: shore.blue, alpha: 1)
    })

    static let tide = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.62, green: 0.89, blue: 0.84, alpha: 1)
            : UIColor(red: 0.05, green: 0.31, blue: 0.36, alpha: 1)
    })
}

struct ChargeListView: View {
    let shell: ShipShell
    let address: ShipAddress
    let ship: Ship
    let list: ChargeList
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var opening = 0

    var body: some View {
        OceanPage {
            let host = address.url.host() ?? address.url.absoluteString
            Headline(text: ship.name, detail: "Connected at \(host)")
        } content: {
            rows
                .glassPanel()
        }
        .navigationTitle("Apps")
        .hiddenTitle()
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await shell.disconnect() }
                } label: {
                    Text("Disconnect")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.55), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Disconnect")
                .accessibilityIdentifier("home-disconnect")
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: opening)
        .sensoryFeedback(.success, trigger: loaded)
        .navigationDestination(isPresented: showingOpened) {
            if let opened = shell.opened {
                OpenedView(opened: opened)
            }
        }
    }

    @ViewBuilder
    private var rows: some View {
        switch list {
        case .loading:
            ProgressView("Loading apps")
                .frame(maxWidth: .infinity, minHeight: 120)
        case let .loaded(charges):
            VStack(spacing: 0) {
                ForEach(Array(charges.enumerated()), id: \.element.desk) { index, charge in
                    if index > 0 {
                        Divider().padding(.leading, typeSize.isAccessibilitySize ? 16 : 76)
                    }
                    Button {
                        opening += 1
                        Task { await shell.open(charge) }
                    } label: {
                        ChargeRow(charge: charge, ship: address.url)
                    }
                    .buttonStyle(TactilePress())
                    .modifier(SweepIn(index: index))
                }
            }
            .padding(.vertical, 6)
        case .failed:
            Label("The app list could not be loaded.", systemImage: "exclamationmark.triangle")
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var loaded: Bool {
        if case .loaded = list { return true }
        return false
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 44

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 16))
        layout {
            DocketTile(charge: charge, ship: ship, size: min(tile, 64))
            Text(charge.title)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 64)
    }
}

struct DocketTile: View {
    let charge: Charge
    let ship: URL
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let panel = scheme == .dark ? DocketColor.shoreDark : DocketColor.shoreLight
        let tile = (DocketColor(charge.color) ?? DocketColor(red: 0.6, green: 0.62, blue: 0.64)).legible(on: panel)
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        shape
            .fill(Color(red: tile.red, green: tile.green, blue: tile.blue))
            .overlay {
                if let icon = iconURL(charge.image, on: ship) {
                    AsyncImage(url: icon) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        initial(on: tile)
                    }
                } else {
                    initial(on: tile)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(tile.isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.18), lineWidth: 1))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func initial(on tile: DocketColor) -> some View {
        let letter = Text(charge.title.prefix(1).uppercased())
            .font(.system(size: size * 0.46, weight: .semibold, design: .serif))
            .foregroundStyle(tile.isLight ? Color.black.opacity(0.75) : Color.white)
        return Canvas { context, area in
            context.draw(letter, at: CGPoint(x: area.width / 2, y: area.height / 2))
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

    var isLight: Bool {
        0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.5
    }

    static let shoreLight = DocketColor(red: 0.94, green: 0.96, blue: 0.95)
    static let shoreDark = DocketColor(red: 0.07, green: 0.12, blue: 0.13)

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    var luminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrast(with other: DocketColor) -> Double {
        let lighter = max(luminance, other.luminance)
        let darker = min(luminance, other.luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    func legible(on panel: DocketColor) -> DocketColor {
        let target: Double = panel.luminance > 0.5 ? 0 : 1
        var tile = self
        var step = 0
        while tile.contrast(with: panel) < 4.5, step < 20 {
            step += 1
            let mix = Double(step) / 20
            tile = DocketColor(
                red: red + (target - red) * mix,
                green: green + (target - green) * mix,
                blue: blue + (target - blue) * mix
            )
        }
        return tile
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

import AeroKit
import SwiftUI

struct ShellView: View {
    let shell: ShipShell
    @State private var urlText = ""
    @State private var codeText = ""
    @State private var profiles: [Ship: ContactProfile] = [:]
    @Environment(\.scenePhase) private var scenePhase

    private var connectedShip: Ship? {
        if case let .ready(_, ship, _) = shell.connection { return ship }
        return nil
    }

    var body: some View {
        NavigationStack {
            if showForm {
                connectForm(failure: failure, busy: busy)
                    .toolbar {
                        if !shell.fleet.ships.isEmpty {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") {
                                    codeText = ""
                                    Task { await shell.cancelAdding() }
                                }
                                .accessibilityIdentifier("connect-cancel")
                            }
                        }
                    }
            } else if let entry = shell.fleet.activeShip {
                ChargeListView(shell: shell, entry: entry, reconnect: {
                    urlText = entry.address.url.absoluteString
                    codeText = ""
                    shell.beginAdding()
                }) {
                    urlText = ""
                    codeText = ""
                    shell.beginAdding()
                }
            }
        }
        .environment(\.shipProfiles, profiles)
        .task(id: connectedShip) {
            guard let ship = connectedShip else { return }
            let profile = await shell.ownProfile()
            if !Task.isCancelled { profiles[ship] = profile }
        }
        .onChange(of: showForm) { _, shown in
            if !shown { codeText = "" }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await shell.foregrounded() }
            }
        }
    }

    private var showForm: Bool {
        shell.fleet.ships.isEmpty || shell.adding
    }

    private var failure: ConnectionFailure? {
        if case let .failed(address, failure) = shell.connection,
           address == ShipAddress(urlText) { return failure }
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
    private enum Input: Hashable {
        case address, code

        var message: String {
            switch self {
            case .address: "Use a full http:// or https:// URL."
            case .code: "Enter your access code."
            }
        }
    }

    let shell: ShipShell
    let failure: ConnectionFailure?
    let busy: Bool
    @Binding var urlText: String
    @Binding var codeText: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var invalid: Input?
    @FocusState private var focused: Input?

    var body: some View {
        page
            .sensoryFeedback(trigger: failure.map(failureMessage)) { (_: String?, next: String?) -> SensoryFeedback? in
                next == nil ? nil : .error
            }
            .onChange(of: failure) { _, next in
                guard let next else { return }
                switch next {
                case .rejected: focused = .code
                case .unreachable: focused = .address
                case .storage: break
                }
                AccessibilityNotification.Announcement(failureMessage(next)).post()
            }
            .onChange(of: urlText) {
                if invalid == .address { invalid = nil }
            }
            .onChange(of: codeText) {
                if invalid == .code { invalid = nil }
            }
    }

    private var page: some View {
        OceanPage {
            Headline(text: "Aero")
        } content: {
            fields
                .padding(20)
                .glassPanel()
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let failure {
                Label(failureMessage(failure), systemImage: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("connection-error")
            }
            Field(title: "Ship URL") {
                TextField("Ship URL", text: $urlText, prompt: Text(verbatim: "https://sampel-palnet.arvo.network"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .submitLabel(.next)
                    .focused($focused, equals: .address)
                    .onSubmit { focused = .code }
                    .disabled(busy)
                    .accessibilityIdentifier("ship-url")
                    .accessibilityHint(invalid == .address ? Input.address.message : "")
            }
            if invalid == .address {
                Label(Input.address.message, systemImage: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ship-url-error")
            }
            Field(title: "Access code") {
                SecureField("Access code", text: $codeText, prompt: Text(verbatim: "sampel-ticlyt-migfun-falmel"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($focused, equals: .code)
                    .onSubmit(submit)
                    .disabled(busy)
                    .accessibilityIdentifier("access-code")
                    .accessibilityHint(invalid == .code ? Input.code.message : "")
            }
            if invalid == .code {
                Label(Input.code.message, systemImage: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("access-code-error")
            }
            Text("Run +code in your ship's terminal.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: submit) {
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
            .accessibilityValue(busy ? "Connecting" : "")
        }
    }

    private func submit() {
        guard !busy else { return }
        if ShipAddress(urlText) == nil {
            invalid = .address
        } else if AccessCode(codeText) == nil {
            invalid = .code
        } else {
            invalid = nil
        }
        if let invalid {
            focused = invalid
            AccessibilityNotification.Announcement(invalid.message).post()
            return
        }
        focused = nil
        let submittedURL = urlText
        let submittedCode = codeText
        Task { await shell.connect(urlText: submittedURL, codeText: submittedCode) }
    }

    private func failureMessage(_ failure: ConnectionFailure) -> String {
        switch failure {
        case .rejected:
            return "Code rejected."
        case .unreachable:
            return "Can't reach the ship. Check the URL and your connection."
        case .storage:
            return "Code storage is unavailable. Try again."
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
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 46

    var body: some View {
        RevealText(text: text)
            .font(.system(size: size, design: .serif))
            .tracking(-0.5)
            .accessibilityAddTraits(.isHeader)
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

struct OceanPage<Header: View, Content: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content
    @State private var scrollLocked = false
    @State private var autoscroll = DockAutoscroll()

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
                .background { DockScrollProbe(driver: autoscroll) }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(scrollLocked)
            .onPreferenceChange(DockScrollLock.self) { scrollLocked = $0 }
            .environment(\.dockAutoscroll, autoscroll)
            .onDisappear { autoscroll.stop() }
        }
        .background {
            ZStack(alignment: .top) {
                OceanBackground()
                OceanTopScrim()
            }
        }
        .tint(.tide)
    }
}

private extension View {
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

struct HomeStage: Equatable {
    enum Phase: Equatable {
        case boarding
        case live([Charge])
        case failed(Failure)
    }

    enum Failure: Equatable {
        case connection(ConnectionFailure)
        case apps

        var message: String {
            switch self {
            case .connection(.unreachable): "The ship could not be reached."
            case .connection(.rejected): "Needs a new code"
            case .connection(.storage): "Code storage is unavailable."
            case .apps: "The app list could not be loaded."
            }
        }

        var retryTitle: String {
            switch self {
            case .connection(.unreachable), .apps: "Try again"
            case .connection(.rejected), .connection(.storage): "Enter code"
            }
        }
    }

    let entry: SavedShip
    let phase: Phase
    let seerDue: Int?
    let sessionReady: Bool

    init(entry: SavedShip, connection: Connection, seerDue: Int?) {
        self.entry = entry
        switch connection {
        case let .ready(address, _, .loaded(charges)) where address == entry.address:
            phase = .live(charges)
        case let .ready(address, _, .failed) where address == entry.address:
            phase = .failed(.apps)
        case let .failed(address, failure) where address == entry.address:
            phase = .failed(.connection(failure))
        default:
            phase = .boarding
        }
        if case let .ready(address, _, _) = connection, address == entry.address {
            sessionReady = true
            self.seerDue = seerDue ?? entry.glance?.seerDue
        } else {
            sessionReady = false
            self.seerDue = entry.glance?.seerDue
        }
    }

    var charges: [Charge] {
        if case let .live(charges) = phase { return charges }
        return []
    }

    var isLive: Bool {
        if case .live = phase { return true }
        return false
    }

    var isBoarding: Bool { phase == .boarding }

    var failure: Failure? {
        if case let .failed(failure) = phase { return failure }
        return nil
    }

    var apps: Int { isLive ? charges.count : entry.glance?.apps ?? 0 }

    var sentence: String {
        switch phase {
        case .boarding where !sessionReady: "Boarding…"
        case .boarding, .live: "Live via \(entry.address.url.host() ?? entry.address.url.absoluteString)"
        case .failed(.connection(.unreachable)): "Can't reach · seen \(entry.seen)"
        case .failed(.connection(.rejected)), .failed(.connection(.storage)): "Saved · seen \(entry.seen)"
        case let .failed(failure): failure.message
        }
    }
}

private struct HomeUpdate: Equatable {
    let stage: HomeStage
    let closing: Bool
}

struct ChargeListView: View {
    let shell: ShipShell
    let entry: SavedShip
    let reconnect: () -> Void
    let add: () -> Void
    @State private var opening = 0
    @State private var chrome = AppChrome()
    @State private var expanded = false
    @State private var presented: HomeStage?
    @State private var requested: SavedShip?
    @State private var closing = false
    @State private var boardingStarted: Date?
    @State private var showBoarding = false
    @State private var cachedSentence: String?
    @State private var boarding = 0
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var address: ShipAddress { entry.address }
    private var stage: HomeStage {
        let target = requested.map { shell.fleet.ship($0.id) ?? $0 } ?? entry
        return HomeStage(entry: target, connection: shell.connection, seerDue: shell.seerDue)
    }

    private var visibleStage: HomeStage { closing ? presented ?? stage : stage }
    private var statusSentence: String {
        if !closing, stage.sessionReady || !stage.isBoarding { return stage.sentence }
        if visibleStage.isBoarding, !showBoarding {
            return cachedSentence ?? "Saved · seen \(visibleStage.entry.seen)"
        }
        return visibleStage.sentence
    }
    private var list: ChargeList {
        if case let .ready(_, _, list) = shell.connection { return list }
        return .loading
    }

    var body: some View {
        OceanPage {
            ShipLogbook(stage: visibleStage, sentence: statusSentence) {
                if stage.failure == .connection(.rejected) || stage.failure == .connection(.storage) {
                    reconnect()
                } else {
                    Task { await shell.board(entry.id) }
                }
            }
            .mask {
                Rectangle().padding(-2 * OceanScrim.spread).opacity(expanded ? 0 : 1).accessibilityHidden(true)
            }
            .animation(reduceMotion ? LogbookMotion.fade : LogbookMotion.roll.delay(LogbookMotion.collapse), value: expanded)
        } content: {
            DockAppList(stage: visibleStage, open: launch) { desks in
                shell.reorderDock(desks, on: visibleStage.entry.id)
            }
                .mask {
                    Rectangle().padding(-2 * OceanScrim.spread).opacity(expanded ? 0 : 1).accessibilityHidden(true)
                }
                .animation(reduceMotion ? LogbookMotion.fade : LogbookMotion.roll.delay(LogbookMotion.collapse), value: expanded)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Apps")
        }
        .allowsHitTesting(!expanded && !closing)
        .accessibilityHidden(expanded || closing)
        .overlay {
            if expanded {
                ScrollView {
                    ShipPanel(shell: shell, close: { setExpanded(false) }, add: add, board: board)
                        .padding(.top, 28)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .transition(.opacity)
            }
        }
        .safeAreaInset(edge: .leading, spacing: 0) {
            if ShipRail.shows(sizeClass: sizeClass, ships: shell.fleet.ships.count) {
                ShipRail(ships: shell.fleet.ships, active: requested?.id ?? shell.fleet.active, board: board)
                    .allowsHitTesting(requested == nil)
            }
        }
        .environment(\.oceanCovered, shell.opened != nil)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShipSwitcher(entry: visibleStage.entry) {
                    if requested == nil { setExpanded(!expanded) }
                }
                .disabled(requested != nil)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: opening)
        .sensoryFeedback(.success, trigger: visibleStage.isLive)
        .onChange(of: shell.openedCharge?.desk) { chrome.switched() }
        .onChange(of: entry.id) {
            if expanded { setExpanded(false) }
        }
        .task(id: HomeUpdate(stage: stage, closing: closing)) {
            guard !closing else { return }
            let next = stage
            if requested != nil, !next.isBoarding { requested = nil }
            guard next.isBoarding, !next.sessionReady else {
                cachedSentence = next.sentence
                boardingStarted = nil
                showBoarding = false
                return
            }
            if boardingStarted == nil {
                boardingStarted = Date()
                showBoarding = false
            }
            let remaining = LogbookMotion.boardingGrace + (boardingStarted?.timeIntervalSinceNow ?? 0)
            if remaining > 0 {
                do {
                    try await Task.sleep(for: .seconds(remaining))
                } catch { return }
            }
            guard !Task.isCancelled else { return }
            showBoarding = true
        }
        .navigationDestination(isPresented: showingOpened) {
            if let opened = shell.opened {
                OpenedView(opened: opened, charge: shell.openedCharge, ship: address.url)
                    .equatable()
                    .modifier(AppToolbar(chrome: chrome, actions: actions(for: opened)))
            }
        }
    }

    private func setExpanded(_ value: Bool) {
        if reduceMotion {
            expanded = value
        } else {
            withAnimation(LogbookMotion.island) { expanded = value }
        }
    }

    private func board(_ target: SavedShip) {
        guard requested == nil else { return }
        cachedSentence = statusSentence
        boardingStarted = Date()
        showBoarding = false
        presented = stage
        closing = true
        requested = target
        boarding += 1
        let request = boarding
        setExpanded(false)
        Task {
            try? await Task.sleep(for: .seconds(reduceMotion ? LogbookMotion.fadeDuration : LogbookMotion.collapse))
            closing = false
            await shell.board(target.id)
            if boarding == request { requested = nil }
        }
    }

    private func launch(_ charge: Charge) {
        opening += 1
        Task { await shell.open(charge) }
    }

    private func actions(for opened: Opened) -> IslandActions {
        let charges: [Charge]
        if case let .loaded(loaded) = list {
            charges = DockOrder.displayed(saved: shell.fleet.activeShip?.dockOrder ?? [], current: loaded, id: { $0.desk.value })
        } else {
            charges = []
        }
        let apps: () -> Void = { Task { await shell.closeOpened() } }
        switch opened {
        case let .native(_, context):
            return IslandActions(
                charge: shell.openedCharge, charges: charges, kind: .native,
                apps: apps, openWeb: { Task { await context.openWeb() } }, reload: nil, switchTo: launch
            )
        case .web:
            return IslandActions(
                charge: shell.openedCharge, charges: charges, kind: .web,
                apps: apps, openWeb: nil, reload: { chrome.web?.retry() }, switchTo: launch
            )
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

private struct OpenedView: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs.opened, rhs.opened) {
        case let (.native(_, left), .native(_, right)): left.id == right.id
        case let (.web(left), .web(right)): left.token == right.token
        default: false
        }
    }

    let opened: Opened
    let charge: Charge?
    let ship: URL
    @Environment(AppChrome.self) private var chrome: AppChrome?

    var body: some View {
        switch opened {
        case let .native(screen, context):
            screen.makeView(context)
        case let .web(seed):
            ShipWebView(seed: seed, chrome: chrome, charge: charge, ship: ship)
                .id(seed.token)
                .navigationBarTitleDisplayMode(.inline)
        }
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

struct DocketColor: Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init?(_ raw: String) {
        guard raw.hasPrefix("0x") else { return nil }
        let digits = String(raw.dropFirst(2).filter { $0 != "." })
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(rgb: value)
    }

    init?(hex raw: String, tint: Bool = false) {
        let digits: String
        if raw.hasPrefix("#") {
            let hex = raw.dropFirst()
            guard hex.count == 3 || hex.count == 6 else { return nil }
            digits = hex.count == 3 ? String(hex.flatMap { [$0, $0] }) : String(hex)
        } else if raw.hasPrefix("0x") || tint || raw.contains(".") {
            let hex = raw.dropFirst(raw.hasPrefix("0x") ? 2 : 0)
            let parts = hex.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 1 || (parts.count == 2 && (1...2).contains(parts[0].count) && parts[1].count == 4) else { return nil }
            digits = parts.joined()
        } else {
            guard raw.count == 6 else { return nil }
            digits = raw
        }
        guard digits.utf8.count <= 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        self.init(rgb: value)
    }

    private init(rgb: UInt32) {
        red = Double((rgb >> 16) & 0xff) / 255
        green = Double((rgb >> 8) & 0xff) / 255
        blue = Double(rgb & 0xff) / 255
    }

    var isLight: Bool {
        0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.5
    }

    static let shoreLight = DocketColor(red: 0.94, green: 0.96, blue: 0.95)
    static let shoreDark = DocketColor(red: 0.07, green: 0.12, blue: 0.13)
    static let tideLight = DocketColor(red: 0.05, green: 0.31, blue: 0.36)
    static let tideDark = DocketColor(red: 0.62, green: 0.89, blue: 0.84)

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

struct OceanTopScrim: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0.6), location: 0),
            .init(color: .black.opacity(0.45), location: 0.7),
            .init(color: .clear, location: 1)
        ], startPoint: .top, endPoint: .bottom)
        .containerRelativeFrame(.vertical) { height, _ in height * 0.52 }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

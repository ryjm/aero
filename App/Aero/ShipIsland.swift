import SwiftUI
import UIKit

extension SavedShip {
    var displayName: String { name ?? address.url.host() ?? address.url.absoluteString }
    var seen: String {
        guard let lastSeen else { return "now" }
        if abs(lastSeen.timeIntervalSinceNow) < 60 { return "now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: lastSeen, relativeTo: Date())
    }
}

enum ShipStatus {
    case live, boarding, unreachable, saved, needsCode

    init(entry: SavedShip, connection: Connection) {
        switch connection {
        case let .ready(address, _, _) where address == entry.address: self = .live
        case let .connecting(address) where address == entry.address: self = .boarding
        case let .failed(address, failure) where address == entry.address:
            self = failure == .unreachable ? .unreachable : .needsCode
        default: self = entry.credential == .needsCode ? .needsCode : .saved
        }
    }

    func sentence(_ entry: SavedShip) -> String {
        switch self {
        case .live: "Live via \(entry.address.url.host() ?? entry.address.url.absoluteString)"
        case .boarding: "Boarding…"
        case .unreachable: "Can't reach · seen \(entry.seen)"
        case .saved: "Saved · seen \(entry.seen)"
        case .needsCode: "Needs a new code"
        }
    }

    var color: Color {
        Color(UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            let rgb: (Int, Int, Int)
            switch self {
            case .live: rgb = dark ? (0x4C, 0xD9, 0x64) : (0x1E, 0x7A, 0x34)
            case .boarding: rgb = dark ? (0xFF, 0x9F, 0x0A) : (0xA3, 0x52, 0x00)
            case .unreachable, .needsCode: rgb = dark ? (0xFF, 0x69, 0x61) : (0xB3, 0x26, 0x1E)
            case .saved: rgb = dark ? (0xAE, 0xAE, 0xB2) : (0x5F, 0x63, 0x68)
            }
            return UIColor(red: CGFloat(rgb.0) / 255, green: CGFloat(rgb.1) / 255, blue: CGFloat(rgb.2) / 255, alpha: 1)
        })
    }
}

struct ShipMark: View {
    let name: String
    let size: CGFloat

    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var colorScheme
    private static let images = NSCache<NSString, UIImage>()

    private var image: UIImage {
        let key = "\(name)|\(size)|\(scale)|\(colorScheme)" as NSString
        if let cached = Self.images.object(forKey: key) { return cached }
        let hash = name.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { renderer in
            UIColor(hue: Double(hash % 360) / 360, saturation: colorScheme == .dark ? 0.45 : 0.30, brightness: colorScheme == .dark ? 0.40 : 0.92, alpha: 1).setFill()
            renderer.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: size, height: size))
            let base = UIFont.systemFont(ofSize: size * 0.48, weight: .semibold)
            let font = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size * 0.48) } ?? base
            let letter = NSAttributedString(
                string: name.replacingOccurrences(of: "~", with: "").prefix(1).uppercased(),
                attributes: [.font: font, .foregroundColor: colorScheme == .dark ? UIColor.white : UIColor.black]
            )
            let bounds = letter.size()
            letter.draw(at: CGPoint(x: (size - bounds.width) / 2, y: (size - bounds.height) / 2))
        }
        Self.images.setObject(image, forKey: key)
        return image
    }

    var body: some View {
        Image(uiImage: image)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct StatusDot: View {
    let status: ShipStatus
    var body: some View {
        Circle().fill(status.color).frame(width: 8, height: 8).accessibilityHidden(true)
    }
}

struct ShipPill: View {
    let entry: SavedShip
    let namespace: Namespace.ID
    let expanded: Bool
    let concealed: Bool
    var room: CGFloat = .infinity
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .caption) private var chevron: CGFloat = 12

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                ShipNameRoll(text: entry.displayName, room: room - 28 - 8 - chevron)
                    .font(AeroTypography.control)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
            .frame(minHeight: 44)
            .background {
                if !expanded {
                    if reduceMotion {
                        surface
                    } else {
                        surface.matchedGeometryEffect(id: "ship-island", in: namespace, anchor: .topLeading)
                    }
                }
            }
        }
        .accessibilityLabel(entry.displayName)
        .accessibilityHidden(concealed)
        .accessibilityHint("Shows your ships")
        .accessibilityIdentifier("ship-switcher")
        .foregroundStyle(Color.black)
        .buttonStyle(.plain)
    }

    private var surface: some View {
        let stroke = Color.black.opacity(contrast == .increased ? 1 : 0.12)
        return Group {
            if typeSize.isAccessibilitySize {
                RoundedRectangle(cornerRadius: HomeStyle.panelRadius, style: .continuous)
                    .fill(Color.shoreLight)
                    .overlay {
                        RoundedRectangle(cornerRadius: HomeStyle.panelRadius, style: .continuous)
                            .strokeBorder(stroke, lineWidth: 1)
                    }
            } else {
                Capsule().fill(Color.shoreLight)
                    .overlay(Capsule().strokeBorder(stroke, lineWidth: 1))
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
        .accessibilityHidden(true)
    }
}

struct ShipLogbook: View {
    let stage: HomeStage
    let sentence: String
    let concealed: Bool
    let retry: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            number(stage.apps, text: "apps aboard", symbol: "square.grid.2x2", index: 0)
            if let due = stage.seerDue {
                number(due, text: "cards due in Seer", symbol: "rectangle.stack", index: 1)
            }
            Label {
                LogbookRoll(text: sentence, immediateBoarding: true)
            } icon: {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.body.weight(.medium))
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
            }
            .clipped()
            .font(.subheadline)
            .animation(reduceMotion ? LogbookMotion.fade : LogbookMotion.roll.delay(0.10), value: sentence)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sentence)
            .accessibilityHidden(concealed)
            if case .connection? = stage.failure {
                Button(stage.failure == .connection(.unreachable) ? "Try again" : "Enter code", action: retry)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color(.label))
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .background(Color.shore, in: Capsule())
                    .accessibilityIdentifier("ship-retry")
                    .accessibilityHidden(concealed)
            }
        }
        .font(AeroTypography.sectionTitle)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: OceanScrim.spread, style: .continuous)
                .fill(Color.black.opacity(OceanScrim.opacity))
                .padding(-OceanScrim.spread)
                .blur(radius: OceanScrim.blur)
                .accessibilityHidden(true)
        }
    }

    private func number(_ value: Int, text: String, symbol: String, index: Int) -> some View {
        Label {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value, format: .number)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(value)))
                LogbookRoll(text: text)
            }
        } icon: {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: iconWidth)
                .accessibilityHidden(true)
        }
        .clipped()
        .animation(reduceMotion ? LogbookMotion.fade : LogbookMotion.roll.delay(0.05 * Double(index)), value: stage)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(text)")
        .accessibilityHidden(concealed)
    }
}

struct ShipPanel: View {
    let shell: ShipShell
    let namespace: Namespace.ID
    let close: () -> Void
    let add: () -> Void
    let board: (SavedShip) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rows: [SavedShip]
    @State private var active: ShipKey?
    @State private var connection: Connection

    init(shell: ShipShell, namespace: Namespace.ID, close: @escaping () -> Void, add: @escaping () -> Void, board: @escaping (SavedShip) -> Void) {
        self.shell = shell
        self.namespace = namespace
        self.close = close
        self.add = add
        self.board = board
        _rows = State(initialValue: shell.fleet.ships)
        _active = State(initialValue: shell.fleet.active)
        _connection = State(initialValue: shell.connection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Ships").font(AeroTypography.sectionTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close ships")
                .accessibilityIdentifier("ship-switcher-dismiss")
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, entry in
                row(entry, index: index)
                    .modifier(ShipRowIn(index: index))
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                capsule("Add a ship", id: "ship-add") { close(); add() }
                capsule("Sign out", id: "home-disconnect") {
                    close()
                    Task { await shell.disconnect() }
                }
                .accessibilityLabel("Sign out of \(shell.fleet.activeShip?.displayName ?? "ship")")
            }
        }
        .padding(16)
        .foregroundStyle(.primary)
        .buttonStyle(TactilePress())
        .background {
            if reduceMotion {
                surface
            } else {
                surface.matchedGeometryEffect(id: "ship-island", in: namespace, anchor: .topLeading)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ships")
        .accessibilityAction(.escape, close)
        .onChange(of: shell.fleet.ships) { _, ships in rows = ships }
        .onChange(of: shell.fleet.active) { _, key in active = key }
        .onChange(of: shell.connection) { _, next in connection = next }
    }

    private var surface: some View {
        HomeSurface(shape: RoundedRectangle(cornerRadius: HomeStyle.panelRadius, style: .continuous))
    }

    @ViewBuilder
    private func row(_ entry: SavedShip, index: Int) -> some View {
        let selected = entry.id == active
        let status = ShipStatus(entry: entry, connection: connection)
        let label = [entry.displayName, status.sentence(entry), "\(entry.glance?.apps ?? 0) apps"]
            + ((entry.glance?.seerDue).map { ["\($0) due in Seer"] } ?? [])
            + ["\(entry.seen) seen"]
        let button = Button {
            if selected { close() } else { board(entry) }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ShipMark(name: entry.displayName, size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.displayName).font(.headline).fixedSize(horizontal: false, vertical: true)
                        Text(status.sentence(entry)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                    StatusDot(status: status)
                }
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                layout {
                    statistic("\(entry.glance?.apps ?? 0)", label: "apps")
                    if let due = entry.glance?.seerDue { statistic("\(due)", label: "due in Seer") }
                    statistic(entry.seen, label: "seen")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("ship-row-\(index)")
        .accessibilityLabel(label.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
        if selected {
            button
        } else {
            button.contextMenu {
                Button("Remove", role: .destructive) { Task { await shell.forget(entry.id) } }
            }
            .accessibilityAction(named: Text("Remove")) { Task { await shell.forget(entry.id) } }
        }
    }

    private func statistic(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title3.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
            Text(label).font(.caption).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func capsule(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .accessibilityIdentifier(id)
    }
}

private struct ShipRowIn: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .mask {
                Rectangle().opacity(shown ? 1 : 0).accessibilityHidden(true)
            }
            .offset(y: shown || reduceMotion ? 0 : 8)
            .onAppear {
                withAnimation(reduceMotion ? OceanSpring.fade : ChromeMotion.morph.delay(0.06 + 0.02 * Double(index))) {
                    shown = true
                }
            }
    }
}

struct ShipRail: View {
    static let minimumWidth: CGFloat = 600

    static func shows(width: CGFloat, ships: Int) -> Bool {
        width >= minimumWidth && ships > 1
    }

    let ships: [SavedShip]
    let active: ShipKey?
    let board: (SavedShip) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(Array(ships.enumerated()), id: \.element.id) { index, entry in
                    item(entry, index: index)
                }
            }
            .padding(.vertical, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .frame(width: 76)
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ships")
    }

    private func item(_ entry: SavedShip, index: Int) -> some View {
        let selected = entry.id == active
        return Button {
            if !selected { board(entry) }
        } label: {
            VStack(spacing: 4) {
                ShipMark(name: entry.displayName, size: 40)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.white, lineWidth: 2)
                            .padding(-4)
                            .opacity(selected ? 1 : 0)
                    }
                    .padding(4)
                Text(entry.displayName)
                    .font(.caption2.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(width: 68)
            .frame(minHeight: 44)
            .opacity(selected ? 1 : 0.7)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactilePress())
        .accessibilityLabel(entry.displayName)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityIdentifier("ship-rail-\(index)")
    }
}

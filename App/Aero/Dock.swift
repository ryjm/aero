import AeroKit
import SwiftUI

struct DockPlan {
    let docked: [Charge]
    let showsDock: Bool
    static let capacity = 4

    init(charges: [Charge], accessibilitySize: Bool) {
        docked = accessibilitySize ? charges : Array(charges.prefix(Self.capacity))
        showsDock = !accessibilitySize
    }
}

enum AppListMotion {
    static let deal = Animation.spring(duration: 0.25, bounce: 0.1)
    static let morph = Animation.interpolatingSpring(mass: 0.8, stiffness: 380, damping: 34)
    static let surface = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.65)
    static let item = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.3)
}

private struct ArrivalIn: ViewModifier {
    let index: Int
    let rise: CGFloat
    let blur: CGFloat
    let animation: Animation
    let step: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : rise)
            .blur(radius: shown || reduceMotion ? 0 : blur)
            .onAppear {
                let delay = 0.1 + step * Double(index)
                withAnimation(reduceMotion ? OceanSpring.fade : animation.delay(delay)) { shown = true }
            }
    }
}

struct DockAppList: View {
    let charges: [Charge]
    let ship: URL
    let open: (Charge) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tiles
    @State private var expanded = false
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 54

    private var isExpanded: Bool { expanded || !DockPlan(charges: charges, accessibilitySize: typeSize.isAccessibilitySize).showsDock }
    private var docked: [Charge] { DockPlan(charges: charges, accessibilitySize: typeSize.isAccessibilitySize).docked }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isExpanded {
                panel
            } else {
                dock
            }
        }
        .background {
            RoundedRectangle(cornerRadius: isExpanded ? 28 : 34, style: .continuous)
                .fill(Color.shore)
                .shadow(color: .black.opacity(0.28), radius: 18, y: 6)
        }
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: expanded)
        .modifier(ArrivalIn(index: 0, rise: 30, blur: 6, animation: AppListMotion.surface, step: 0))
    }

    private func toggle() {
        withAnimation(reduceMotion ? OceanSpring.fade : AppListMotion.morph) { expanded.toggle() }
    }

    private var dock: some View {
        HStack(spacing: 12) {
            ForEach(Array(docked.enumerated()), id: \.element.desk) { index, charge in
                Button {
                    open(charge)
                } label: {
                    DocketTile(charge: charge, ship: ship, size: min(tile, 54))
                        .matchedGeometryEffect(id: charge.desk, in: tiles)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(TactilePress())
                .accessibilityLabel(charge.title)
                .modifier(ArrivalIn(index: index, rise: 12, blur: 0, animation: AppListMotion.deal, step: 0.05))
            }
            Rectangle()
                .fill(Color(.separator))
                .frame(width: 1, height: 34)
                .accessibilityHidden(true)
            Button(action: toggle) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.tide)
                    .frame(width: min(tile, 54), height: min(tile, 54))
                    .background(Color(.tertiarySystemFill), in: Circle())
                    .matchedGeometryEffect(id: "dock-control", in: tiles)
            }
            .buttonStyle(TactilePress())
            .accessibilityLabel("All apps")
            .accessibilityIdentifier("dock-toggle")
        }
        .padding(12)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Apps")
                        .font(.system(.title2, design: .serif))
                    Text("\(charges.count)")
                        .font(.subheadline.monospacedDigit())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Apps, \(charges.count) apps")
                .accessibilityAddTraits(.isHeader)
                Spacer()
                if !typeSize.isAccessibilitySize {
                    Button(action: toggle) {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .background(Color(.tertiarySystemFill), in: Circle())
                            .matchedGeometryEffect(id: "dock-control", in: tiles)
                    }
                    .buttonStyle(TactilePress())
                    .accessibilityLabel("Close apps")
                    .accessibilityIdentifier("dock-toggle")
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .padding(.top, 12)
            .padding(.bottom, 4)
            ForEach(Array(charges.enumerated()), id: \.element.desk) { index, charge in
                Button {
                    open(charge)
                } label: {
                    DockRow(charge: charge, ship: ship) {
                        DocketTile(charge: charge, ship: ship, size: min(tile * 0.82, 52))
                            .matchedGeometryEffect(id: charge.desk, in: tiles, isSource: index < 4)
                    }
                }
                .buttonStyle(TactilePress())
                .accessibilityLabel(charge.title)
                .modifier(PanelItemIn(index: index))
            }
        }
        .padding(.bottom, 8)
    }
}

private struct DockRow<Tile: View>: View {
    let charge: Charge
    let ship: URL
    @ViewBuilder let tile: Tile
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 14))
        layout {
            tile
            VStack(alignment: .leading, spacing: 1) {
                Text(charge.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text(verbatim: "%" + charge.desk.value)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(charge.title)
    }
}

private struct PanelItemIn: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown || reduceMotion ? 0 : 8)
            .onAppear {
                withAnimation(reduceMotion ? OceanSpring.fade : AppListMotion.item.delay(0.06 + 0.02 * Double(index))) { shown = true }
            }
    }
}

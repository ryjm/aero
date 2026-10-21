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
    static let morph = Animation.interpolatingSpring(mass: 0.8, stiffness: 380, damping: 34)
}

struct DockAppList: View {
    let stage: HomeStage
    let open: (Charge) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var expanded = false
    @State private var charges: [Charge] = []
    @State private var ship: URL?
    @State private var facesUp = false
    @State private var slots = DockPlan.capacity
    @State private var rippleStart = Date()
    @State private var backsAt = Date.distantPast
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 54

    private var isExpanded: Bool { expanded || !DockPlan(charges: charges, accessibilitySize: typeSize.isAccessibilitySize).showsDock }
    private var count: Int { isExpanded ? slots : min(slots, DockPlan.capacity) }
    private var annotation: String? {
        if stage.isBoarding { return "Boarding \(stage.entry.displayName)" }
        return stage.failure?.message
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !stage.isBoarding || scenePhase != .active)) { context in
            ZStack {
                VStack(alignment: .leading, spacing: 0) {
                    if isExpanded {
                        panel(at: context.date)
                            .transition(.opacity.animation(LogbookMotion.fade))
                    } else {
                        dock(at: context.date)
                            .transition(.opacity.animation(LogbookMotion.fade))
                    }
                }
                .opacity(stage.failure == nil ? 1 : 0)
                if let failure = stage.failure {
                    Label(failure.message, systemImage: "exclamationmark.triangle")
                        .font(.body)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: isExpanded ? 28 : 34, style: .continuous)
                .fill(Color.shore)
                .shadow(color: .black.opacity(0.28), radius: 18, y: 6)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .disabled(!stage.isLive || !facesUp)
        .modifier(DockAnnouncement(label: annotation))
        .sensoryFeedback(.selection, trigger: expanded)
        .task(id: stage) { await update() }
    }

    private func update() async {
        if !stage.isLive {
            if ship == nil {
                slots = max(1, stage.entry.glance?.apps ?? DockPlan.capacity)
            }
            rippleStart = Date()
            backsAt = Date().addingTimeInterval(reduceMotion ? LogbookMotion.fadeDuration : 0.26)
            withAnimation(reduceMotion ? LogbookMotion.fade : LogbookMotion.flipOut) { facesUp = false }
            return
        }
        if !facesUp, backsAt > Date() {
            do {
                try await Task.sleep(for: .seconds(backsAt.timeIntervalSinceNow))
            } catch { return }
        }
        guard !Task.isCancelled else { return }
        let wasEmpty = ship == nil
        let next = stage.charges
        charges = next
        ship = stage.entry.address.url
        if wasEmpty || reduceMotion { slots = next.count }
        withAnimation(reduceMotion ? LogbookMotion.fade : LogbookMotion.flip) { facesUp = true }
        if slots != next.count {
            let lastFace = max(0, min(slots, next.count, DockPlan.capacity) - 1)
            do {
                try await Task.sleep(for: .seconds(reduceMotion ? LogbookMotion.fadeDuration : 0.28 + 0.04 * Double(lastFace)))
            } catch { return }
            withAnimation(reduceMotion ? LogbookMotion.fade : .easeInOut(duration: 0.12)) { slots = next.count }
        }
    }

    private func toggle() {
        if reduceMotion {
            expanded.toggle()
        } else {
            withAnimation(AppListMotion.morph) { expanded.toggle() }
        }
    }

    private func charge(at index: Int) -> Charge? {
        charges.indices.contains(index) ? charges[index] : nil
    }

    private func tilt(at date: Date, index: Int) -> Double {
        guard stage.isBoarding, !reduceMotion, count > 0 else { return 0 }
        let cycle = max(0, date.timeIntervalSince(rippleStart)).truncatingRemainder(dividingBy: 1.8) / 1.8
        let local = cycle * Double(count) - Double(index)
        guard local >= 0, local < 1 else { return 0 }
        return sin(local * 2 * .pi) * 6
    }

    private func turningTile(index: Int, size: CGFloat, date: Date) -> some View {
        DockTurningTile(
            charge: charge(at: index), ship: ship ?? stage.entry.address.url,
            name: stage.entry.displayName, size: size, facesUp: facesUp,
            tilt: tilt(at: date, index: index)
        )
        .animation(reduceMotion ? LogbookMotion.fade : (facesUp ? LogbookMotion.flip : LogbookMotion.flipOut).delay(0.04 * Double(min(index, 3))), value: facesUp)
    }

    private func dock(at date: Date) -> some View {
        GeometryReader { proxy in
            let side = min(tile, 54, max(44, (proxy.size.width - 65) / 5))
            HStack(spacing: 8) {
                ForEach(0..<count, id: \.self) { index in
                    Button {
                        if let charge = charge(at: index) { open(charge) }
                    } label: {
                        turningTile(index: index, size: side, date: date)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(TactilePress())
                    .disabled(charge(at: index) == nil)
                    .accessibilityLabel(charge(at: index)?.title ?? "")
                    .accessibilityHidden(charge(at: index) == nil)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
                }
                Rectangle()
                    .fill(Color(.separator))
                    .frame(width: 1, height: 34)
                    .accessibilityHidden(true)
                Button(action: toggle) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.tide)
                        .frame(width: side, height: side)
                        .background(Color(.tertiarySystemFill), in: Circle())
                }
                .buttonStyle(TactilePress())
                .accessibilityLabel("All apps")
                .accessibilityIdentifier("dock-toggle")
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: min(tile, 54) + 24)
    }

    private func panel(at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(stage.isBoarding ? "Boarding…" : "Apps")
                        .font(.system(.title2, design: .serif))
                    Text("\(stage.isLive ? stage.charges.count : slots)")
                        .font(.subheadline.monospacedDigit())
                        .contentTransition(reduceMotion ? .opacity : .numericText())
                }
                .foregroundStyle(.primary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Apps, \(stage.charges.count) apps")
                .accessibilityAddTraits(.isHeader)
                Spacer()
                if !typeSize.isAccessibilitySize {
                    Button(action: toggle) {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .background(Color(.tertiarySystemFill), in: Circle())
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
            ForEach(0..<count, id: \.self) { index in
                Button {
                    if let charge = charge(at: index) { open(charge) }
                } label: {
                    panelRow(index: index, date: date)
                }
                .buttonStyle(TactilePress())
                .disabled(charge(at: index) == nil)
                .accessibilityLabel(charge(at: index)?.title ?? "")
                .accessibilityHidden(charge(at: index) == nil)
                .transition(.opacity)
            }
        }
        .padding(.bottom, 8)
    }

    private func panelRow(index: Int, date: Date) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            turningTile(index: index, size: min(tile * 0.82, 52), date: date)
            VStack(alignment: .leading, spacing: 1) {
                Text(charge(at: index)?.title ?? " ")
                    .font(.body.weight(.medium))
                Text(charge(at: index).map { "%" + $0.desk.value } ?? " ")
                    .font(.footnote.monospaced())
            }
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(facesUp ? 1 : 0)
            .animation(LogbookMotion.fade, value: facesUp)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
    }
}

private struct DockAnnouncement: ViewModifier {
    let label: String?

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: label == nil ? .contain : .ignore)
            .accessibilityLabel(label ?? "Apps")
    }
}

private struct DockTurningTile: View {
    let charge: Charge?
    let ship: URL
    let name: String
    let size: CGFloat
    let facesUp: Bool
    let tilt: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var back: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(Color.shore)
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                Canvas { context, canvas in
                    let mark = Text(name.replacingOccurrences(of: "~", with: "").prefix(1).uppercased())
                        .font(.system(size: size * 0.46, weight: .semibold, design: .serif))
                        .foregroundStyle(Color.primary.opacity(0.16))
                    context.draw(mark, at: CGPoint(x: canvas.width / 2, y: canvas.height / 2))
                }
            }
            .accessibilityHidden(true)
    }

    private var front: some View {
        Group {
            if let charge {
                DocketTile(charge: charge, ship: ship, size: size)
            } else {
                back
            }
        }
    }

    var body: some View {
        Group {
            if reduceMotion {
                ZStack {
                    back.opacity(facesUp ? 0 : 1)
                    front.opacity(facesUp ? 1 : 0)
                }
            } else {
                DockFlip(angle: facesUp ? 0 : 180, front: front, back: back)
                    .rotation3DEffect(.degrees(tilt), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct DockFlip<Front: View, Back: View>: View, Animatable {
    var angle: Double
    let front: Front
    let back: Back

    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        ZStack {
            front.opacity(angle < 90 ? 1 : 0)
            back
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                .opacity(angle < 90 ? 0 : 1)
        }
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
    }
}

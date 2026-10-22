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

private enum DockMotion {
    static let spring = Animation.interpolatingSpring(mass: 0.45, stiffness: 420, damping: 30)
    static let move = Animation.easeInOut(duration: 0.2)
}

private struct DockLift: Equatable {
    var token: Int
    var index: Int
    var horizontal: Bool
    var translation: CGSize
    var destination: Int
    var settling: Bool
}

struct DockScrollLock: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

struct DockAppList: View {
    let stage: HomeStage
    let open: (Charge) -> Void
    let reorder: ([String]) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.layoutDirection) private var layoutDirection
    @GestureState private var pressing = false
    @State private var expanded = false
    @State private var charges: [Charge] = []
    @State private var ship: URL?
    @State private var facesUp = false
    @State private var slots = DockPlan.capacity
    @State private var rippleStart = Date()
    @State private var backsAt = Date.distantPast
    @State private var preview: [String]?
    @State private var lift: DockLift?
    @State private var suppressOpen = false
    @State private var liftTick = 0
    @State private var dropTick = 0
    @State private var frames: [Int: CGRect] = [:]
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 54

    private var isExpanded: Bool { expanded || !DockPlan(charges: charges, accessibilitySize: typeSize.isAccessibilitySize).showsDock }
    private var count: Int { isExpanded ? slots : min(slots, DockPlan.capacity) }
    private var ordered: [Charge] {
        DockOrder.displayed(saved: preview ?? stage.entry.dockOrder, current: charges, id: { $0.desk.value })
    }
    private var motion: Animation { reduceMotion ? DockMotion.move : DockMotion.spring }
    private var reach: Int { min(count, ordered.count) }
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
        .coordinateSpace(name: "dock-reorder")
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
        .sensoryFeedback(.impact(weight: .medium), trigger: liftTick)
        .sensoryFeedback(.impact(weight: .light), trigger: dropTick)
        .sensoryFeedback(.selection, trigger: lift?.destination, condition: Self.crossed)
        .onChange(of: pressing, released)
        .onChange(of: stage.entry.id) { _, _ in
            preview = nil
            lift = nil
            suppressOpen = false
        }
        .onChange(of: stage.entry.dockOrder) { _, next in
            if next == preview { preview = nil }
        }
        .preference(key: DockScrollLock.self, value: lift != nil)
        .task(id: stage) { await update() }
    }

    private static func crossed(_ old: Int?, _ new: Int?) -> Bool {
        guard let old, let new else { return false }
        return old != new
    }

    private func released(_ was: Bool, _ held: Bool) {
        guard !held, let lift, !lift.settling else { return }
        finishLift()
    }

    private func update() async {
        if !stage.isLive {
            preview = nil
            lift = nil
            suppressOpen = false
            if ship == nil {
                slots = max(1, stage.entry.glance?.apps ?? DockPlan.capacity)
            }
            rippleStart = Date()
            backsAt = Date().addingTimeInterval(reduceMotion ? LogbookMotion.fadeDuration : 0.26)
            withAnimation(reduceMotion ? LogbookMotion.fade : LogbookMotion.flipOut) { facesUp = false }
            return
        }
        if ship == stage.entry.address.url, facesUp {
            charges = stage.charges
            if slots != stage.charges.count {
                withAnimation(reduceMotion ? LogbookMotion.fade : .easeInOut(duration: 0.12)) { slots = stage.charges.count }
            }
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
        lift = nil
        suppressOpen = false
        if reduceMotion {
            expanded.toggle()
        } else {
            withAnimation(AppListMotion.morph) { expanded.toggle() }
        }
    }

    private func charge(at index: Int) -> Charge? {
        ordered.indices.contains(index) ? ordered[index] : nil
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
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { proxy in
                let side = min(tile, 54, max(44, (proxy.size.width - 65) / 5))
                HStack(spacing: 8) {
                    ForEach(0..<count, id: \.self) { index in
                        tileControl(index: index, horizontal: true) {
                            turningTile(index: index, size: side, date: date)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
                        .zIndex(lift?.index == index ? 2 : 0)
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
            moveControls
        }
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
                tileControl(index: index, horizontal: false) {
                    panelRow(index: index, date: date)
                }
                .transition(.opacity)
                .zIndex(lift?.index == index ? 2 : 0)
            }
            moveControls
        }
        .padding(.bottom, 8)
    }

    private func tileControl<Label: View>(index: Int, horizontal: Bool, @ViewBuilder label: () -> Label) -> some View {
        let charge = charge(at: index)
        let lifted = lift?.index == index
        let raised = lifted && lift?.settling != true && !reduceMotion
        return Button {
            guard !suppressOpen, let charge else { return }
            open(charge)
        } label: {
            label()
        }
        .buttonStyle(DockPress(lifted: lifted))
        .disabled(charge == nil)
        .background {
            if lifted && !horizontal {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.shore)
                    .accessibilityHidden(true)
            }
        }
        .scaleEffect(raised ? (horizontal ? 1.12 : 1.03) : 1)
        .shadow(color: raised ? .black.opacity(0.34) : .clear, radius: raised ? 16 : 0, y: raised ? 8 : 0)
        .offset(slide(index, horizontal: horizontal))
        .animation(reduceMotion ? nil : DockMotion.spring, value: raised)
        .animation(lifted ? nil : motion, value: lift?.destination)
        .simultaneousGesture(reorderGesture(index: index, horizontal: horizontal))
        .accessibilityLabel(charge?.title ?? "")
        .accessibilityHidden(charge == nil)
        .modifier(DockAppID(identifier: charge.map { "dock-app-\($0.desk.value)" }))
        .accessibilityActions {
            if charge != nil {
                ForEach(moves(index, horizontal: horizontal), id: \.delta) { move in
                    Button(move.label) { shift(index, by: move.delta) }
                }
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("dock-reorder")) } action: { frame in
            if lift == nil, frames[index] != frame { frames[index] = frame }
        }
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

    private func moves(_ index: Int, horizontal: Bool) -> [DockMove] {
        DockOrder.steps(from: index, within: reach).map { delta in
            DockMove(delta: delta, label: DockOrder.moveLabel(delta: delta, horizontal: horizontal, rightToLeft: layoutDirection == .rightToLeft))
        }
    }

    @ViewBuilder
    private var moveControls: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ryjm.aero.dock-moves") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<reach, id: \.self) { index in
                    let desk = ordered[index].desk.value
                    HStack(spacing: 8) {
                        ForEach(moves(index, horizontal: !isExpanded), id: \.delta) { move in
                            Button(move.label) { shift(index, by: move.delta) }
                                .accessibilityIdentifier("dock-move-\(move.delta < 0 ? "back" : "forward")-\(desk)")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            .buttonStyle(TactilePress())
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        #endif
    }

    private func reorderGesture(index: Int, horizontal: Bool) -> some Gesture {
        LongPressGesture(minimumDuration: 0.4, maximumDistance: 24)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("dock-reorder")))
            .updating($pressing) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
            .onChanged { value in
                guard charge(at: index) != nil else { return }
                guard case .second(true, let drag) = value else { return }
                beginLift(index, horizontal: horizontal)
                if let drag { updateLift(index, translation: drag.translation) }
            }
            .onEnded { _ in
                guard lift?.index == index, lift?.settling != true else { return }
                finishLift()
            }
    }

    private func beginLift(_ index: Int, horizontal: Bool) {
        guard lift == nil, index < reach, charge(at: index) != nil else { return }
        suppressOpen = true
        liftTick += 1
        lift = DockLift(token: liftTick, index: index, horizontal: horizontal, translation: .zero, destination: index, settling: false)
    }

    private func updateLift(_ index: Int, translation: CGSize) {
        guard var lift, lift.index == index, !lift.settling else { return }
        let side = lift.horizontal ? translation.height : translation.width
        let tether = DockOrder.tethered(side, limit: min(tile, 54) * 0.6)
        lift.translation = lift.horizontal
            ? CGSize(width: translation.width, height: tether)
            : CGSize(width: tether, height: translation.height)
        lift.destination = proposed(index, translation: translation, horizontal: lift.horizontal)
        self.lift = lift
    }

    private func finishLift() {
        guard let current = lift else { return }
        let horizontal = current.horizontal
        let token = current.token
        let ship = stage.entry.id
        let origin = current.index
        let destination = current.destination
        let delta = settled(origin, at: destination, horizontal: horizontal)
        let resting = horizontal ? CGSize(width: delta, height: 0) : CGSize(width: 0, height: delta)
        let next = origin == destination ? nil : DockOrder.moved(ordered, from: origin, to: destination).map(\.desk.value)
        var settling = current
        settling.translation = resting
        settling.settling = true
        withAnimation(motion) {
            lift = settling
        } completion: {
            Task { @MainActor in
                guard lift?.token == token, stage.entry.id == ship else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    if let next {
                        preview = next
                        reorder(next)
                    }
                    lift = nil
                }
                dropTick += 1
                try? await Task.sleep(for: .milliseconds(300))
                if lift == nil { suppressOpen = false }
            }
        }
    }

    private func shift(_ index: Int, by delta: Int) {
        guard lift == nil, DockOrder.steps(from: index, within: reach).contains(delta), charge(at: index) != nil else { return }
        let next = DockOrder.moved(ordered, from: index, to: index + delta).map(\.desk.value)
        withAnimation(motion) { preview = next }
        reorder(next)
        dropTick += 1
    }

    private func proposed(_ index: Int, translation: CGSize, horizontal: Bool) -> Int {
        let axis = horizontal ? translation.width : translation.height
        let limit = max(0, reach - 1)
        guard let origin = frames[index] else {
            let step = (horizontal ? 62 : 68) * (ascending(horizontal) ? 1.0 : -1.0)
            return min(max(0, index + Int((axis / step).rounded())), limit)
        }
        let center = mid(origin, horizontal) + axis
        let nearest = (0...limit)
            .compactMap { slot in frames[slot].map { (slot, abs(mid($0, horizontal) - center)) } }
            .min { $0.1 < $1.1 }
        return nearest?.0 ?? index
    }

    private func ascending(_ horizontal: Bool) -> Bool {
        guard reach > 1, let first = frames[0], let second = frames[1] else {
            return !(horizontal && layoutDirection == .rightToLeft)
        }
        return mid(second, horizontal) >= mid(first, horizontal)
    }

    private func low(_ frame: CGRect, _ horizontal: Bool) -> CGFloat { horizontal ? frame.minX : frame.minY }
    private func high(_ frame: CGRect, _ horizontal: Bool) -> CGFloat { horizontal ? frame.maxX : frame.maxY }
    private func mid(_ frame: CGRect, _ horizontal: Bool) -> CGFloat { horizontal ? frame.midX : frame.midY }

    private func extent(_ index: Int, horizontal: Bool) -> CGFloat {
        guard let origin = frames[index] else { return horizontal ? 62 : 68 }
        let size = high(origin, horizontal) - low(origin, horizontal)
        let neighbor = [index + 1, index - 1].first { $0 >= 0 && $0 < reach && frames[$0] != nil }
        guard let neighbor, let other = frames[neighbor] else { return size + (horizontal ? 8 : 0) }
        let gap = max(low(other, horizontal), low(origin, horizontal)) - min(high(other, horizontal), high(origin, horizontal))
        return size + max(0, gap)
    }

    private func settled(_ origin: Int, at destination: Int, horizontal: Bool) -> CGFloat {
        guard origin != destination else { return 0 }
        let sign: CGFloat = ascending(horizontal) ? 1 : -1
        guard let from = frames[origin], let to = frames[destination] else {
            return sign * CGFloat(destination - origin) * extent(origin, horizontal: horizontal)
        }
        return (destination > origin) == ascending(horizontal)
            ? high(to, horizontal) - high(from, horizontal)
            : low(to, horizontal) - low(from, horizontal)
    }

    private func slide(_ index: Int, horizontal: Bool) -> CGSize {
        guard let lift else { return .zero }
        if index == lift.index { return lift.translation }
        let span = extent(lift.index, horizontal: horizontal) * (ascending(horizontal) ? 1 : -1)
        let origin = lift.index
        let destination = lift.destination
        let delta: CGFloat
        if origin < destination, index > origin, index <= destination {
            delta = -span
        } else if destination < origin, index >= destination, index < origin {
            delta = span
        } else {
            delta = 0
        }
        return horizontal ? CGSize(width: delta, height: 0) : CGSize(width: 0, height: delta)
    }
}

private struct DockPress: ButtonStyle {
    let lifted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && !lifted
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .offset(y: pressed && !reduceMotion ? 1 : 0)
            .opacity(pressed ? 0.75 : 1)
            .animation(reduceMotion ? OceanSpring.fade : OceanSpring.press, value: pressed)
    }
}

private struct DockMove {
    let delta: Int
    let label: String
}

private struct DockAppID: ViewModifier {
    let identifier: String?

    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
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

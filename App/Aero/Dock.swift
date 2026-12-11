import AeroKit
import SwiftUI
import UIKit

struct DockPlan {
    let docked: [Charge]
    let showsDock: Bool
    static let capacity = 5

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
    var scrolled: CGFloat = 0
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
    @Environment(\.dockAutoscroll) private var autoscroll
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
    @State private var moveTick = 0
    @State private var boundaryTick = 0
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
        content
            .sensoryFeedback(.selection, trigger: expanded)
            .sensoryFeedback(.impact(weight: .medium), trigger: liftTick)
            .sensoryFeedback(.impact(weight: .light), trigger: dropTick)
            .sensoryFeedback(.selection, trigger: moveTick)
            .sensoryFeedback(.impact(flexibility: .rigid, intensity: 1), trigger: boundaryTick)
            .onDisappear {
                autoscroll?.stop()
                lift = nil
                suppressOpen = false
            }
            .onChange(of: scenePhase) { _, next in
                if next != .active {
                    autoscroll?.stop()
                    lift = nil
                    suppressOpen = false
                }
            }
            .onChange(of: typeSize) { _, _ in
                autoscroll?.stop()
                lift = nil
                suppressOpen = false
                frames = [:]
            }
            .onChange(of: pressing, released)
            .onChange(of: stage.entry.id) { _, _ in
                autoscroll?.stop()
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

    private var content: some View {
        let order = ordered
        return TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !stage.isBoarding || scenePhase != .active)) { context in
            ZStack {
                VStack(alignment: .leading, spacing: 0) {
                    if isExpanded {
                        panel(at: context.date, order: order)
                            .transition(.opacity.animation(LogbookMotion.fade))
                    } else {
                        dock(at: context.date, order: order)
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
        .coordinateSpace(.named("dock-reorder"))
        .background {
            HomeSurface(shape: RoundedRectangle(
                cornerRadius: isExpanded ? HomeStyle.panelRadius : HomeStyle.dockRadius,
                style: .continuous
            ))
        }
        .frame(maxWidth: .infinity)
        .disabled(!stage.isLive || !facesUp)
        .modifier(DockAnnouncement(label: annotation))
    }

    private func released(_ was: Bool, _ held: Bool) {
        guard !held, let lift, !lift.settling else { return }
        finishLift()
    }

    private func update() async {
        if !stage.isLive {
            autoscroll?.stop()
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
        autoscroll?.stop()
        frames = [:]
        lift = nil
        suppressOpen = false
        if reduceMotion {
            expanded.toggle()
        } else {
            withAnimation(AppListMotion.morph) { expanded.toggle() }
        }
    }

    private func charge(at index: Int) -> Charge? {
        charge(at: index, in: ordered)
    }

    private func charge(at index: Int, in order: [Charge]) -> Charge? {
        order.indices.contains(index) ? order[index] : nil
    }

    private func tilt(at date: Date, index: Int) -> Double {
        guard stage.isBoarding, !reduceMotion, count > 0 else { return 0 }
        let cycle = max(0, date.timeIntervalSince(rippleStart)).truncatingRemainder(dividingBy: 1.8) / 1.8
        let local = cycle * Double(count) - Double(index)
        guard local >= 0, local < 1 else { return 0 }
        return sin(local * 2 * .pi) * 6
    }

    private func turningTile(index: Int, charge: Charge?, size: CGFloat, date: Date) -> some View {
        DockTurningTile(
            charge: charge, ship: ship ?? stage.entry.address.url,
            name: stage.entry.displayName, size: size, facesUp: facesUp,
            tilt: tilt(at: date, index: index)
        )
        .animation(reduceMotion ? LogbookMotion.fade : (facesUp ? LogbookMotion.flip : LogbookMotion.flipOut).delay(0.04 * Double(min(index, DockPlan.capacity - 1))), value: facesUp)
    }

    private func dock(at date: Date, order: [Charge]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { proxy in
                let size = DockOrder.dockSize(width: proxy.size.width, count: count, preferred: tile)
                let side = size.side
                HStack(spacing: size.spacing) {
                    ForEach(0..<count, id: \.self) { index in
                        let charge = charge(at: index, in: order)
                        tileControl(index: index, charge: charge, total: order.count, horizontal: true) {
                            turningTile(index: index, charge: charge, size: side, date: date)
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
                            .font(.system(size: side * 0.38, weight: .semibold))
                            .foregroundStyle(Color.tide)
                            .frame(width: side, height: side)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                    .buttonStyle(TactilePress())
                    .accessibilityLabel("All apps")
                    .accessibilityIdentifier("dock-toggle")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(height: max(44, min(tile, 54)) + 24)
            moveControls(order)
        }
    }

    private func panel(at date: Date, order: [Charge]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(stage.isBoarding ? "Boarding…" : "Apps")
                        .font(AeroTypography.sectionTitle)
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
                let charge = charge(at: index, in: order)
                VStack(alignment: .leading, spacing: 0) {
                    if index == 0 {
                        section("Dock", id: "dock-section-dock")
                    } else if index == DockPlan.capacity {
                        section("More", id: "dock-section-more")
                    }
                    tileControl(index: index, charge: charge, total: order.count, horizontal: false) {
                        panelRow(index: index, charge: charge, date: date)
                    }
                }
                .transition(.opacity)
                .zIndex(lift?.index == index ? 2 : 0)
            }
            moveControls(order)
        }
        .padding(.bottom, 8)
    }

    private func section(_ title: String, id: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(.primary)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(id)
    }

    private func tileControl<Label: View>(index: Int, charge: Charge?, total: Int, horizontal: Bool, @ViewBuilder label: () -> Label) -> some View {
        let lifted = lift?.index == index
        let raised = lifted && lift?.settling != true && !reduceMotion
        return Button {
            guard !suppressOpen, let charge else { return }
            open(charge)
        } label: {
            label()
                .contentShape(Rectangle())
                .modifier(DockReorderGesture(
                    fallback: reorderGesture(index: index, horizontal: horizontal),
                    began: {
                        guard charge != nil else { return false }
                        beginLift(index, horizontal: horizontal)
                        return lift?.index == index && lift?.settling == false
                    },
                    changed: { translation, position in
                        guard lift?.index == index, lift?.settling == false else { return }
                        updateLift(index, translation: translation)
                        if !horizontal {
                            autoscroll?.update(position: position.y) { distance in
                                scrollLift(by: distance)
                            }
                        }
                    },
                    ended: {
                        guard lift?.index == index, lift?.settling != true else { return }
                        finishLift()
                    }
                ))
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
        .accessibilityLabel(charge?.title ?? "")
        .accessibilityHidden(charge == nil)
        .modifier(DockAppID(identifier: charge.map { "dock-app-\($0.desk.value)" }))
        .accessibilityActions {
            if charge != nil {
                ForEach(moves(index, total: total, horizontal: horizontal), id: \.id) { move in
                    Button(move.label) { shift(index, by: move.delta) }
                }
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("dock-reorder")) } action: { frame in
            if lift == nil, frames[index] != frame { frames[index] = frame }
        }
    }

    private func panelRow(index: Int, charge: Charge?, date: Date) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            turningTile(index: index, charge: charge, size: min(tile * 0.82, 52), date: date)
            VStack(alignment: .leading, spacing: 1) {
                Text(charge?.title ?? " ")
                    .font(.body.weight(.medium))
                Text(charge.map { "%" + $0.desk.value } ?? " ")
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

    private func moves(_ index: Int, total: Int, horizontal: Bool) -> [DockMove] {
        DockOrder.moves(from: index, count: total, capacity: DockPlan.capacity,
                        horizontal: horizontal, rightToLeft: layoutDirection == .rightToLeft)
    }

    @ViewBuilder
    private func moveControls(_ order: [Charge]) -> some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ryjm.aero.dock-moves") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<min(count, order.count), id: \.self) { index in
                    let desk = order[index].desk.value
                    HStack(spacing: 8) {
                        ForEach(moves(index, total: order.count, horizontal: !isExpanded), id: \.id) { move in
                            Button(move.label) { shift(index, by: move.delta) }
                                .accessibilityIdentifier("dock-move-\(move.id)-\(desk)")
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
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($pressing) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
            .onChanged { value in
                guard charge(at: index) != nil else { return }
                guard case .second(true, let drag) = value else { return }
                beginLift(index, horizontal: horizontal)
                guard lift?.index == index, lift?.settling == false else { return }
                if let drag {
                    updateLift(index, translation: drag.translation)
                    if !horizontal {
                        autoscroll?.update(position: drag.location.y) { distance in
                            scrollLift(by: distance)
                        }
                    }
                }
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
        var translation = translation
        translation.height += lift.scrolled
        let side = lift.horizontal ? translation.height : translation.width
        let tether = DockOrder.tethered(side, limit: min(tile, 54) * 0.6)
        lift.translation = lift.horizontal
            ? CGSize(width: translation.width, height: tether)
            : CGSize(width: tether, height: translation.height)
        destination(&lift, translation: translation)
        self.lift = lift
    }

    private func destination(_ lift: inout DockLift, translation: CGSize) {
        let next = proposed(lift.index, translation: translation, horizontal: lift.horizontal)
        if next != lift.destination {
            if !lift.horizontal, DockOrder.crossesDock(from: lift.destination, to: next, capacity: DockPlan.capacity) {
                boundaryTick += 1
            } else {
                moveTick += 1
            }
            lift.destination = next
        }
    }

    private func scrollLift(by distance: CGFloat) {
        guard var lift, !lift.horizontal, !lift.settling else { return }
        lift.scrolled += distance
        lift.translation.height += distance
        let translation = lift.translation
        destination(&lift, translation: translation)
        self.lift = lift
    }

    private func finishLift() {
        autoscroll?.stop()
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
        let order = ordered
        guard lift == nil, moves(index, total: order.count, horizontal: !isExpanded).contains(where: { $0.delta == delta }),
              charge(at: index, in: order) != nil else { return }
        let next = DockOrder.moved(order, from: index, to: index + delta).map(\.desk.value)
        withAnimation(motion) { preview = next }
        reorder(next)
        if isExpanded, DockOrder.crossesDock(from: index, to: index + delta, capacity: DockPlan.capacity) {
            boundaryTick += 1
        } else {
            dropTick += 1
        }
    }

    private func proposed(_ index: Int, translation: CGSize, horizontal: Bool) -> Int {
        let axis = horizontal ? translation.width : translation.height
        let limit = max(0, reach - 1)
        guard let origin = frames[index] else { return index }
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

    private func mid(_ frame: CGRect, _ horizontal: Bool) -> CGFloat { horizontal ? frame.midX : frame.midY }

    private func settled(_ origin: Int, at destination: Int, horizontal: Bool) -> CGFloat {
        DockOrder.offset(frames: frames, from: origin, to: destination,
                         horizontal: horizontal, ascending: ascending(horizontal))
    }

    private func slide(_ index: Int, horizontal: Bool) -> CGSize {
        guard let lift else { return .zero }
        if index == lift.index { return lift.translation }
        let delta = DockOrder.slideOffset(frames: frames, origin: lift.index, destination: lift.destination,
                                         index: index, horizontal: horizontal, ascending: ascending(horizontal))
        return horizontal ? CGSize(width: delta, height: 0) : CGSize(width: 0, height: delta)
    }
}

@MainActor
private struct DockReorderGesture<Fallback: Gesture>: ViewModifier {
    let fallback: Fallback
    let began: @MainActor () -> Bool
    let changed: @MainActor (CGSize, CGPoint) -> Void
    let ended: @MainActor () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(DockLongPress(began: began, changed: changed, ended: ended))
        } else {
            content.simultaneousGesture(fallback)
        }
    }
}

@available(iOS 18.0, *)
@MainActor
private struct DockLongPress: UIGestureRecognizerRepresentable {
    let began: @MainActor () -> Bool
    let changed: @MainActor (CGSize, CGPoint) -> Void
    let ended: @MainActor () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.4
        recognizer.allowableMovement = 24
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        return recognizer
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began:
            context.coordinator.start = context.converter.location(in: .global)
            if !began() { context.coordinator.start = nil }
        case .changed:
            guard let start = context.coordinator.start else { return }
            let position = context.converter.location(in: .global)
            changed(CGSize(width: position.x - start.x, height: position.y - start.y), position)
        case .ended, .cancelled, .failed:
            guard context.coordinator.start != nil else { return }
            context.coordinator.start = nil
            ended()
        default:
            break
        }
    }

    @MainActor
    final class Coordinator {
        var start: CGPoint?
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

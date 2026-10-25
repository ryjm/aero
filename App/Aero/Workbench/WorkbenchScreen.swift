import SwiftUI

@MainActor
struct WorkbenchScreen: View {
    @Bindable var session: WorkbenchSession
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.workbenchReduceMotion) private var forcedReduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var keyboardUp = false
    private var reduceMotion: Bool { systemReduceMotion || forcedReduceMotion }
    private var typing: Bool { keyboardUp && typeSize.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 0) {
            if !typing {
                WorkbenchHeader(session: session, model: session.current)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .transition(.opacity)
            }
            ZStack {
                WorkbenchPager(model: session.current)
                    .id(session.current.app.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .offset(x: CGFloat(session.direction) * 70).combined(with: .opacity),
                        removal: .offset(x: CGFloat(session.direction) * -70).combined(with: .opacity)
                    ))
            }
            .clipped()
        }
        .background {
            ZStack(alignment: .top) {
                OceanBackground()
                OceanTopScrim()
            }
            .accessibilityHidden(true)
        }
        .tint(.tide)
        .environment(\.workbenchTyping, typing)
        .animation(LogbookMotion.fade, value: typing)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workbench-screen")
        .animation(reduceMotion ? LogbookMotion.fade : ChromeMotion.morph, value: session.current.app.id)
    }
}

private struct WorkbenchTypingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var workbenchTyping: Bool {
        get { self[WorkbenchTypingKey.self] }
        set { self[WorkbenchTypingKey.self] = newValue }
    }
}

@MainActor
struct WorkbenchHeader: View {
    @Bindable var session: WorkbenchSession
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    let model: WorkbenchModel

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                layout(stacked: true)
            } else {
                ViewThatFits(in: .horizontal) {
                    layout(stacked: false)
                    layout(stacked: true)
                }
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
            guard abs(value.translation.width) > 28,
                  abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
            session.move(value.translation.width < 0 ? 1 : -1)
        })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workbench-header")
        .sensoryFeedback(.selection, trigger: session.current.app.id)
    }

    private func layout(stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        let shape = stacked ? AnyShape(RoundedRectangle(cornerRadius: 28, style: .continuous)) : AnyShape(Capsule())
        return layout { headerContents }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background {
                shape.fill(Color.shore)
                    .overlay(shape.stroke(Color.primary.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
            }
    }

    @ViewBuilder private var headerContents: some View {
        if session.ring.canSwipe { tiles }
        VStack(spacing: 0) {
            Text(model.app.title(for: model.ring.pane))
                .font(.system(.title3, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 0) {
                ForEach(WorkbenchPane.allCases, id: \.self) { pane in
                    Button { model.ring.jump(to: pane) } label: {
                        Circle().fill(pane == model.ring.pane ? Color.tide : Color.primary.opacity(0.4))
                            .frame(width: 6, height: 6)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(model.app.title(for: pane))
                    .accessibilityAddTraits(pane == model.ring.pane ? .isSelected : [])
                    .accessibilityHidden(true)
                    .accessibilityIdentifier("workbench-dot-\(pane.rawValue)")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
            guard abs(value.translation.height) > 28,
                  abs(value.translation.height) > abs(value.translation.width) * 1.4 else { return }
            model.stepPane(value.translation.height < 0 ? 1 : -1)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(model.app.title) \(model.app.title(for: model.ring.pane))")
        .accessibilityValue("page \(model.ring.pane.rawValue + 1) of 3")
        .accessibilityIdentifier("workbench-pane-control")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.stepPane(1)
            case .decrement: model.stepPane(-1)
            @unknown default: break
            }
        }
    }

    private var tiles: some View {
        HStack(spacing: 4) {
            ForEach(session.models, id: \.app.id) { entry in
                let selected = entry.app.id == model.app.id
                let size: CGFloat = selected ? 40 : 28
                let panel = scheme == .dark ? DocketColor.shoreDark : DocketColor.shoreLight
                let color = entry.app.tileColor.legible(on: panel)
                Button { session.switchTo(entry.app.id) } label: {
                    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                        .fill(Color(red: color.red, green: color.green, blue: color.blue))
                        .overlay {
                            Text(entry.app.title.prefix(1))
                                .font(.system(size: size * 0.46, weight: .semibold, design: .serif))
                                .foregroundStyle(color.isLight ? Color.black : Color.white)
                        }
                        .frame(width: size, height: size)
                        .padding(3)
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.tide, lineWidth: 2)
                            }
                        }
                        .frame(minWidth: 44, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityLabel("Switch to \(entry.app.title)")
                .accessibilityIdentifier("workbench-app-\(entry.app.id.rawValue)")
            }
        }
    }
}

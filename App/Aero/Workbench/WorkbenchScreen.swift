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
    private let look = TaskLook.selected

    var body: some View {
        Group {
            if look.sheet { sheet } else { floating }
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

    private var floating: some View {
        VStack(spacing: 0) {
            if !typing {
                header
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .transition(.opacity)
            }
            pager
        }
    }

    private var sheet: some View {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        return VStack(spacing: 0) {
            if !typing {
                header
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                    .transition(.opacity)
                Rectangle()
                    .fill(Color.primary.opacity(0.1))
                    .frame(height: 1)
                    .accessibilityHidden(true)
            }
            pager
        }
        .background(Color.shore)
        .clipShape(shape)
        .overlay(shape.stroke(Color.primary.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var header: some View {
        if look.paneTabs {
            WorkbenchHeader(session: session, model: session.current, look: look)
        } else {
            WorkbenchHeader(session: session, model: session.current, look: look)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }

    private var pager: some View {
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tab
    @State private var stripWidth: CGFloat = 0
    let model: WorkbenchModel
    var look = TaskLook.selected

    var body: some View {
        Group {
            if look.paneTabs {
                tabbed
            } else if typeSize.isAccessibilitySize {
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

    private func backing<S: Shape>(_ shape: S) -> some View {
        shape.fill(Color.shore)
            .overlay(shape.stroke(Color.primary.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
    }

    private var tabbed: some View {
        VStack(spacing: 6) {
            if session.ring.canSwipe { tiles }
            paneControl(paneTabs)
        }
        .padding(look.sheet ? 0 : 10)
        .background {
            if !look.sheet { backing(RoundedRectangle(cornerRadius: 32, style: .continuous)) }
        }
    }

    @ViewBuilder private var paneTabs: some View {
        Group {
            if typeSize.isAccessibilitySize {
                tabStrip(AnyLayout(VStackLayout(spacing: 0)), shape: AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)), group: "column")
            } else {
                ScrollView(.horizontal) {
                    tabStrip(AnyLayout(HStackLayout(spacing: 0)), shape: AnyShape(Capsule()), group: "row")
                        .frame(minWidth: stripWidth)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .scrollIndicators(.hidden)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripWidth = $0 }
            }
        }
        .animation(reduceMotion ? nil : ChromeMotion.morph, value: model.ring.pane)
    }

    private func tabStrip(_ layout: AnyLayout, shape: AnyShape, group: String) -> some View {
        layout {
            ForEach(WorkbenchPane.allCases, id: \.self) { pane in
                let selected = pane == model.ring.pane
                Text(model.app.title(for: pane))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? Color.shore : Color.primary.opacity(0.72))
                    .fixedSize()
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background {
                        if selected {
                            shape.fill(Color.tide).matchedGeometryEffect(id: group, in: tab)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { model.ring.jump(to: pane) }
                    .accessibilityHidden(true)
            }
        }
        .padding(3)
        .background(shape.fill(Color.primary.opacity(0.07)))
    }

    private func layout(stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        let shape = stacked ? AnyShape(RoundedRectangle(cornerRadius: 28, style: .continuous)) : AnyShape(Capsule())
        return layout {
            if session.ring.canSwipe { tiles }
            paneControl(dots)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background { backing(shape) }
    }

    private var dots: some View {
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
                    .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func paneControl<Content: View>(_ content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 10).onEnded { value in
                let rise = value.predictedEndTranslation.height
                guard abs(rise) > 28, abs(rise) > abs(value.predictedEndTranslation.width) * 1.4 else { return }
                model.stepPane(rise < 0 ? 1 : -1)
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

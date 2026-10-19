import AeroKit
import SwiftUI

struct SeerModule: NativeScreen {
    let id: ModuleID
    let version: ModuleVersion

    init() throws {
        id = try ModuleID("seer")
        version = try ModuleVersion("1.0.0")
    }

    @MainActor func makeView(_ context: NativeContext) -> AnyView {
        AnyView(SeerScreen(context: context))
    }
}

struct SeerScreen: View {
    let context: NativeContext
    @State private var state = SeerScreenState()
    @State private var selectedGroup: SeerReviewGroup?

    var body: some View {
        VStack {
            if let group = selectedGroup {
                SeerDeckView(group: group)
                    .id(group.name)
            } else if state.isLoading {
                ProgressView("Loading Seer")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section {
                        if state.groups.isEmpty {
                            ContentUnavailableView("No cards due", systemImage: "checkmark.circle",
                                description: Text("Open Seer on the web to manage your stacks."))
                        } else {
                            ForEach(state.groups, id: \.name) { group in
                                Button {
                                    selectedGroup = group
                                } label: {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(group.title)
                                        Spacer()
                                        Text("\(group.cards.count) due")
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                        Image(systemName: "chevron.forward")
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                            .accessibilityHidden(true)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("seer-stack-\(group.name.rawValue)")
                            }
                        }
                    } header: {
                        Text("\(state.due) due")
                            .font(.headline)
                            .monospacedDigit()
                            .textCase(nil)
                            .accessibilityIdentifier("seer-due")
                    } footer: {
                        Text("Browse cards without grading. Your review queue stays unchanged.")
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-screen")
        .navigationTitle(selectedGroup?.title ?? "Seer")
        .navigationBarTitleDisplayMode(selectedGroup == nil ? .automatic : .inline)
        .navigationBarBackButtonHidden(selectedGroup != nil)
        .toolbar {
            if selectedGroup != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Seer", systemImage: "chevron.backward") {
                        selectedGroup = nil
                    }
                    .labelStyle(.titleAndIcon)
                    .accessibilityLabel("Seer")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                SeerWebButton(openWeb: context.openWeb)
            }
        }
        .task {
            await SeerScreenLoader.run(access: context.access, update: { state = $0 }, openWeb: context.openWeb)
        }
    }
}

private struct SeerDeckView: View {
    let group: SeerReviewGroup
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var deck = SeerDeckState()
    @State private var flipTrigger = 0

    var body: some View {
        VStack(spacing: 16) {
            if group.cards.indices.contains(deck.index) {
                let card = group.cards[deck.index].item.content
                Text(card.title)
                    .font(.headline)
                    .padding(.horizontal)
                ScrollView {
                    ZStack {
                        face(card.front, back: false)
                        face(card.back, back: true)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: 280)
                    .background(.background, in: RoundedRectangle(cornerRadius: 16))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16).stroke(.secondary.opacity(0.3))
                    }
                    .rotation3DEffect(.degrees(reduceMotion ? 0 : (deck.isBack ? 180 : 0)), axis: (x: 0, y: 1, z: 0))
                    .contentShape(RoundedRectangle(cornerRadius: 16))
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 30)
                            .exclusively(before: TapGesture())
                            .onEnded { value in
                                switch value {
                                case let .first(drag):
                                    let horizontal = drag.translation.width
                                    guard abs(horizontal) > 60, abs(horizontal) > abs(drag.translation.height) else { return }
                                    move(horizontal < 0 ? 1 : -1)
                                case .second:
                                    flip()
                                }
                            }
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(deck.isBack ? card.back : card.front)
                    .accessibilityHint("Tap to flip. Swipe left or right to browse without grading.")
                    .accessibilityIdentifier(deck.isBack ? "seer-card-back" : "seer-card-front")
                    .accessibilityAction(.default) { flip() }
                    .accessibilityAction(named: "Next card") { move(1) }
                    .accessibilityAction(named: "Previous card") { move(-1) }
                    .id(deck.index)
                    .transition(reduceMotion ? .opacity : .slide)
                    .padding(.horizontal)
                }
                Text("\(deck.index + 1) of \(group.cards.count)")
                    .monospacedDigit()
                Text("Tap to flip · Swipe to browse\nRead-only — no grades are sent.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.vertical)
        .sensoryFeedback(.impact(weight: .light), trigger: flipTrigger)
    }

    private func face(_ text: String, back: Bool) -> some View {
        Text(verbatim: text)
            .font(.title3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rotation3DEffect(.degrees(reduceMotion ? 0 : (back ? 180 : 0)), axis: (x: 0, y: 1, z: 0))
            .opacity(deck.isBack == back ? 1 : 0)
            .accessibilityHidden(true)
    }

    private func flip() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            deck.flip()
        }
        flipTrigger += 1
    }

    private func move(_ offset: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            deck.move(by: offset, count: group.cards.count)
        }
    }
}

private struct SeerWebButton: View {
    let openWeb: @MainActor () async -> Void
    @State private var requested = false

    var body: some View {
        Button("Open on web") { requested = true }
            .disabled(requested)
            .task(id: requested) {
                if requested { await openWeb() }
            }
    }
}

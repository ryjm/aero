import Accessibility
import AeroKit
import SwiftUI

func dispatchSeerReviewKey(_ key: KeyEquivalent, phase: KeyPress.Phases, revealed: Bool,
                           flip: () -> Void, grade: (SeerGrade) -> Void) -> KeyPress.Result {
    if key == .space {
        if phase == .down {
            if revealed { grade(.good) } else { flip() }
        }
    } else if let value = SeerGrade.allCases.first(where: { KeyEquivalent($0.key) == key }) {
        if phase == .down { grade(value) }
    } else {
        return .ignored
    }
    return .handled
}

struct SeerReviewScreen: View {
    let store: SeerStore
    let openLibrary: () -> Void
    let openSettings: () -> Void
    @State private var visit = UUID()
    @State private var selections = 0
    @State private var flips = 0
    @FocusState private var keyboardFocus: Bool
    @AccessibilityFocusState(for: .voiceOver) private var focus: ReadingFocus?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase

    private var session: SeerReviewSession { store.review }

    private enum ReadingFocus: Hashable { case card(CardKey, revealed: Bool), problem, empty }

    private var readingFocus: ReadingFocus? {
        switch session.page {
        case let .card(face, revealed): session.message == nil ? .card(face.key, revealed: revealed) : .problem
        case .unknown, .missing, .unavailable, .receiptLimit: .problem
        case .empty: .empty
        default: nil
        }
    }

    private var keyboardCard: ReadingFocus? {
        guard case let .card(face, revealed) = session.page else { return nil }
        return .card(face.key, revealed: revealed)
    }

    private var saving: Bool {
        switch session.page {
        case .preparing, .saving: true
        default: false
        }
    }

    var body: some View {
        let presented = session.page
        VStack(spacing: 14) {
            switch presented {
            case .loading, .reconciling:
                SeerStateScroll { ProgressView("Loading review") }
            case .preparing, .saving:
                SeerStateScroll {
                    ProgressView("Saving answer")
                        .accessibilityIdentifier("seer-review-saving")
                }
            case let .unknown(submission, receipt):
                unknownResult(for: submission, receipt: receipt)
            case let .receiptLimit(receipt):
                receiptLimit(receipt)
            case .missing:
                unavailable("Card unavailable", message: "This card is not in the library.", id: "seer-card-missing")
            case let .unavailable(reason):
                unavailable("Review unavailable", message: reason, id: "seer-review-unavailable")
            case .empty:
                empty
            case let .card(face, revealed):
                header
                if typeSize.isAccessibilitySize {
                    ScrollView {
                        VStack(spacing: 14) {
                            if let message = session.message { problemBar(message) }
                            card(face, revealed: revealed, scrolls: false, from: presented)
                        }
                    }
                    .id(revealed)
                    .scrollBounceBehavior(.basedOnSize)
                } else {
                    card(face, revealed: revealed, scrolls: true, from: presented)
                    if let message = session.message { problemBar(message) }
                }
                controls(for: face, revealed: revealed, from: presented)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.38, dampingFraction: 0.86), value: flips)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-review")
        .sensoryFeedback(.selection, trigger: selections)
        .sensoryFeedback(.success, trigger: session.done) { old, new in new > old }
        .sensoryFeedback(.error, trigger: session.message) { _, new in new != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: flips)
        .onChange(of: keyboardCard, initial: true) { _, key in keyboardFocus = key != nil }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, keyboardCard != nil { keyboardFocus = true }
        }
        .onAppear { session.enter(store, visit: visit) }
        .onDisappear { session.leave(visit: visit) }
        .onChange(of: readingFocus, initial: true) { _, destination in focus = destination }
        .onChange(of: saving, initial: true) { _, saving in
            if saving { AccessibilityNotification.Announcement("Saving answer").post() }
        }
        .task(id: session.page == .empty) { await session.pollWhileEmpty() }
    }

    private func card(_ face: SeerReviewFace, revealed: Bool, scrolls: Bool, from presented: SeerReviewSession.Page) -> some View {
        SeerReviewCard(card: face, revealed: revealed, scrolls: scrolls, flip: { flip(from: presented) }) { note in
            let origin = face.followedOwner.map { "\(face.stackTitle) · \($0.name)" } ?? face.stackTitle
            SeerNoteText(note: note)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .focusable(interactions: .edit)
                .focused($keyboardFocus)
                .onKeyPress(phases: [.down, .repeat, .up]) { reviewKey($0, from: presented) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(note.plainText)
                .accessibilityValue("\(revealed ? "Answer" : "Question"), \(face.item.content.title), \(origin), Box \(face.item.learn.box), card \(session.done + 1) of \(session.done + session.remaining)")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(revealed ? "Double tap to show the question." : "Double tap to show the answer.")
                .accessibilityIdentifier(revealed ? "seer-card-back" : "seer-card-front")
                .accessibilityFocused($focus, equals: .card(face.key, revealed: revealed))
                .accessibilityAction { flip(from: presented) }
                .accessibilityActions {
                    if revealed, session.canGrade {
                        ForEach(SeerGrade.allCases, id: \.self) { value in
                            Button(value.title) { grade(value, from: presented) }
                        }
                    }
                }
        }
        .id(face.key)
    }

    @ViewBuilder private var header: some View {
        if let progress = session.progress {
            ProgressView(value: progress) {
                Text(session.tally)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color(uiColor: .label))
                    .frame(minHeight: 44, alignment: .leading)
            }
            .progressViewStyle(.linear)
            .tint(.primary)
            .accessibilityLabel(session.tally)
            .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
            .accessibilityIdentifier("seer-tally")
        }
    }

    @ViewBuilder private func controls(for face: SeerReviewFace, revealed: Bool, from presented: SeerReviewSession.Page) -> some View {
        if revealed, !face.key.item.isFormAddressable {
            Text("Seer can’t grade this card because its ID starts with a digit.")
                .font(.subheadline)
                .foregroundStyle(Color(uiColor: .label))
                .accessibilityIdentifier("seer-grade-unavailable")
        } else if revealed {
            SeerGradeRow { grade($0, from: presented) }
                .disabled(!session.canGrade)
        } else {
            Button("Show answer") { flip(from: presented) }
                .buttonStyle(SeerCapsuleStyle(prominent: true))
                .accessibilityIdentifier("seer-show-answer")
        }
    }

    private func problemBar(_ message: String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color(uiColor: .label))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityFocused($focus, equals: .problem)
            Button(action: session.dismissMessage) {
                Text("Dismiss")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .label))
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-review-problem")
    }

    private func reviewKey(_ press: KeyPress, from presented: SeerReviewSession.Page) -> KeyPress.Result {
        guard press.modifiers.isEmpty, case let .card(_, revealed) = presented else { return .ignored }
        return dispatchSeerReviewKey(press.key, phase: press.phase, revealed: revealed,
                                     flip: { flip(from: presented) }, grade: { grade($0, from: presented) })
    }

    private func unavailable(_ title: String, message: String, id: String) -> some View {
        SeerStateScroll {
            SeerStateHeading(title: title, id: id)
                .accessibilityFocused($focus, equals: .problem)
            SeerStateDescription(text: message, id: "seer-read-problem")
            SeerStateButton(title: "Refresh", action: session.refresh)
                .accessibilityIdentifier("seer-review-retry")
        }
    }

    private func unknownResult(for submission: SeerReviewSession.Submission, receipt: SeerReceipt?) -> some View {
        let message = session.canLeaveUnconfirmed
            ? "The card changed. Your original answer may still be recorded."
            : session.message ?? receipt?.outcome ?? "This answer may already be saved. Check its result before grading again."
        return SeerStateScroll {
            SeerStateHeading(title: "Answer not confirmed", id: "seer-review-unknown")
                .accessibilityFocused($focus, equals: .problem)
            Text(submission.face.item.content.title)
                .font(.headline)
                .foregroundStyle(Color(uiColor: .label))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            SeerStateDescription(text: message, id: "seer-review-problem")
            if receipt?.isExpired == true {
                SeerStateButton(title: "Review current queue", action: session.reviewAfterExpiry)
                    .accessibilityIdentifier("seer-current-queue")
            } else {
                SeerStateButton(title: "Check result", action: session.checkResult)
                    .accessibilityIdentifier("seer-check-result")
                if session.canLeaveUnconfirmed {
                    SeerStateButton(title: "Leave unconfirmed", action: session.leaveUnconfirmed)
                        .accessibilityIdentifier("seer-leave-unconfirmed")
                } else if submission.envelope.canReplay(after: receipt), case let .answer(_, grade) = submission.envelope.action {
                    SeerStateButton(title: "Resend \(grade.title)") { session.resendMissingGrade() }
                        .accessibilityIdentifier("seer-resend-original")
                }
            }
        }
    }

    private func receiptLimit(_ receipt: SeerReceipt) -> some View {
        SeerStateScroll {
            SeerStateHeading(title: "Answer not saved", id: "seer-receipt-limit")
                .accessibilityFocused($focus, equals: .problem)
            SeerStateDescription(text: receipt.outcome, id: "seer-review-problem")
            SeerStateButton(title: "Open Settings", action: openSettings)
                .accessibilityIdentifier("seer-open-settings")
            SeerStateButton(title: "Review current queue", action: session.refresh)
                .accessibilityIdentifier("seer-current-queue")
        }
    }

    private var empty: some View {
        let title = session.done > 0 ? "Session complete" : "Nothing to review"
        return SeerStateScroll {
            SeerStateHeading(title: title, id: "seer-review-empty")
                .accessibilityFocused($focus, equals: .empty)
            SeerStateDescription(text: session.emptyReadFailed ? "Could not refresh. Checking again shortly." :
                (session.done > 0 ? session.completion : "Cards you miss return here on their own."), id: "seer-review-empty-description")
            SeerStateButton(title: "Open library", action: openLibrary)
                .accessibilityIdentifier("seer-open-library")
        }
    }

    private func flip(from presented: SeerReviewSession.Page) {
        guard case let .card(_, before) = session.page else { return }
        session.flip(from: presented, visit: visit)
        if case let .card(_, after) = session.page, after != before { flips += 1 }
    }

    private func grade(_ grade: SeerGrade, from presented: SeerReviewSession.Page) {
        if session.grade(grade, from: presented, visit: visit) != nil { selections += 1 }
    }
}

/// Four grades in the order shown by the web review form.
struct SeerGradeRow: View {
    let grade: (SeerGrade) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize

    var body: some View {
        let needsGrid = typeSize.isAccessibilitySize && verticalSize != .compact
        let layout = needsGrid
            ? AnyLayout(GridLayout(horizontalSpacing: 10, verticalSpacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if needsGrid {
                GridRow { button(.again); button(.hard) }
                GridRow { button(.good); button(.easy) }
            } else {
                ForEach(SeerGrade.allCases, id: \.self) { button($0) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Grade")
    }

    private func button(_ value: SeerGrade) -> some View {
        Button(value.title) { grade(value) }
            .buttonStyle(SeerCapsuleStyle(prominent: value == .good, tone: tone(value)))
            .accessibilityHint("Grades this card \(value.title) and shows the next one.")
            .accessibilityIdentifier("seer-grade-\(value.rawValue)")
    }

    private func tone(_ value: SeerGrade) -> Color {
        switch value {
        case .again: SeerTone.danger
        case .hard: SeerTone.warn
        case .good: .primary
        case .easy: SeerTone.ok
        }
    }
}

/// A resolved, rendered card. Missing or unconfirmed heads never install these actions.
private struct SeerReviewCard<Note: View>: View {
    let card: SeerReviewFace
    let revealed: Bool
    let scrolls: Bool
    let flip: () -> Void
    @ViewBuilder let note: (SeerNote) -> Note
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let face = SeerCardFace(card: card, question: SeerNote(card.item.content.front), answer: SeerNote(card.item.content.back),
                                back: revealed, scrolls: scrolls, note: note)
        Group {
            if reduceMotion {
                face.id(revealed).transition(.opacity)
            } else {
                SeerCardFlip(face: face, angle: revealed ? 180 : 0)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .onTapGesture(perform: flip)
        .accessibilityElement(children: .contain)
        .frame(maxWidth: .infinity, maxHeight: scrolls ? .infinity : nil)
    }
}

private struct SeerCardFlip<Note: View>: View, Animatable {
    let face: SeerCardFace<Note>
    var angle: Double

    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let isBack = angle >= 90
        face.showing(back: isBack)
            .compositingGroup()
            .rotation3DEffect(.degrees(angle - (isBack ? 180 : 0)), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
    }
}

private struct SeerCardFace<Note: View>: View {
    let card: SeerReviewFace
    let question: SeerNote
    let answer: SeerNote
    var back: Bool
    let scrolls: Bool
    @ViewBuilder let note: (SeerNote) -> Note
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    func showing(back: Bool) -> SeerCardFace {
        var face = self
        face.back = back
        return face
    }

    var body: some View {
        let palette = SeerPalette(name: card.key.stack.rawValue)
        Group {
            if scrolls {
                ScrollView { content(palette) }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.visible)
                    .scrollIndicatorsFlash(onAppear: true)
            } else {
                content(palette)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: scrolls ? .infinity : nil, alignment: .topLeading)
        .padding(20)
        .foregroundStyle(palette.ink(scheme))
        .tint(palette.ink(scheme))
        .background(palette.paper(scheme), in: RoundedRectangle(cornerRadius: 20))
        .background {
            SeerPileEdges(count: 2, paper: palette.backing(scheme), ink: palette.ink(scheme))
        }
    }

    private func content(_ palette: SeerPalette) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if !typeSize.isAccessibilitySize { heading; source }
            note(back ? answer : question)
            if typeSize.isAccessibilitySize { source; heading }
            if back {
                Rectangle()
                    .fill(palette.ink(scheme).opacity(0.18))
                    .frame(height: 1)
                    .accessibilityHidden(true)
                Text(question.markdown)
                    .font(.subheadline)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(question.plainText)
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                Text(back ? "Answer" : "Question")
                    .font(.subheadline.weight(.semibold))
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                SeerChip(text: "Box \(card.item.learn.box)")
            }
            Text(card.item.content.title)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(card.stackTitle)
                .accessibilityIdentifier("seer-card-origin")
            if let owner = card.followedOwner {
                Text("by \(owner.name)")
                    .accessibilityIdentifier("seer-card-owner")
            }
        }
        .font(.footnote.weight(.medium))
        .fixedSize(horizontal: false, vertical: true)
    }
}

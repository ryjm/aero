import AeroKit
import SwiftUI

struct SeerReviewScreen: View {
    let store: SeerStore
    let openLibrary: () -> Void
    @State private var selections = 0
    @State private var flips = 0
    @AccessibilityFocusState(for: .voiceOver) private var focus: ReadingFocus?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var session: SeerReviewSession { store.review }

    private enum ReadingFocus: Hashable { case card(CardKey), problem, empty }

    private var readingFocus: ReadingFocus? {
        switch session.page {
        case let .card(face, _): session.message == nil ? .card(face.key) : .problem
        case .unknown, .missing, .unavailable: .problem
        case .empty: .empty
        default: nil
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            switch session.page {
            case .loading, .reconciling:
                ProgressView("Loading review")
            case .preparing, .saving:
                ProgressView("Saving answer")
                    .accessibilityIdentifier("seer-review-saving")
            case let .unknown(submission, receipt):
                unknownResult(for: submission, receipt: receipt)
            case .missing:
                unavailable("Card unavailable", message: "This card is not in the library.", id: "seer-card-missing")
            case let .unavailable(reason):
                unavailable("Review unavailable", message: reason, id: "seer-review-unavailable")
            case .empty:
                empty
            case let .card(face, revealed):
                if typeSize.isAccessibilitySize {
                    ScrollView {
                        VStack(spacing: 14) {
                            if let message = session.message { problemBar(message) }
                            header
                            card(face, revealed: revealed, scrolls: false)
                        }
                    }
                    .id(revealed)
                    .scrollBounceBehavior(.basedOnSize)
                } else {
                    header
                    card(face, revealed: revealed, scrolls: true)
                    if let message = session.message { problemBar(message) }
                }
                controls(revealed: revealed)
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
        .onAppear { session.enter(store) }
        .onDisappear { session.leave() }
        .onChange(of: readingFocus) { _, destination in focus = destination }
        .task(id: session.page == .empty) { await session.pollWhileEmpty() }
    }

    private func card(_ face: SeerReviewFace, revealed: Bool, scrolls: Bool) -> some View {
        SeerReviewCard(
            card: face, revealed: revealed, scrolls: scrolls, position: session.done + 1,
            total: session.done + session.remaining, flip: flip, grade: grade
        )
        .accessibilityFocused($focus, equals: .card(face.key))
        .id(face.key)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(session.tally)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .accessibilityIdentifier("seer-tally")
            if session.done > 0, let progress = session.progress {
                ProgressView(value: progress)
                    .tint(.primary)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func controls(revealed: Bool) -> some View {
        if revealed {
            SeerGradeRow(grade: grade)
                .overlay(alignment: .topLeading) {
                    Button("Good") { grade(.good) }
                        .keyboardShortcut(.space, modifiers: [])
                        .frame(width: 0, height: 0)
                        .clipped()
                        .opacity(0)
                        .accessibilityHidden(true)
                }
        } else {
            Button("Show answer", action: flip)
                .buttonStyle(SeerCapsuleStyle(prominent: true))
                .keyboardShortcut(.space, modifiers: [])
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
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityFocused($focus, equals: .problem)
            Button("Dismiss", action: session.dismissMessage)
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(minHeight: 44)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-review-problem")
    }

    private func stateDescription(_ message: String) -> some View {
        Text(message)
            .font(.body)
            .foregroundStyle(Color(uiColor: .label))
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center)
    }

    private func unavailable(_ title: String, message: String, id: String) -> some View {
        ContentUnavailableView {
            Text(title).accessibilityIdentifier(id)
        } description: {
            stateDescription(message)
                .accessibilityFocused($focus, equals: .problem)
                .accessibilityIdentifier("seer-read-problem")
        } actions: {
            Button("Refresh", action: session.refresh)
                .foregroundStyle(.primary)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("seer-review-retry")
        }
    }

    private func unknownResult(for submission: SeerReviewSession.Submission, receipt: SeerReceipt?) -> some View {
        ContentUnavailableView {
            Text("Answer not confirmed")
        } description: {
            VStack(spacing: 8) {
                Text(submission.face.item.content.title)
                    .font(.headline)
                    .foregroundStyle(Color(uiColor: .label))
                stateDescription(session.message ?? receipt?.outcome ?? "This answer may already be saved. Check its result before grading again.")
                    .accessibilityFocused($focus, equals: .problem)
                    .accessibilityIdentifier("seer-review-problem")
            }
        } actions: {
            if receipt?.isExpired == true {
                Button("Review current queue", action: session.reviewAfterExpiry)
            } else {
                Button("Check result", action: session.checkResult)
                    .accessibilityIdentifier("seer-check-result")
                if submission.envelope.canReplay(after: receipt), case let .answer(_, grade) = submission.envelope.action {
                    Button("Resend \(grade.title)") { session.resendMissingGrade() }
                        .accessibilityIdentifier("seer-resend-original")
                }
            }
        }
        .foregroundStyle(.primary)
        .tint(.primary)
    }

    private var empty: some View {
        let title = session.done > 0 ? "Session complete" : "Nothing to review"
        return ContentUnavailableView {
            Label(title, systemImage: session.done > 0 ? "checkmark.seal" : "checkmark.circle")
                .accessibilityIdentifier("seer-review-empty")
                .accessibilityFocused($focus, equals: .empty)
        } description: {
            stateDescription(session.emptyReadFailed ? "Could not refresh. Checking again shortly." :
                (session.done > 0 ? session.completion : "Cards you miss return here on their own."))
        } actions: {
            Button(action: openLibrary) {
                Text("Open library")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.bordered)
            .foregroundStyle(.primary)
            .accessibilityIdentifier("seer-open-library")
        }
    }

    private func flip() {
        session.flip()
        flips += 1
    }

    private func grade(_ grade: SeerGrade) {
        if session.grade(grade) != nil { selections += 1 }
    }
}

/// Four grade buttons in the web's order. Good is the default and carries the space key once the answer shows.
struct SeerGradeRow: View {
    let grade: (SeerGrade) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(GridLayout(horizontalSpacing: 10, verticalSpacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if typeSize.isAccessibilitySize {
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
            .keyboardShortcut(KeyEquivalent(value.key), modifiers: [])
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
struct SeerReviewCard: View {
    let card: SeerReviewFace
    let revealed: Bool
    let scrolls: Bool
    let position: Int
    let total: Int
    let flip: () -> Void
    let grade: (SeerGrade) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let face = SeerCardFace(item: card.item, origin: card.origin, revealed: revealed, scrolls: scrolls, stackName: card.key.stack.rawValue)
        Group {
            if reduceMotion {
                face.id(revealed).transition(.opacity)
            } else {
                SeerCardFlip(face: face, angle: revealed ? 180 : 0)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .onTapGesture(perform: flip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(revealed ? face.answer.accessibilityLabel : face.question.accessibilityLabel)
        .accessibilityValue("\(revealed ? "Answer" : "Question"), \(face.title), \(card.origin), Box \(face.box), card \(position) of \(total)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(revealed ? "Double tap to show the question." : "Double tap to show the answer.")
        .accessibilityIdentifier(revealed ? "seer-card-back" : "seer-card-front")
        .accessibilityAction { flip() }
        .accessibilityActions {
            if revealed {
                ForEach(SeerGrade.allCases, id: \.self) { value in
                    Button(value.title) { grade(value) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: scrolls ? .infinity : nil)
    }
}

struct SeerCardFlip: View, Animatable {
    let face: SeerCardFace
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

struct SeerCardFace: View {
    let title: String
    let origin: String
    let box: Int
    let question: SeerNote
    let answer: SeerNote
    let back: Bool
    let scrolls: Bool
    let stackName: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    init(item: SeerItem, origin: String, revealed: Bool, scrolls: Bool, stackName: String) {
        title = item.content.title
        self.origin = origin
        box = item.learn.box
        question = SeerNote(item.content.front)
        answer = SeerNote(item.content.back)
        back = revealed
        self.scrolls = scrolls
        self.stackName = stackName
    }

    private init(copying face: SeerCardFace, back: Bool) {
        title = face.title
        origin = face.origin
        box = face.box
        question = face.question
        answer = face.answer
        self.back = back
        scrolls = face.scrolls
        stackName = face.stackName
    }

    func showing(back: Bool) -> SeerCardFace {
        SeerCardFace(copying: self, back: back)
    }

    var body: some View {
        let palette = SeerPalette(name: stackName)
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
            if !typeSize.isAccessibilitySize { heading }
            SeerNoteText(note: back ? answer : question)
            if typeSize.isAccessibilitySize { heading }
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
                SeerChip(text: "Box \(box)")
            }
            Text(title)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(origin)
                .font(.footnote.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

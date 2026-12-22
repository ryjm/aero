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
    let isPresented: @MainActor () -> Bool
    let openLibrary: () -> Void
    let settings: SeerSettingsRequest
    let openAssistantSettings: () -> Void
    @State private var assisting: SeerAssistantVisit?
    @State private var visit = UUID()
    @State private var selections = 0
    @State private var submitted: SubmittedAnswer?
    @State private var flips = 0
    @GestureState private var draggingCard = false
    @State private var cardSwipe = SeerReviewSwipe.idle
    /// Where the reader last scrolled to on each side of the current card, in either layout. A text
    /// size change across the accessibility sizes swaps the layout; the new one starts there.
    @State private var cardPlaces = SeerReadingPlaces()
    @FocusState private var keyboardFocus: Bool
    @AccessibilityFocusState(for: .voiceOver) private var focus: ReadingFocus?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.seerPapers) private var papers
    @Environment(\.scenePhase) private var scenePhase

    private var session: SeerReviewSession { store.review }

    private struct SubmittedAnswer {
        let page: SeerReviewSession.Page
        let grade: SeerGrade
        let swipe: SeerReviewSwipe
        let done: Int
        let remaining: Int
        let tally: String
        let progress: Double?
    }

    private var pending: SubmittedAnswer? {
        switch session.page {
        case .preparing, .saving, .loading, .reconciling: submitted
        default: nil
        }
    }

    /// `notice` is a disposition carried onto a state page, such as an answer left unconfirmed.
    private enum ReadingFocus: Hashable { case card(CardKey, revealed: Bool), problem, empty, notice }

    private var readingFocus: ReadingFocus? {
        guard assisting == nil else { return nil }
        return switch session.page {
        case let .card(face, revealed, _): session.message == nil ? .card(face.key, revealed: revealed) : .problem
        case .missing, .unavailable: session.message == nil ? .problem : .notice
        case .unknown, .receiptLimit: .problem
        case .empty: session.message == nil ? .empty : .notice
        default: nil
        }
    }

    private var keyboardCard: ReadingFocus? {
        guard assisting == nil, case let .card(face, revealed, _) = session.page else { return nil }
        return .card(face.key, revealed: revealed)
    }

    /// A check reads the receipt and sends nothing, so it never says it is saving.
    private var busy: String? {
        switch session.page {
        case .preparing, .saving: "Saving answer"
        case .checking: "Checking result"
        default: nil
        }
    }

    var body: some View {
        let presented = session.page
        let chosen = session.assistantRow
        keyboardReview(presented, chosen: chosen)
            .onAppear { session.enter(store, visit: visit) }
            .onDisappear(perform: leaveReview)
            .onChange(of: draggingCard) { if !draggingCard { cardSwipe = .idle } }
            .onChange(of: session.page) { if pending == nil { submitted = nil } }
            .onChange(of: readingFocus, initial: true) { _, destination in focus = destination }
            .onChange(of: busy, initial: true) { _, busy in
                if let busy { AccessibilityNotification.Announcement(busy).post() }
            }
            .task(id: session.page == .empty) { await session.pollWhileEmpty() }
    }

    private func keyboardReview(_ presented: SeerReviewSession.Page, chosen: SeerChoice?) -> some View {
        reviewPage(presented, chosen: chosen)
            .focusable(keyboardCard != nil, interactions: .edit)
            .focused($keyboardFocus)
            .onKeyPress(phases: [.down, .repeat, .up]) { reviewKey($0, from: presented, chosen: chosen) }
            .onChange(of: keyboardCard, initial: true) { _, key in keyboardFocus = key != nil }
            .onChange(of: keyboardCard) { _, card in
                guard case let .card(key, _) = card else { return }
                cardPlaces.keep(only: [SeerCardSide(card: key, back: false), SeerCardSide(card: key, back: true)])
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, keyboardCard != nil { keyboardFocus = true }
            }
    }

    private func leaveReview() {
        if assisting == nil || !isPresented() { session.leave(visit: visit) }
    }

    private func reviewPage(_ presented: SeerReviewSession.Page, chosen: SeerChoice?) -> some View {
        VStack(spacing: 14) {
            switch pending?.page ?? presented {
            case .loading, .reconciling:
                SeerStateScroll { ProgressView("Loading review") }
            case .preparing, .saving:
                SeerStateScroll {
                    ProgressView("Saving answer")
                        .accessibilityIdentifier("seer-review-saving")
                }
            case .checking:
                SeerStateScroll {
                    ProgressView("Checking result")
                        .accessibilityIdentifier("seer-review-checking")
                }
            case let .unknown(submission, receipt):
                unknownResult(for: submission, receipt: receipt, from: presented)
            case let .receiptLimit(receipt):
                receiptLimit(receipt, from: presented)
            case .missing:
                unavailable("Card unavailable", message: "This card is not in the library.", id: "seer-card-missing")
            case let .unavailable(reason):
                unavailable("Review unavailable", message: reason, id: "seer-review-unavailable")
            case .empty:
                empty
            case let .card(face, revealed, presentation):
                card(face, revealed: revealed, from: presented, chosen: chosen, presentation: presentation)
                    .disabled(pending != nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: presented == .empty && session.done > 0)
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.38, dampingFraction: 0.86), value: flips)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-review")
        .disabled(assisting != nil)
        .sheet(item: $assisting, onDismiss: { session.uncoverAssistant(visit: visit) }) { selection in
            SeerAssistantSheet(store: store, selection: selection,
                               isPresented: { isPresented() && assisting?.id == selection.id },
                               openSettings: {
                                   session.leave(visit: visit)
                                   openAssistantSettings()
                               })
        }
        .sensoryFeedback(.selection, trigger: selections)
        .sensoryFeedback(.success, trigger: session.remaining == 0 && session.done > 0) { _, complete in complete }
        .sensoryFeedback(.error, trigger: session.message) { _, new in new != nil }
    }

    @ViewBuilder private func card(_ face: SeerReviewFace, revealed: Bool, from presented: SeerReviewSession.Page,
                                   chosen: SeerChoice?, presentation: Int) -> some View {
        let answer = pending
        let completed = answer?.done ?? session.done
        let problem = answer == nil ? session.message : nil
        let cardHeader = HStack(spacing: 12) {
            header
            if answer != nil {
                SeerAnswerProgress(saving: busy != nil)
            } else {
                Button {
                    assist(chosen, from: presented)
                } label: {
                    Label("Card assistant", systemImage: "text.bubble")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityShowsLargeContentViewer { Text("Card assistant") }
                .accessibilityIdentifier("seer-review-assistant")
            }
        }
        let canSwipe = revealed && answer == nil && assisting == nil && scenePhase == .active && session.canGrade
        let swipe = answer?.swipe ?? (canSwipe ? cardSwipe : .idle)
        let released = answer?.swipe.grade != nil
        let touch = cardTouch(from: presented, presentation: presentation, canSwipe: canSwipe)
        let keepAnswerVisible = reduceMotion || typeSize.isAccessibilitySize
        let hints = SeerSwipeHints(swipe: released && keepAnswerVisible ? .idle : swipe, released: released)
            .sensoryFeedback(.selection, trigger: swipe.reachedThreshold) { _, reached in reached }
        let actions = controls(for: face, revealed: revealed, from: presented, preview: swipe.grade)
            .id(presentation)
        if typeSize.isAccessibilitySize {
            // Nothing is pinned over the card: its problem and controls scroll after it.
            let sheetSwipe = released || reduceMotion ? SeerReviewSwipe.idle : swipe
            VStack(spacing: 14) {
                cardHeader
                    .padding(.horizontal, 20)
                let reading = ReadingFocus.card(face.key, revealed: revealed)
                SeerCardScroll(places: cardPlaces, side: SeerCardSide(card: face.key, back: revealed), problem: problem) {
                    SeerCardSheet(card: face, revealed: revealed) {
                        noteText($0, of: face, revealed: revealed, from: presented)
                    }
                    .offset(x: sheetSwipe.offset.width)
                    .animation(sheetSwipe.lift == 0 && !reduceMotion ? .smooth(duration: 0.26) : nil, value: sheetSwipe)
                    .simultaneousGesture(touch)
                    if let problem { problemBar(problem).id(problem) }
                    actions
                        .seerReadingSection("controls", order: 3)
                }
                .overlay { hints.padding(.horizontal, 20) }
                .id(reading)
                .transition(.opacity)
                .animation(.easeOut(duration: 0.16), value: completed)
            }
            .padding(.top, 8)
            .padding(.bottom, 12)
        } else {
            VStack(spacing: 14) {
                cardHeader
                ZStack {
                    SeerReviewCard(card: face, revealed: revealed, places: cardPlaces) {
                        noteText($0, of: face, revealed: revealed, from: presented)
                    }
                    .modifier(SeerPaperMotion(swipe: swipe, released: released))
                    .simultaneousGesture(touch)
                    .id(face.key)
                    .id(completed)
                    .zIndex(-Double(completed))
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .scale(scale: 0.974, anchor: .bottom).combined(with: .opacity),
                        removal: .opacity))
                }
                .animation(.easeOut(duration: reduceMotion ? 0.16 : 0.24), value: completed)
                .background {
                    let palette = papers[face.key.stackKey]
                    SeerPileEdges(count: 2, paper: palette.backing(scheme), ink: palette.ink(scheme))
                }
                .overlay { hints }
                .padding(.bottom, 10)
                if let problem { problemBar(problem) }
                actions
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
    }

    private func cardTouch(from presented: SeerReviewSession.Page, presentation: Int, canSwipe: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($draggingCard) { _, active, _ in active = true }
            .onChanged { drag in
                cardSwipe = canSwipe && drag.startLocation.x >= 28 ? cardSwipe.moved(drag.translation, on: presentation) : .cancelled
            }
            .exclusively(before: TapGesture())
            .onEnded { result in
                defer { cardSwipe = .idle }
                switch result {
                case let .first(drag):
                    guard canSwipe, let choice = cardSwipe.gradeOnRelease(drag.translation, on: presentation) else { return }
                    grade(choice, from: presented, swipe: cardSwipe)
                case .second:
                    flip(from: presented)
                }
            }
    }

    private func noteText(_ note: SeerNote, of face: SeerReviewFace, revealed: Bool, from presented: SeerReviewSession.Page) -> some View {
        let done = pending?.done ?? session.done
        let remaining = pending?.remaining ?? session.remaining
        return SeerNoteText(note: note, font: .title2.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(note.plainText)
            .accessibilityValue("\(revealed ? "Answer" : "Question"), \(face.origin), card \(done + 1) of \(done + remaining)")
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

    @ViewBuilder private var header: some View {
        let remaining = pending?.remaining ?? session.remaining
        if let progress = pending?.progress ?? session.progress {
            ProgressView(value: progress) {
                Text("\(remaining) to go")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color(uiColor: .label))
                    .frame(minHeight: 44, alignment: .leading)
            }
            .progressViewStyle(.linear)
            .tint(.primary)
            .accessibilityLabel(pending?.tally ?? session.tally)
            .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
            .accessibilityIdentifier("seer-tally")
        }
    }

    @ViewBuilder private func controls(for face: SeerReviewFace, revealed: Bool, from presented: SeerReviewSession.Page, preview: SeerGrade?) -> some View {
        if revealed, !face.key.isFormAddressable {
            Text(face.key.stack.isFormAddressable
                 ? "Seer can’t grade this card because its ID starts with a digit."
                 : "Seer can’t grade this card because its stack ID “\(face.key.stack.rawValue)” doesn’t start with a lowercase letter.")
                .font(.subheadline)
                .foregroundStyle(Color(uiColor: .label))
                .accessibilityIdentifier("seer-grade-unavailable")
        } else if revealed, let hold = session.libraryHold {
            VStack(spacing: 12) {
                SeerGradeRow { grade($0, from: presented, slideTicked: $1) }
                    .disabled(!session.canGrade)
                libraryHold(hold, card: face.key)
            }
        } else if revealed {
            SeerGradeRow(selected: pending?.grade, cardPreview: preview) { grade($0, from: presented, slideTicked: $1) }
                .disabled(!session.canGrade)
        } else {
            Button("Show answer") { flip(from: presented) }
                .buttonStyle(SeerCapsuleStyle(prominent: true))
                .accessibilityIdentifier("seer-show-answer")
        }
    }

    /// A library change that can move the head, or Seer's own update of the review order, holds grades until its outcome is
    /// known. Says so, and offers to read the unconfirmed change's or update's receipt.
    private func libraryHold(_ hold: SeerGradeHold, card: CardKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(hold.reason)
                .font(.subheadline)
                .foregroundStyle(Color(uiColor: .label))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("seer-grade-library-hold")
            if hold == .unconfirmed || hold == .retirementUnconfirmed {
                Button("Check result") { _ = store.checkMutation() }
                    .buttonStyle(SeerSecondaryButtonStyle())
                    .accessibilityIdentifier("seer-grade-check-library")
            } else if hold == .predictionsUnconfirmed {
                Button("Check result") { store.checkPredictions() }
                    .buttonStyle(SeerSecondaryButtonStyle())
                    .accessibilityIdentifier("seer-grade-check-predictions")
            } else if hold == .assistantEdit {
                Button("Check edit") { Task { await store.checkAssistantEdit(of: card) } }
                    .buttonStyle(SeerSecondaryButtonStyle())
                    .accessibilityIdentifier("seer-grade-check-edit")
            }
        }
    }

    private func problemBar(_ message: String, focus target: ReadingFocus = .problem) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color(uiColor: .label))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityFocused($focus, equals: target)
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

    private func reviewKey(_ press: KeyPress, from presented: SeerReviewSession.Page, chosen: SeerChoice?) -> KeyPress.Result {
        guard assisting == nil, isPresented(), press.modifiers.isEmpty,
              case let .card(_, revealed, _) = presented else { return .ignored }
        if press.key == "i" {
            if press.phase == .down { assist(chosen, from: presented) }
            return .handled
        }
        return dispatchSeerReviewKey(press.key, phase: press.phase, revealed: revealed,
                                     flip: { flip(from: presented) }, grade: { grade($0, from: presented) })
    }

    /// A disposition such as an answer left unconfirmed stays on the page that replaces the card, until dismissed.
    @ViewBuilder private var notice: some View {
        if let message = session.message { problemBar(message, focus: .notice) }
    }

    private func unavailable(_ title: String, message: String, id: String) -> some View {
        SeerStateScroll {
            notice
            SeerStateHeading(title: title, id: id)
                .accessibilityFocused($focus, equals: .problem)
            SeerStateDescription(text: message, id: "seer-read-problem")
            SeerStateButton(title: "Refresh", action: session.refresh)
                .accessibilityIdentifier("seer-review-retry")
        }
    }

    private func unknownResult(for submission: SeerReviewSession.Submission, receipt: SeerReceipt?,
                               from presented: SeerReviewSession.Page) -> some View {
        let message = !session.canLeaveUnconfirmed
            ? session.message ?? receipt?.outcome ?? "This answer may already be saved. Check its result before grading again."
            : session.shipLostCheck ? SeerReviewSession.checkLost
            : session.shipGainedCheck ? SeerReviewSession.checkGained
            : "The card changed. Your original answer may still be recorded."
        return SeerStateScroll {
            SeerStateHeading(title: "Answer not confirmed", id: "seer-review-unknown")
                .accessibilityFocused($focus, equals: .problem)
            Text(submission.face.item.content.title)
                .font(.headline)
                .foregroundStyle(Color(uiColor: .label))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("seer-unconfirmed-card")
            SeerStateDescription(text: message, id: "seer-review-problem")
            if receipt?.isExpired == true {
                SeerStateButton(title: "Review current queue") { session.reviewAfterExpiry(from: presented, visit: visit) }
                    .accessibilityIdentifier("seer-current-queue")
            } else {
                SeerStateButton(title: "Check result") { session.checkResult(from: presented, visit: visit) }
                    .accessibilityIdentifier("seer-check-result")
                if session.canLeaveUnconfirmed {
                    SeerStateButton(title: "Leave unconfirmed") { session.leaveUnconfirmed(from: presented, visit: visit) }
                        .accessibilityIdentifier("seer-leave-unconfirmed")
                } else if submission.envelope.canReplay(after: receipt), case let .answer(_, grade, _) = submission.envelope.action {
                    if session.canResend {
                        SeerStateButton(title: "Resend \(grade.title)") { session.resendMissingGrade(from: presented, visit: visit) }
                            .accessibilityIdentifier("seer-resend-original")
                    } else {
                        SeerStateButton(title: "Reconnect") { session.reconnect(from: presented, visit: visit) }
                            .accessibilityIdentifier("seer-reconnect")
                    }
                }
            }
        }
    }

    /// Both actions belong to this page in this visit: Review current queue withdraws the Settings
    /// page this page asked for in the same turn, before the queue is read again.
    private func receiptLimit(_ receipt: SeerReceipt, from presented: SeerReviewSession.Page) -> some View {
        SeerStateScroll {
            SeerStateHeading(title: "Answer not saved", id: "seer-receipt-limit")
                .accessibilityFocused($focus, equals: .problem)
            SeerStateDescription(text: receipt.outcome, id: "seer-review-problem")
            SeerStateButton(title: "Open Settings") { settings.open(from: presented, visit: visit) }
                .accessibilityIdentifier("seer-open-settings")
            SeerStateButton(title: "Review current queue") {
                settings.withdraw(from: presented, visit: visit)
                session.reviewCurrentQueue(from: presented, visit: visit)
            }
            .accessibilityIdentifier("seer-current-queue")
        }
    }

    private var empty: some View {
        let title = session.done > 0 ? "Session complete" : "Nothing to review"
        return SeerStateScroll {
            notice
            SeerStateHeading(title: title, id: "seer-review-empty")
                .accessibilityFocused($focus, equals: .empty)
            SeerStateDescription(text: session.emptyReadFailed ? "Could not refresh. Checking again shortly." :
                (session.done > 0 ? session.completion : "Cards you miss return here on their own."), id: "seer-review-empty-description")
            SeerStateButton(title: "Open library", action: openLibrary)
                .accessibilityIdentifier("seer-open-library")
        }
    }

    private func assist(_ chosen: SeerChoice?, from presented: SeerReviewSession.Page) {
        guard assisting == nil, isPresented(), let chosen,
              let selection = SeerAssistantVisit(chosen: chosen, review: presented, visit: visit),
              session.coverForAssistant(from: presented, visit: visit) else { return }
        assisting = selection
    }

    private func flip(from presented: SeerReviewSession.Page) {
        guard assisting == nil, isPresented(), case let .card(_, before, _) = session.page else { return }
        session.flip(from: presented, visit: visit)
        if case let .card(_, after, _) = session.page, after != before { flips += 1 }
    }

    private func grade(_ grade: SeerGrade, from presented: SeerReviewSession.Page,
                       swipe: SeerReviewSwipe = .idle, slideTicked: Bool = false) {
        guard assisting == nil, isPresented() else { return }
        guard session.grade(grade, from: presented, visit: visit) != nil else { return }
        submitted = SubmittedAnswer(page: presented, grade: grade, swipe: swipe, done: session.done, remaining: session.remaining,
                                    tally: session.tally, progress: session.progress)
        if !swipe.reachedThreshold && !slideTicked { selections += 1 }
    }
}

private struct SeerAnswerProgress: View {
    let saving: Bool
    @State private var visible = false

    var body: some View {
        Color.clear
            .frame(width: 44, height: 44)
            .overlay {
                if visible {
                    ProgressView()
                        .accessibilityLabel(saving ? "Saving answer" : "Loading review")
                        .accessibilityIdentifier(saving ? "seer-review-saving" : "seer-review-loading")
                }
            }
            .task {
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                visible = true
            }
    }
}

/// Four grades in the order shown by the web review form.
struct SeerGradeRow: View {
    var selected: SeerGrade? = nil
    var cardPreview: SeerGrade? = nil
    let grade: (_ choice: SeerGrade, _ slideTicked: Bool) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var scenePhase
    @Namespace private var row
    @State private var frames: [SeerGrade: CGRect] = [:]
    @GestureState private var preview: SlidePreview?
    @State private var slideTicks = 0
    private let spacing: CGFloat = 10

    private struct SlidePreview: Equatable {
        let target: SeerGrade?
    }

    var body: some View {
        let needsGrid = typeSize.isAccessibilitySize && verticalSize != .compact
        let layout = needsGrid
            ? AnyLayout(GridLayout(horizontalSpacing: spacing, verticalSpacing: spacing))
            : AnyLayout(HStackLayout(spacing: spacing))
        layout {
            if needsGrid {
                GridRow { button(.again); button(.hard) }
                GridRow { button(.good); button(.easy) }
            } else {
                ForEach(SeerGrade.allCases, id: \.self) { value in
                    button(value)
                        .onGeometryChange(for: CGRect.self) { [row] in $0.frame(in: .named(row)) } action: { frames[value] = $0 }
                }
            }
        }
        .coordinateSpace(.named(row))
        .contentShape(Rectangle())
        .highPriorityGesture(slide, including: typeSize.isAccessibilitySize ? .subviews : (canSlide ? .gesture : .none))
        .onChange(of: preview) { old, new in
            if new == nil { slideTicks = 0 }
            else if old?.target != nil && new?.target != nil { slideTicks += 1 }
        }
        .sensoryFeedback(.selection, trigger: slideTicks) { _, ticks in ticks > 0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Grade")
    }

    private var canSlide: Bool { enabled && selected == nil && scenePhase == .active }

    private var slide: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(row))
            .updating($preview) { drag, state, _ in state = SlidePreview(target: target(for: drag)) }
            .onEnded { drag in
                if let target = target(for: drag) { grade(target, slideTicks > 0) }
            }
    }

    private func target(for drag: DragGesture.Value) -> SeerGrade? {
        guard canSlide, frames.values.contains(where: { $0.contains(drag.startLocation) }) else { return nil }
        let bounds = frames.values.reduce(CGRect.null) { $0.union($1) }
        guard bounds.contains(drag.location) else { return nil }
        return frames.first { $0.value.insetBy(dx: -spacing / 2, dy: 0).contains(drag.location) }?.key
    }

    private func button(_ value: SeerGrade) -> some View {
        let highlighted = (selected ?? cardPreview ?? preview?.target) == value
        return Button(value.title) { grade(value, false) }
            .buttonStyle(SeerCapsuleStyle(prominent: highlighted, tone: tone(value), dimWhenDisabled: selected != value))
            .accessibilityAddTraits(highlighted ? .isSelected : [])
            .accessibilityHint("Grades this card.")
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
    let places: SeerReadingPlaces
    @ViewBuilder let note: (SeerNote) -> Note
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let face = SeerCardFace(card: card, back: revealed, places: places, note: note)
        Group {
            if reduceMotion {
                face.id(revealed).transition(.opacity)
            } else {
                SeerCardFlip(face: face, angle: revealed ? 180 : 0)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .contain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

private struct SeerPaperScrollEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.scrollEdgeEffectHidden()
        } else {
            content
        }
    }
}

private struct SeerCardFace<Note: View>: View {
    let card: SeerReviewFace
    var back: Bool
    let places: SeerReadingPlaces
    @ViewBuilder let note: (SeerNote) -> Note
    @Environment(\.colorScheme) private var scheme
    @Environment(\.seerPapers) private var papers

    func showing(back: Bool) -> SeerCardFace {
        var face = self
        face.back = back
        return face
    }

    var body: some View {
        let palette = papers[card.key.stackKey]
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SeerCardSections(card: card, back: back, note: note)
                }
                .modifier(SeerKeepsReadingPlace(places, page: SeerCardSide(card: card.key, back: back), reader: reader))
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.visible)
            .modifier(SeerPaperScrollEdge())
            .scrollIndicatorsFlash(onAppear: true)
            // Each side scrolls on its own and keeps its own place; the flip swaps them edge-on.
            .id(back)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(20)
        .foregroundStyle(palette.ink(scheme))
        .tint(palette.ink(scheme))
        .background(palette.paper(scheme), in: RoundedRectangle(cornerRadius: 20))
    }
}

/// The prompt or answer leads both the visual and the spoken reading order.
private struct SeerCardSections<Note: View>: View {
    let card: SeerReviewFace
    let back: Bool
    @ViewBuilder let note: (SeerNote) -> Note

    var body: some View {
        let question = SeerNote(card.item.content.front)
        note(back ? SeerNote(card.item.content.back) : question)
            .seerReadingSection("note")
        if back {
            Rectangle()
                .fill(.primary.opacity(0.18))
                .frame(height: 1)
                .accessibilityHidden(true)
            Text(question.markdown)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(question.plainText)
                .accessibilityIdentifier("seer-card-question")
                .seerReadingSection("question", order: 1)
        }
        Text(card.origin)
            .font(.footnote.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("seer-card-origin")
            .seerReadingSection("origin", order: 2)
    }
}

/// The card and its sections share one scrolling column with the grades at accessibility sizes.
private struct SeerCardSheet<Note: View>: View {
    let card: SeerReviewFace
    let revealed: Bool
    @ViewBuilder let note: (SeerNote) -> Note
    @Environment(\.colorScheme) private var scheme
    @Environment(\.seerPapers) private var papers

    var body: some View {
        let palette = papers[card.key.stackKey]
        RoundedRectangle(cornerRadius: 20)
            .fill(palette.paper(scheme))
            .background {
                SeerPileEdges(count: 2, paper: palette.backing(scheme), ink: palette.ink(scheme))
            }
            .contentShape(RoundedRectangle(cornerRadius: 20))
            .accessibilityHidden(true)
            .layoutValue(key: SeerCardPageRole.self, value: .paper)
        Group {
            SeerCardSections(card: card, back: revealed, note: note)
        }
        .foregroundStyle(palette.ink(scheme))
        .tint(palette.ink(scheme))
        .contentShape(Rectangle())
        .layoutValue(key: SeerCardPageRole.self, value: .section)
    }
}

/// One side of a card, the page whose reading place the screen keeps.
private struct SeerCardSide: Hashable {
    let card: CardKey
    let back: Bool
}

/// The card page at accessibility sizes: the card, then any problem and the controls, in one
/// scrolling column that stops short of the home indicator.
private struct SeerCardScroll<Content: View>: View {
    let places: SeerReadingPlaces
    let side: SeerCardSide
    /// A problem the reader has to see, by its view's id. The page scrolls to it ahead of the saved
    /// place when it appears and whenever the page is laid out anew, also when the page mounts with
    /// it: a refusal replaces the busy page.
    let problem: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                SeerCardPageLayout(viewport: nil) {
                    Group(content: content).modifier(SeerOffTheWindowWhenHidden())
                }
                .padding(.horizontal, 20)
                .modifier(SeerKeepsReadingPlace(places, page: side, lead: problem, reader: reader))
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
        }
    }
}

/// Where a subview of `SeerCardPageLayout` goes: a block on the page, the paper behind the sections,
/// or a section on that paper.
struct SeerCardPageRole: LayoutValueKey {
    enum Value { case block, paper, section }
    static let defaultValue = Value.block
}

/// Stacks a scrolling page of blocks and sections: blocks such as a stack's header, the sections
/// inset on one sheet of paper (a card's text, or a stack's cards), then the blocks after them.
///
/// The library supplies a viewport to keep whole rows visible. Review keeps its controls a fixed
/// distance from the paper. With a viewport, room opens between elements unless that would
/// leave more than half the screen blank: the first screen ends above an element it would cut, and
/// once the page reaches its end, its top edge falls just above the element after the one it would
/// cut. Room inside the paper is blank paper; room after it is page, before the blocks that follow
/// the paper or, when none does, at the page's end. An element scrolled wholly out of the page moves
/// just past the window's edge (`SeerOffTheWindowWhenHidden`).
struct SeerCardPageLayout: Layout {
    let viewport: CGFloat?
    private let spacing: CGFloat = 14
    private let inset: CGFloat = 20
    private let sectionSpacing: CGFloat = 16
    private let margin: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: frames(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews).frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        var frames = Array(repeating: CGRect.zero, count: subviews.count)
        let items = subviews.indices.filter { subviews[$0][SeerCardPageRole.self] != .paper }
        guard !items.isEmpty else { return (frames, 0) }
        let inCard = items.map { subviews[$0][SeerCardPageRole.self] == .section }
        let widths = inCard.map { $0 ? max(0, width - 2 * inset) : width }
        let heights = items.indices.map { subviews[items[$0]].sizeThatFits(ProposedViewSize(width: widths[$0], height: nil)).height }
        let gaps = items.indices.map { k -> CGFloat in
            guard k > 0 else { return inCard[k] ? inset : 0 }
            switch (inCard[k - 1], inCard[k]) {
            case (true, true): return sectionSpacing
            case (false, false): return spacing
            case (false, true): return inset + spacing
            case (true, false): return inset + 2 * margin
            }
        }
        var room = Array(repeating: CGFloat(0), count: items.count)
        // Room after the last element, when no block follows the paper.
        var tail: CGFloat = 0
        func tops() -> [CGFloat] {
            var y: CGFloat = 0
            return items.indices.map { k in
                y += gaps[k] + room[k]
                defer { y += heights[k] }
                return y
            }
        }
        // The page ends a margin below its last element, so no action meets the bottom edge.
        func end(_ tops: [CGFloat]) -> CGFloat {
            tops[items.count - 1] + heights[items.count - 1] + (inCard[items.count - 1] ? inset : 0) + margin + tail
        }
        for _ in 0..<6 {
            guard let viewport else { break }
            let top = tops()
            let bottom = items.indices.map { top[$0] + heights[$0] }
            func cut(at edge: CGFloat) -> Int? { items.indices.first { top[$0] < edge && bottom[$0] > edge } }
            if let k = cut(at: viewport), k > 0, top[k] >= viewport / 2 {
                room[k] += viewport + 1 - top[k]
                continue
            }
            // Room after the cut element moves the end, and with it the top edge, past that element: before
            // the blocks after the paper when the cut element is on it, otherwise at the page's end.
            let edge = end(top) - viewport
            guard edge > 0, let j = cut(at: edge), j + 1 < items.count else { break }
            let after = inCard[j] ? items.indices.first(where: { $0 > j && !inCard[$0] }) : nil
            let target = j + 1 < (after ?? items.count) ? top[j + 1] - min(margin, top[j + 1] - bottom[j]) : bottom[j] + 1
            guard target - edge <= viewport / 2 else { break }
            if let after { room[after] += target - edge } else { tail += target - edge }
        }
        let top = tops()
        for k in items.indices {
            frames[items[k]] = CGRect(x: inCard[k] ? inset : 0, y: top[k], width: widths[k], height: heights[k])
        }
        if let first = inCard.firstIndex(of: true), let last = inCard.lastIndex(of: true) {
            let paper = CGRect(x: 0, y: top[first] - inset, width: width, height: top[last] + heights[last] + inset - (top[first] - inset))
            for i in subviews.indices where subviews[i][SeerCardPageRole.self] == .paper { frames[i] = paper }
        }
        return (frames, end(top))
    }
}

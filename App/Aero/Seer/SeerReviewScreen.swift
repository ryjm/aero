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
    @State private var tapReveals = 0
    @State private var codeFrames: [CGRect] = []
    @State private var schedule: (request: ScheduleRequest, status: SeerRwkvStatus)?
    @GestureState private var draggingCard = false
    @State private var cardSwipe = SeerReviewSwipe.idle
    @State private var cardPlaces = SeerReadingPlaces()
    @FocusState private var keyboardFocus: Bool
    @AccessibilityFocusState(for: .voiceOver) private var focus: ReadingFocus?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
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

    private enum ScheduleRequest: Equatable {
        case answer(presentation: Int, predicting: Bool)
        case empty(predicting: Bool)
    }

    private var scheduleRequest: ScheduleRequest? {
        switch pending?.page ?? session.page {
        case let .card(_, true, presentation): .answer(presentation: presentation, predicting: store.predictionOutstanding)
        case .empty where session.done == 0: .empty(predicting: store.predictionOutstanding)
        default: nil
        }
    }

    private var rwkv: SeerRwkvStatus? {
        schedule?.request == scheduleRequest ? schedule?.status : nil
    }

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
            .onPreferenceChange(SeerCodeFrames.self) { codeFrames = $0 }
            .task(id: scheduleRequest) { [request = scheduleRequest] in
                schedule = nil
                guard let request, let status = try? await store.client.rwkv(),
                      !Task.isCancelled, request == scheduleRequest else { return }
                schedule = (request, status)
            }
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
        let complete = presented == .empty && session.done > 0
        return ZStack {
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
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -8)))
            case let .card(face, revealed, presentation):
                card(face, revealed: revealed, from: presented, chosen: chosen, presentation: presentation)
                    .disabled(pending != nil)
                    .transition(reduceMotion ? .identity : .asymmetric(
                        insertion: .identity, removal: .opacity.combined(with: .offset(y: 8))))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion || !complete ? nil : .easeOut(duration: 0.24), value: complete)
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
        let side = SeerCardSide(card: face.key, back: revealed)
        let sections = SeerCardSections(card: face, revealed: revealed, tapReveals: tapReveals) { note, answer in
            noteText(note, of: face, answer: answer, revealed: revealed, from: presented)
        }
        if typeSize.isAccessibilitySize {
            let sheetSwipe = released || reduceMotion ? SeerReviewSwipe.idle : swipe
            VStack(spacing: 14) {
                cardHeader
                    .padding(.horizontal, 20)
                ZStack {
                    SeerCardScroll(places: cardPlaces, side: side, problem: problem) {
                        if let problem {
                            problemBar(problem).id(problem)
                        }
                        SeerReviewPaper()
                            .background { SeerPileEdges(count: 2, key: face.key.stackKey) }
                            .contentShape(RoundedRectangle(cornerRadius: SeerRadius.card))
                            .accessibilityHidden(true)
                            .layoutValue(key: SeerCardPageRole.self, value: .paper)
                            .offset(x: sheetSwipe.offset.width)
                            .simultaneousGesture(touch)
                        sections
                            .layoutValue(key: SeerCardPageRole.self, value: .section)
                            .offset(x: sheetSwipe.offset.width)
                            .simultaneousGesture(touch)
                        actions
                            .seerReadingSection("controls", order: 3)
                    }
                    .animation(sheetSwipe.lift == 0 && !reduceMotion ? .smooth(duration: 0.26) : nil, value: sheetSwipe)
                    .id(face.key)
                    .id(completed)
                    .transition(.opacity)
                }
                .animation(.easeOut(duration: 0.16), value: completed)
                .overlay { hints.padding(.horizontal, 20) }
            }
            .padding(.top, 8)
            .padding(.bottom, 12)
        } else {
            VStack(spacing: 14) {
                cardHeader
                ZStack {
                    SeerReviewCard(places: cardPlaces, side: side) { sections }
                        .modifier(SeerPaperMotion(swipe: swipe, released: released))
                        .simultaneousGesture(touch)
                        .id(face.key)
                        .id(completed)
                        .zIndex(-Double(completed))
                        .transition(.opacity)
                }
                .animation(.easeOut(duration: 0.16), value: completed)
                .background(SeerInk.card, in: RoundedRectangle(cornerRadius: SeerRadius.card))
                .background { SeerPileEdges(count: 2, key: face.key.stackKey) }
                .overlay { hints }
                .overlay(alignment: .bottom) {
                    if let problem { cardProblem(problem) }
                }
                .padding(.bottom, 10)
                actions
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
    }

    private func cardProblem(_ message: String) -> some View {
        ViewThatFits(in: .vertical) {
            problemBar(message)
            ScrollView { problemBar(message) }
        }
    }

    private func cardTouch(from presented: SeerReviewSession.Page, presentation: Int, canSwipe: Bool) -> some Gesture {
        DragGesture(minimumDistance: typeSize.isAccessibilitySize ? 24 : 12, coordinateSpace: .global)
            .updating($draggingCard) { _, active, _ in active = true }
            .onChanged { drag in
                let scrollingCode = cardSwipe == .idle && codeFrames.contains { $0.contains(drag.startLocation) }
                cardSwipe = canSwipe && !scrollingCode && drag.startLocation.x >= 28
                    ? cardSwipe.moved(drag.translation, on: presentation) : .cancelled
            }
            .exclusively(before: TapGesture())
            .onEnded { result in
                defer { cardSwipe = .idle }
                switch result {
                case let .first(drag):
                    guard canSwipe, let choice = cardSwipe.gradeOnRelease(drag.translation, on: presentation) else { return }
                    grade(choice, from: presented, swipe: cardSwipe)
                case .second:
                    flip(from: presented, tapped: true)
                }
            }
    }

    @ViewBuilder private func noteText(_ note: SeerNote, of face: SeerReviewFace, answer: Bool, revealed: Bool,
                                       from presented: SeerReviewSession.Page) -> some View {
        let done = pending?.done ?? session.done
        let remaining = pending?.remaining ?? session.remaining
        let text = SeerNoteText(note: note, font: answer ? SeerType.answer : SeerType.prompt)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(note.plainText)
        if revealed && !answer {
            text.accessibilityIdentifier("seer-card-question")
        } else {
            text
                .accessibilityValue("\(answer ? "Answer" : "Question"), \(face.origin), card \(done + 1) of \(done + remaining)")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(answer ? "Double tap to hide the answer." : "Double tap to show the answer.")
                .accessibilityIdentifier(answer ? "seer-card-back" : "seer-card-front")
                .accessibilityFocused($focus, equals: .card(face.key, revealed: answer))
                .accessibilityAction { flip(from: presented) }
                .accessibilityActions {
                    if answer, session.canGrade {
                        ForEach(SeerGrade.allCases, id: \.self) { value in
                            Button(value.title) { grade(value, from: presented) }
                        }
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
                    .foregroundStyle(SeerInk.ink)
                    .frame(minHeight: 44, alignment: .leading)
            }
            .progressViewStyle(.linear)
            .tint(SeerInk.accent)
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
                .foregroundStyle(SeerInk.ink)
                .accessibilityIdentifier("seer-grade-unavailable")
        } else {
            let keys = SeerGradeRow(learn: face.item.learn, rwkv: rwkv, selected: pending?.grade, cardPreview: preview) {
                grade($0, from: presented, slideTicked: $1)
            }
            .disabled(!session.canGrade)
            if revealed {
                VStack(spacing: 12) {
                    keys
                    if let hold = session.libraryHold { libraryHold(hold, card: face.key) }
                }
            } else {
                ZStack(alignment: .top) {
                    if !typeSize.isAccessibilitySize { keys.hidden().accessibilityHidden(true) }
                    Button {
                        flip(from: presented, tapped: true)
                    } label: {
                        SeerReviewKeyLabel(title: "Show answer", centersTitle: true)
                    }
                    .buttonStyle(SeerButtonStyle(.primary))
                    .accessibilityLabel("Show answer")
                    .accessibilityIdentifier("seer-show-answer")
                }
            }
        }
    }

    private func libraryHold(_ hold: SeerGradeHold, card: CardKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(hold.reason)
                .font(.subheadline)
                .foregroundStyle(SeerInk.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("seer-grade-library-hold")
            if hold == .unconfirmed || hold == .retirementUnconfirmed {
                Button("Check result") { _ = store.checkMutation() }
                    .buttonStyle(SeerButtonStyle(.quiet))
                    .accessibilityIdentifier("seer-grade-check-library")
            } else if hold == .predictionsUnconfirmed {
                Button("Check result") { store.checkPredictions() }
                    .buttonStyle(SeerButtonStyle(.quiet))
                    .accessibilityIdentifier("seer-grade-check-predictions")
            } else if hold == .assistantEdit {
                Button("Check edit") { Task { await store.checkAssistantEdit(of: card) } }
                    .buttonStyle(SeerButtonStyle(.quiet))
                    .accessibilityIdentifier("seer-grade-check-edit")
            }
        }
    }

    private func problemBar(_ message: String, focus target: ReadingFocus = .problem) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        let inline = typeSize.isAccessibilitySize && target == .problem
        let content = layout {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(SeerInk.ink)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityFocused($focus, equals: target)
            if inline {
                Button(action: session.dismissMessage) {
                    Text("Dismiss")
                        .font(.body.weight(.medium))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            } else {
                Button("Dismiss", action: session.dismissMessage)
                    .buttonStyle(SeerButtonStyle(.quiet))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        return Group {
            if inline { content } else { content.padding(14).seerPanel() }
        }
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
                .font(SeerType.title)
                .foregroundStyle(SeerInk.ink)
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

    private var emptyDescription: String? {
        if session.emptyReadFailed { return "Could not refresh. Checking again shortly." }
        if session.done > 0 { return session.completion }
        guard rwkv?.usesPredictions == false, let due = store.library.value?.nextReview(after: .now) else { return nil }
        return "Next review \(due.formatted(date: .abbreviated, time: .shortened))"
    }

    private var empty: some View {
        let title = session.done > 0 ? "Session complete" : "All caught up"
        return SeerStateScroll {
            notice
            SeerStateHeading(title: title, id: "seer-review-empty")
                .accessibilityFocused($focus, equals: .empty)
            if let emptyDescription {
                SeerStateDescription(text: emptyDescription, id: "seer-review-empty-description")
                    .monospacedDigit()
            }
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

    private func flip(from presented: SeerReviewSession.Page, tapped: Bool = false) {
        guard assisting == nil, isPresented(), case let .card(_, before, _) = session.page else { return }
        session.flip(from: presented, visit: visit)
        if tapped, !voiceOver, !before, case .card(_, true, _) = session.page { tapReveals += 1 }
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

private struct SeerReviewKeyLabel: View {
    let title: String
    var interval: String? = nil
    var primary = false
    var centersTitle = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let label = Text(title).font(.headline)
        VStack(spacing: 2) {
            label
            if interval != nil || !typeSize.isAccessibilitySize {
                Text(verbatim: interval ?? " ")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(primary ? SeerInk.onAccent.opacity(0.85) : SeerInk.muted)
            }
        }
        .opacity(centersTitle ? 0 : 1)
        .overlay { if centersTitle { label } }
    }
}

struct SeerGradeRow: View {
    let learn: SeerLearn
    let rwkv: SeerRwkvStatus?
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
        let interval = rwkv.flatMap { SeerGradePreview.preview(value, learn, rwkv: $0) }
        return Button {
            grade(value, false)
        } label: {
            SeerReviewKeyLabel(title: value.title, interval: interval?.interval, primary: value == .good)
        }
        .buttonStyle(SeerGradeKeyStyle(grade: value, highlighted: highlighted))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(highlighted ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { grade(value, false) }
        .accessibilityLabel(interval.map { "\(value.title), \($0.spoken)" } ?? value.title)
        .accessibilityHint("Grades this card.")
        .accessibilityIdentifier("seer-grade-\(value.rawValue)")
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

private struct SeerReviewPaper: View {
    var body: some View {
        RoundedRectangle(cornerRadius: SeerRadius.card)
            .fill(SeerInk.card)
            .seerCardLift()
    }
}

private struct SeerReviewCard<Content: View>: View {
    let places: SeerReadingPlaces
    let side: SeerCardSide
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content() }
                    .modifier(SeerKeepsReadingPlace(places, page: side, reader: reader))
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.visible)
            .modifier(SeerPaperScrollEdge())
            .scrollIndicatorsFlash(onAppear: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(24)
        .background { SeerReviewPaper() }
        .contentShape(RoundedRectangle(cornerRadius: SeerRadius.card))
        .accessibilityElement(children: .contain)
    }
}

private struct SeerCardSections<Note: View>: View {
    let card: SeerReviewFace
    let revealed: Bool
    let tapReveals: Int
    @ViewBuilder let note: (SeerNote, Bool) -> Note
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            Text(card.origin)
                .font(.footnote)
                .foregroundStyle(SeerInk.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("seer-card-origin")
                .accessibilitySortPriority(1)
                .seerReadingSection("origin", order: 2)
            note(SeerNote(card.item.content.front), false)
                .accessibilitySortPriority(2)
                .seerReadingSection("question", order: 1)
                .transaction { $0.animation = nil }
            if revealed {
                VStack(alignment: .leading, spacing: 16) {
                    Rectangle()
                        .fill(SeerInk.line)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                    note(SeerNote(card.item.content.back), true)
                        .accessibilitySortPriority(3)
                        .seerReadingSection("note")
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: tapReveals)
        .foregroundStyle(SeerInk.ink)
        .tint(SeerInk.ink)
        .contentShape(Rectangle())
    }
}

private struct SeerCardSide: Hashable {
    let card: CardKey
    let back: Bool
}

private struct SeerCardScroll<Content: View>: View {
    let places: SeerReadingPlaces
    let side: SeerCardSide
    let problem: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { reader in
                ScrollView {
                    SeerCardPageLayout(viewport: viewport.size.height, inset: 24, minimumHeight: viewport.size.height) {
                        Group(content: content).modifier(SeerOffTheWindowWhenHidden())
                    }
                    .padding(.horizontal, 20)
                    .modifier(SeerKeepsReadingPlace(places, page: side, lead: problem, reader: reader))
                }
                .accessibilityIdentifier("seer-review-scroll")
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(onAppear: true)
            }
        }
    }
}

struct SeerCardPageRole: LayoutValueKey {
    enum Value { case block, paper, section }
    static let defaultValue = Value.block
}

struct SeerCardPageLayout: Layout {
    let viewport: CGFloat?
    private let spacing: CGFloat = 14
    var inset: CGFloat = 20
    var minimumHeight: CGFloat = 0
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
        var tail: CGFloat = 0
        func tops() -> [CGFloat] {
            var y: CGFloat = 0
            return items.indices.map { k in
                y += gaps[k] + room[k]
                defer { y += heights[k] }
                return y
            }
        }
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
            let edge = end(top) - viewport
            guard edge > 0, let j = cut(at: edge), j + 1 < items.count else { break }
            let after = inCard[j] ? items.indices.first(where: { $0 > j && !inCard[$0] }) : nil
            let target = j + 1 < (after ?? items.count) ? top[j + 1] - min(margin, top[j + 1] - bottom[j]) : bottom[j] + 1
            guard target - edge <= viewport / 2 else { break }
            if let after { room[after] += target - edge } else { tail += target - edge }
        }
        let extra = minimumHeight > 0 ? max(0, minimumHeight - end(tops())) : 0
        if let last = inCard.lastIndex(of: true), last + 1 < items.count { room[last + 1] += extra }
        let top = tops()
        for k in items.indices {
            frames[items[k]] = CGRect(x: inCard[k] ? inset : 0, y: top[k], width: widths[k], height: heights[k])
        }
        if let first = inCard.firstIndex(of: true), let last = inCard.lastIndex(of: true) {
            let paper = CGRect(x: 0, y: top[first] - inset, width: width, height: top[last] + heights[last] + inset + extra - (top[first] - inset))
            for i in subviews.indices where subviews[i][SeerCardPageRole.self] == .paper { frames[i] = paper }
        }
        return (frames, end(top))
    }
}

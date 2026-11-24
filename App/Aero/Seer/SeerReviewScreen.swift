import AeroKit
import SwiftUI

/// The review page: the ship's head card, flip, and the four grades. Grades go through the browser's `answer` form, so they carry the same authority, revlog entry and shown-at time.
struct SeerReviewScreen: View {
    let store: SeerStore
    let openLibrary: () -> Void
    @State private var session = SeerReviewSession()
    @State private var loadProblem: String?
    @State private var graded: SeerGrade?
    @State private var gradeCount = 0
    @State private var refusedCount = 0
    @State private var flipCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.38, dampingFraction: 0.86)
    }

    var body: some View {
        VStack(spacing: 14) {
            if let loadProblem {
                ContentUnavailableView {
                    Label("Review unavailable", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(loadProblem)
                } actions: {
                    Button("Try again") { Task { await start() } }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("seer-review-retry")
                }
            } else if session.isLoading {
                ProgressView("Loading review")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let head = session.head {
                if typeSize.isAccessibilitySize {
                    ScrollView {
                        VStack(spacing: 14) {
                            header
                            card(head, scrolls: false)
                            if let problem = session.problem { problemBar(problem) }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    controls
                } else {
                    header
                    card(head, scrolls: true)
                    if let problem = session.problem { problemBar(problem) }
                    controls
                }
            } else {
                empty
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(motion, value: session.head)
        .animation(motion, value: session.revealed)
        .animation(motion, value: session.problem)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-review")
        .sensoryFeedback(trigger: gradeCount) { _, _ in feedback(for: graded) }
        .sensoryFeedback(.error, trigger: refusedCount)
        .sensoryFeedback(.impact(weight: .light), trigger: flipCount)
        .task { await start() }
        .task(id: session.needsStamp ? session.head : nil) { await stamp() }
        .task(id: session.isEmpty) { await pollWhileEmpty() }
        .onChange(of: store.library.value?.queue) { _, queue in
            guard let queue, session.sending == nil, session.isEmpty, !queue.isEmpty else { return }
            session.load(queue)
        }
    }

    private var cardTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .offset(y: 24).combined(with: .opacity),
            removal: .offset(x: -420).combined(with: .opacity)
        )
    }

    private func card(_ head: CardKey, scrolls: Bool) -> some View {
        SeerReviewCard(
            key: head, library: store.library.value, revealed: session.revealed, scrolls: scrolls, position: session.done + 1,
            total: session.done + session.remaining, canGrade: session.canGrade, flip: flip, grade: grade
        )
        .id(head)
        .transition(cardTransition)
        .zIndex(1)
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack {
                Text(session.tally)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("seer-tally")
                Spacer(minLength: 0)
            }
            if session.done > 0, let progress = session.progress {
                ProgressView(value: progress)
                    .tint(.primary)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var controls: some View {
        if session.revealed {
            SeerGradeRow(enabled: session.canGrade, grade: grade)
                .overlay(alignment: .topLeading) {
                    // Space grades Good once the answer shows, as on the web; 3 stays on the visible button.
                    Button("Good") { grade(.good) }
                        .keyboardShortcut(.space, modifiers: [])
                        .disabled(!session.canGrade)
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

    private func problemBar(_ problem: SeerReviewSession.Problem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(SeerTone.danger)
                .accessibilityHidden(true)
            switch problem {
            case let .refused(_, message):
                Text(message)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Dismiss") { session.dismissProblem() }
                    .font(.subheadline.weight(.semibold))
            case .unconfirmed:
                Text("Seer could not confirm this answer. It may already be saved; sending it again cannot record it twice.")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Send again") { retry() }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("seer-review-resend")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-review-problem")
    }

    private var empty: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            Image(systemName: session.done > 0 ? "checkmark.seal" : "checkmark.circle")
                .font(.system(size: 48, weight: .regular))
                .accessibilityHidden(true)
            Text(session.done > 0 ? "Session complete" : "Nothing to review")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("seer-review-empty")
            Text(session.done > 0 ? session.completion : "Every card is scheduled. Cards you miss return here on their own.")
                .font(.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open library", action: openLibrary)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("seer-open-library")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func start() async {
        loadProblem = nil
        do {
            let queue = try await store.client.queue()
            guard !Task.isCancelled else { return }
            session.load(queue)
            store.adoptQueue(queue)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            if session.isLoading { loadProblem = SeerStore.describe(error) }
        }
    }

    /// Renders the ship's review page for a head card the ship has not rendered yet, as opening the page in a browser does.
    private func stamp() async {
        guard session.needsStamp, let head = session.head else { return }
        try? await store.client.stampReview()
        guard !Task.isCancelled else { return }
        session.stamp(head)
    }

    /// The empty review page asks the ship for new cards every five seconds (`review-empty`).
    private func pollWhileEmpty() async {
        while session.isEmpty, !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(5))
                let queue = try await store.client.queue()
                guard !Task.isCancelled else { return }
                if !queue.isEmpty {
                    session.load(queue)
                    store.adoptQueue(queue)
                }
            } catch {
                return
            }
        }
    }

    private func flip() {
        session.toggle()
        flipCount += 1
    }

    private func grade(_ grade: SeerGrade) {
        if !session.revealed {
            flip()
            return
        }
        guard let attempt = session.grade(grade, operation: .fresh()) else { return }
        graded = grade
        gradeCount += 1
        Task { await send(attempt) }
    }

    private func retry() {
        guard let attempt = session.retry() else { return }
        Task { await send(attempt) }
    }

    private func send(_ attempt: SeerReviewSession.Attempt) async {
        do {
            let receipt = try await store.client.perform(.answer(attempt.card, attempt.grade), operation: attempt.operation)
            if receipt.isOK {
                let queue = try? await store.client.queue()
                session.answered(attempt, queue: queue)
                if let queue { store.adoptQueue(queue) }
            } else if receipt.isUncertain {
                session.unconfirmed(attempt)
                refusedCount += 1
            } else {
                session.refused(attempt, message: receipt.outcome)
                refusedCount += 1
            }
        } catch is CancellationError {
        } catch SeerWriteError.unconfirmed {
            session.unconfirmed(attempt)
            refusedCount += 1
        } catch {
            session.refused(attempt, message: SeerStore.describe(error))
            refusedCount += 1
        }
    }

    private func feedback(for grade: SeerGrade?) -> SensoryFeedback? {
        switch grade {
        case .again?: .impact(weight: .heavy, intensity: 0.9)
        case .hard?: .impact(weight: .medium, intensity: 0.8)
        case .good?: .impact(weight: .light, intensity: 0.8)
        case .easy?: .success
        case nil: nil
        }
    }
}

/// Four grade buttons in the web's order. Good is the default and carries the space key once the answer shows.
struct SeerGradeRow: View {
    let enabled: Bool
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
            .disabled(!enabled)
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

/// The head card: question on the front, answer and question on the back, flipped in place.
struct SeerReviewCard: View {
    let key: CardKey
    let library: SeerLibrary?
    let revealed: Bool
    let scrolls: Bool
    let position: Int
    let total: Int
    let canGrade: Bool
    let flip: () -> Void
    let grade: (SeerGrade) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let item = library?.item(key) {
                let face = SeerCardFace(item: item, origin: origin, revealed: revealed, scrolls: scrolls, stackName: key.stack.rawValue)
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
                .accessibilityValue("\(revealed ? "Answer" : "Question"), \(item.content.title), card \(position) of \(total)")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(revealed ? "Double tap to show the question." : "Double tap to show the answer.")
                .accessibilityIdentifier(revealed ? "seer-card-back" : "seer-card-front")
                .accessibilityAction { flip() }
                .accessibilityActions {
                    if revealed && canGrade {
                        ForEach(SeerGrade.allCases, id: \.self) { value in
                            Button(value.title) { grade(value) }
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "Card unavailable",
                    systemImage: "rectangle.on.rectangle.slash",
                    description: Text("This review points to a card that is no longer available.")
                )
                .accessibilityIdentifier("seer-card-missing")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: scrolls ? .infinity : nil)
    }

    private var origin: String {
        let title = library?.stack(key.stackKey)?.title ?? key.stack.rawValue
        guard let library, key.owner != library.our else { return title }
        return "\(title) · \(key.owner.name)"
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
                SeerScrollingFace { content(palette) }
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
            heading
            if back {
                Text(question.markdown)
                    .font(.subheadline)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Rectangle()
                    .fill(palette.ink(scheme).opacity(0.18))
                    .frame(height: 1)
                    .accessibilityHidden(true)
                SeerNoteText(note: answer)
            } else {
                SeerNoteText(note: question)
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

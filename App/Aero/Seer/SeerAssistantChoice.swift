import AeroKit

/// The target and read that supplied a control. A form never chooses its target from a later library.
enum SeerAssistantChoice {
    case question(SeerQuestionChoice), source(SeerSourceChoice)

    var chosen: SeerChoice {
        switch self {
        case let .question(choice): choice.chosen
        case let .source(choice): choice.chosen
        }
    }

    var revision: Int {
        switch self {
        case let .question(choice): choice.revision
        case let .source(choice): choice.revision
        }
    }

    var subject: SeerAssistantSubject {
        switch self {
        case let .question(choice): choice.subject
        case let .source(choice): choice.subject
        }
    }

    @MainActor func matches(_ action: SeerAssistantAction, in store: SeerStore) async throws -> Bool {
        switch self {
        case let .question(choice): try await choice.matches(action, in: store)
        case let .source(choice): try await choice.matches(action, in: store)
        }
    }

    @MainActor func isCurrent(for action: SeerAssistantAction, in store: SeerStore) -> Bool {
        guard revision == store.contentRevision, store.assistantChoiceIsCurrent(chosen) else { return false }
        if case let .question(choice) = self { return choice.permitsCurrentSlot(action, in: store) }
        return true
    }
}

extension SeerAction {
    /// Asking a question cannot change a card. An accepted edit starts a separate provider job that can.
    var assistantEditCard: CardKey? {
        switch self {
        case let .assistant(.askCard(card, "edit", _, _, _, _, _)): return card
        case let .assistant(.retryQuestion(question)) where question.mode == "edit":
            guard let owner = Ship(question.owner), let stack = try? StackName(stored: question.stack),
                  let item = try? ItemName(stored: question.card) else { return nil }
            return CardKey(owner: owner, stack: stack, item: item)
        default: return nil
        }
    }

    func isPlainAnswer(to card: CardKey?) -> Bool {
        guard case let .answer(key, _, nil) = self else { return false }
        return key == card
    }
}

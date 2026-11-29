import AeroKit

enum SeerAssistantAction: Equatable, Sendable {
    enum NewSource: Equatable, Sendable {
        case note(String), shipFile(String), localFile(name: String, text: String), webPage(String)
    }

    case askCard(CardKey, mode: String, model: SeerModel, question: String, sources: [String], maxBytes: Int, excerptBytes: Int)
    case retryQuestion(SeerQuestion), deleteQuestion(SeerQuestion)
    case cancelQuestion(SeerQuestion, operator: Ship)
    case addSource(SeerSource.Scope, NewSource, label: String)
    case removeSource(SeerSource), retrySource(SeerSource), refreshSource(SeerSource)
    case renameSource(SeerSource, label: String), shareSource(SeerSource, providers: Set<SeerProvider>)

    var route: String {
        switch self {
        case .askCard: "ask-card"
        case .retryQuestion: "retry-card-question"
        case .deleteQuestion: "delete-card-question"
        case .cancelQuestion: "cancel-work"
        case .addSource: "add-context-source"
        case .removeSource: "remove-context-source"
        case .retrySource: "retry-context-source"
        case .refreshSource: "refresh-context-source"
        case .renameSource: "rename-context-source"
        case .shareSource: "set-context-egress"
        }
    }

    func acceptsSuccess(reason: String, effect: String) -> Bool {
        guard effect == "none" else { return false }
        if reason == "ok" { return true }
        guard reason == "no-change" else { return false }
        switch self { case .shareSource, .cancelQuestion: return true; default: return false }
    }

    func permits(_ our: Ship) -> Bool {
        switch self {
        case let .askCard(card, mode, _, _, _, _, _): return mode == "ask" || (mode == "edit" && card.owner == our)
        case let .cancelQuestion(_, owner): return owner == our
        case let .retryQuestion(question): return question.mode == "ask" || (question.mode == "edit" && question.owner == our.name)
        default: return true
        }
    }

    var isFormAddressable: Bool {
        func term(_ value: String) -> Bool { (try? Term(value)) != nil }
        switch self {
        case let .askCard(card, _, model, _, sources, _, _):
            return card.isFormAddressable && term(model.id) && sources.allSatisfy(term)
        case let .retryQuestion(q), let .deleteQuestion(q), let .cancelQuestion(q, _):
            return term(q.id) && Ship(q.owner) != nil && term(q.stack) && term(q.card)
        case let .addSource(scope, _, _): return scope.isFormAddressable
        case let .removeSource(s), let .retrySource(s), let .refreshSource(s), let .renameSource(s, _), let .shareSource(s, _):
            return term(s.id) && s.scope.isFormAddressable
        }
    }

    var fields: SeerForm {
        var pairs: [(String, String)]
        switch self {
        // Returning the review page would stamp its current head as shown, behind the native sheet.
        case let .askCard(card, mode, model, question, sources, maxBytes, excerptBytes):
            pairs = [("owner", card.owner.name), ("stack", card.stack.rawValue), ("item", card.item.rawValue), ("return", "stack"),
                     ("question", question), ("mode", mode), ("model", model.id), ("max-bytes", String(maxBytes)), ("excerpt-bytes", String(excerptBytes))]
            pairs.append(contentsOf: sources.lazy.map { ("context-" + $0, "1") })
        case let .retryQuestion(q), let .deleteQuestion(q):
            pairs = [("question-id", q.id), ("owner", q.owner), ("stack", q.stack), ("return", "stack")]
        case let .cancelQuestion(q, owner):
            pairs = [("work-kind", "question"), ("work-owner", owner.name), ("work-scope", "root"), ("work-id", q.id),
                     ("owner", q.owner), ("stack", q.stack), ("return", "stack")]
        case let .addSource(scope, source, label):
            pairs = scope.fields(includeCard: true)
            pairs.append(("label", label))
            switch source {
            case let .note(text): pairs += [("kind", "note"), ("content", text)]
            case let .shipFile(path): pairs += [("kind", "clay"), ("locator", path)]
            case let .localFile(name, text): pairs += [("kind", "file"), ("locator", name), ("content", text)]
            case let .webPage(url): pairs += [("kind", "web"), ("web-locator", url)]
            }
        case let .removeSource(s), let .retrySource(s), let .refreshSource(s), let .renameSource(s, _), let .shareSource(s, _):
            pairs = s.scope.fields(includeCard: false)
            pairs.append(("context-id", s.id))
            if case let .renameSource(_, label) = self { pairs.append(("label", label)) }
            if case let .shareSource(_, providers) = self {
                for provider in SeerProvider.allCases where providers.contains(provider) { pairs.append((provider.rawValue, "1")) }
            }
        }
        return SeerForm(pairs)
    }
}

private extension SeerSource.Scope {
    var isFormAddressable: Bool {
        switch self {
        case let .stack(owner, name, card):
            return Ship(owner) != nil && (try? Term(name)) != nil && (card.map { (try? Term($0)) != nil } ?? true)
        case let .capture(id), let .change(id): return (try? Term(id)) != nil
        }
    }

    func fields(includeCard: Bool) -> [(String,String)] {
        switch self {
        case let .stack(owner, name, card):
            includeCard ? [("owner", owner), ("stack", name), ("card", card ?? "")] : [("owner", owner), ("stack", name)]
        case let .capture(id): [("scope-kind", "capture"), ("scope-id", id), ("return", "inbox")]
        case let .change(id): [("scope-kind", "change"), ("scope-id", id), ("return", "inbox")]
        }
    }
}

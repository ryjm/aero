import SwiftUI

struct SeerInboxOrigin: Equatable {
    let epoch: SeerEpoch
    let revision: Int

    @MainActor func form(_ kind: SeerInboxCreation, model: SeerModel? = nil, consent: SeerInboxCreationConsent,
                         current: @escaping @MainActor () -> SeerAction?) -> SeerInboxForm {
        let choice = SeerInboxChoice(epoch: epoch, revision: revision) { action, store in
            switch (kind, action) {
            case (.capture, .inbox(.beginCapture)):
                return true
            case let (.change, .inbox(.requestChange(_, _, id))):
                guard let model, model.id == id,
                      hasEntityRef(model.projection, kind: "model", id: id, owner: store.our) else { return false }
                let options = try await store.client.models()
                return options.hasOnlyInboxVersion(model)
            default: return false
            }
        }
        return SeerInboxForm(choice: choice, shows: { action in current() == action }, creation: consent)
    }
}

enum SeerInboxHistoryRow {
    case capture(SeerCapture), change(SeerChange)

    func shown(in captures: [SeerCapture], changes: [SeerChange]) -> Bool {
        switch self {
        case let .capture(chosen): !chosen.open && captures.hasOnlyInboxVersion(chosen)
        case let .change(chosen): chosen.finished && changes.hasOnlyInboxVersion(chosen)
        }
    }

    @MainActor func choice(from origin: SeerInboxOrigin) -> SeerInboxChoice {
        switch self {
        case let .capture(row): .captureHistory(row, epoch: origin.epoch, revision: origin.revision)
        case let .change(row): .changeHistory(row, epoch: origin.epoch, revision: origin.revision)
        }
    }
}

extension Collection where Element: Identifiable & Equatable {
    func hasOnlyInboxVersion(_ selected: Element) -> Bool {
        var found = false
        for option in self where option.id == selected.id {
            guard !found, option == selected else { return false }
            found = true
        }
        return found
    }
}

/// A refreshed catalog may withdraw a profile, but cannot choose its replacement for an existing prompt.
struct SeerInboxModelSelection {
    private(set) var selected: SeerModel?
    private(set) var replaced = false
    private var readOnce = false

    mutating func read(_ options: [SeerModel], hasPrompt: Bool) {
        if let selected, !options.hasOnlyInboxVersion(selected) {
            self.selected = nil
            replaced = hasPrompt
        } else if !readOnce && !hasPrompt {
            selected = options.first
        }
        readOnce = true
    }

    mutating func choose(_ model: SeerModel?, hasPrompt: Bool) {
        guard !replaced || !hasPrompt else { return }
        selected = model
        replaced = false
    }
}

/// A receipt check finishes this creation; it never supplies consent to create a second draft. Only a form
/// that provably never left gives its consent back.
@MainActor @Observable final class SeerInboxCreationConsent {
    private(set) var consumed = false

    func submit(_ start: () -> Task<SeerMutationOutcome, Never>?) -> Task<SeerMutationOutcome, Never>? {
        guard !consumed, let task = start() else { return nil }
        consumed = true
        return Task {
            let outcome = await task.value
            if case .notSent = outcome { consumed = false }
            return outcome
        }
    }
}

extension SeerInboxCreation {
    func route(for receipt: SeerReceipt, from visit: UUID, presented: UUID?) -> SeerRoute? {
        guard visit == presented else { return nil }
        return route(for: receipt)
    }
}

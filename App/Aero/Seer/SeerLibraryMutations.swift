import AeroKit
import Observation

enum SeerMutationOutcome: Equatable, Sendable {
    case confirmed(SeerReceipt, refreshed: Bool)
    case refused(String)
    case unknown
    case notSent(String)
}

/// One intent for this module open. Leaving a sheet or a stack does not release it.
@MainActor @Observable
final class SeerLibraryMutations {
    private enum State {
        case idle(String?), awaitingReload(String), working(String), unknown(SeerEnvelope, String), ended
    }

    private var state = State.idle(nil)
    @ObservationIgnored private var worker: Task<SeerMutationOutcome, Never>?

    var pending: Bool {
        switch state {
        case .working, .unknown: true
        case .idle, .awaitingReload, .ended: false
        }
    }

    var unknown: Bool { if case .unknown = state { true } else { false } }

    var message: String? {
        switch state {
        case let .idle(text): text
        case let .awaitingReload(text): text + " Reload the library to see the change."
        case let .working(text), let .unknown(_, text): text
        case .ended: nil
        }
    }

    func submit(_ action: SeerAction, in store: SeerStore) -> Task<SeerMutationOutcome, Never>? {
        switch state {
        case .idle, .awaitingReload: break
        case .working, .unknown, .ended: return nil
        }
        if case .answer = action { return nil }
        state = .working("Sending to Seer…")
        worker = Task { await send(action, in: store) }
        return worker
    }

    func check(in store: SeerStore) -> Task<SeerMutationOutcome, Never>? {
        guard case let .unknown(envelope, _) = state else { return nil }
        state = .working("Checking the original result…")
        worker = Task { await lookup(envelope, in: store) }
        return worker
    }

    func libraryReloaded() {
        if case let .awaitingReload(message) = state { state = .idle(message) }
    }

    func endScope() {
        state = .ended
        worker?.cancel()
        worker = nil
    }

    private func send(_ action: SeerAction, in store: SeerStore) async -> SeerMutationOutcome {
        let envelope: SeerEnvelope
        do {
            envelope = try await store.client.prepare(action)
        } catch {
            if case .ended = state { return .notSent("Seer closed before sending.") }
            if error is SeerDecodeError { await store.handleReadError(error) }
            return await finish(.notSent("Not sent. " + SeerStore.describe(error)), in: store)
        }

        if case let .copyStack(key) = action {
            // A remote subscription can change without a local primary fact. Read both
            // stacks again; the desk still cannot fence a change at delivery.
            guard await store.refreshLibrary(), let library = store.settledLibrary else {
                return await finish(.notSent("Copy not sent. Reload the library before copying."), in: store)
            }
            guard key.owner != library.our, let source = library.followed[key],
                  case let .built(info) = source.header, info.owner == key.owner else {
                return await finish(.notSent("Copy not sent. This followed stack is unavailable."), in: store)
            }
            guard library.own[key.name] == nil else {
                return await finish(.notSent("Copy not sent. Open your existing /\(key.name.rawValue) stack instead."), in: store)
            }
            guard source.queued.isEmpty else {
                return await finish(.notSent("Copy not sent. This stack has queued cards that Seer cannot safely copy."), in: store)
            }
        }
        if case let .follow(ship, _) = action, ship == store.our {
            return await finish(.notSent("You cannot follow your own ship."), in: store)
        }
        guard !Task.isCancelled, store.acceptsLibraryWrites else {
            return await finish(.notSent("The request was stopped before sending."), in: store)
        }

        let result = await store.client.perform(envelope)
        return await receive(result, for: envelope, in: store)
    }

    private func lookup(_ envelope: SeerEnvelope, in store: SeerStore) async -> SeerMutationOutcome {
        if case .ended = state { return .unknown }
        let result = await store.client.lookup(envelope)
        return await receive(result, for: envelope, in: store)
    }

    private func receive(_ result: SeerWriteResult, for envelope: SeerEnvelope, in store: SeerStore) async -> SeerMutationOutcome {
        if case .ended = state { return .unknown }
        switch result {
        case let .confirmed(receipt):
            state = .working("Confirmed. Reloading the library…")
            let refreshed = await store.refreshLibrary()
            return await finish(.confirmed(receipt, refreshed: refreshed), in: store)
        case let .refused(receipt): return await finish(.refused(receipt.outcome), in: store)
        case let .receiptLimit(receipt): return await finish(.refused("Not applied. " + receipt.outcome), in: store)
        case let .unknown(receipt):
            return retain(envelope, message: receipt?.outcome ?? "The result does not match this request. Its outcome is unconfirmed.")
        case .notSent: return await finish(.notSent("The request was stopped before sending."), in: store)
        case let .postRejected(problem): return await finish(.refused(problem.message), in: store)
        case let .lookupFailed(problem): return retain(envelope, message: "Result unconfirmed. " + problem.message)
        case .lookupUnavailable:
            return retain(envelope, message: "The original result is unavailable.")
        }
    }

    private func retain(_ envelope: SeerEnvelope, message: String) -> SeerMutationOutcome {
        if case .ended = state { return .unknown }
        state = .unknown(envelope, message)
        worker = nil
        return .unknown
    }

    private func finish(_ outcome: SeerMutationOutcome, in store: SeerStore) async -> SeerMutationOutcome {
        if case .ended = state { return outcome }
        switch outcome {
        case let .confirmed(receipt, refreshed):
            state = refreshed ? .idle(receipt.outcome) : .awaitingReload(receipt.outcome)
        case let .refused(message), let .notSent(message): state = .idle(message)
        case .unknown: preconditionFailure("An unconfirmed write must retain its envelope")
        }
        worker = nil
        await store.finishDeferredHandoff()
        return outcome
    }
}

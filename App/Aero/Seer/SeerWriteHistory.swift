import Observation

/// The requests from native opens on one ship that affect prediction ordering. No open owns their delivery lifetime.
@MainActor @Observable
final class SeerWriteHistory {
    private(set) var plainAnswers: [SeerEnvelope] = []
    var batch: (envelope: SeerEnvelope, answered: Bool)?
    var dispatched: [SeerEpoch: Set<SeerOperationID>] = [:]

    func recordPlainAnswer(_ answer: SeerEnvelope) {
        plainAnswers.append(answer)
    }

    func forgetPlainAnswer(_ answer: SeerEnvelope) {
        plainAnswers.removeAll { $0 == answer }
    }

    /// A miss cannot retract a forwarded answer. Only the first send can report definite non-dispatch;
    /// a replay refused by the transport returns the result of another lookup instead.
    func settlePlainAnswer(_ answer: SeerEnvelope, with result: SeerWriteResult) {
        guard answer.action.headRevision == nil,
              result == .notSent || SeerLibraryMutations.settles(result) else { return }
        forgetPlainAnswer(answer)
    }
}

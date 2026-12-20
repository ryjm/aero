import SwiftUI

struct SeerActivityLookup: View {
    let store: SeerStore
    let isPresented: SeerPresentationCheck
    let openWeb: () -> Void
    @State private var fields = Fields()
    @State private var advanced = false
    @State private var search: Search?
    @State private var result: SeerLoad<SeerActivityRecord>?
    @FocusState private var editing: String?

    private struct Fields: Equatable {
        var operation = ""
        var historyDate = ""
        var fingerprint = ""
    }

    private struct Search: Equatable {
        let id = UUID()
        let operation: String
        let epoch: SeerEpoch?
        let digest: String?
    }

    var body: some View {
        Form {
            Section {
                field("Operation ID", text: $fields.operation, id: "seer-lookup-operation")
                if fields == Fields(), let pending = store.unconfirmedActivity {
                    Button("Use unconfirmed action") {
                        editing = nil
                        fields = Fields(operation: pending.operation.rawValue, historyDate: pending.epoch.rawValue)
                        advanced = true
                    }
                    .accessibilityIdentifier("seer-lookup-unconfirmed")
                }
                DisclosureGroup(isExpanded: $advanced) {
                    field("History date (optional)", text: $fields.historyDate, id: "seer-lookup-epoch")
                    field("Request fingerprint (optional)", text: $fields.fingerprint, id: "seer-lookup-digest")
                } label: {
                    Text(!advanced && (!fields.historyDate.isEmpty || !fields.fingerprint.isEmpty)
                         ? "Advanced · Filters on" : "Advanced")
                        .accessibilityIdentifier("seer-lookup-advanced")
                }
                Button("Find action", action: find)
                    .disabled(search != nil || fields.operation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("seer-lookup-find")
            } footer: {
                Text("Copy the operation ID from the action’s receipt in Activity.")
            }
            switch result {
            case .loaded(let record): SeerReceiptRow(record: record)
            case .failed(let message):
                Text(message)
                    .foregroundStyle(SeerTone.danger)
                    .accessibilityIdentifier("seer-lookup-problem")
            case .loading: ProgressView("Finding action…")
            case nil: EmptyView()
            }
            Button("Open full Activity on the web", systemImage: "arrow.up.right.square", action: openWeb)
                .accessibilityIdentifier("seer-web-activity")
        }
        .lineLimit(nil)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: fields) { search = nil; result = nil }
        .task(id: search) {
            guard let request = search, isPresented() else { return }
            let response: SeerLoad<SeerActivityRecord>
            do {
                let epoch: SeerEpoch
                if let supplied = request.epoch { epoch = supplied } else { epoch = try await store.client.currentEpoch() }
                guard !Task.isCancelled, isPresented(), search == request else { return }
                response = .loaded(try await store.client.lookup(operation: request.operation, epoch: epoch, digest: request.digest))
            } catch {
                response = .failed(SeerStore.describe(error))
            }
            guard !Task.isCancelled, isPresented(), search == request else { return }
            result = response
            search = nil
        }
    }

    private func field(_ title: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.subheadline)
            TextField(title, text: text, prompt: Text(""))
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($editing, equals: id)
                .submitLabel(.done)
                .onSubmit { editing = nil }
                .accessibilityIdentifier(id)
        }
    }

    private func find() {
        guard isPresented(), search == nil else { return }
        editing = nil
        let id = fields.operation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...128).contains(id.utf8.count) else {
            result = .failed("Enter an operation ID of 1 to 128 bytes.")
            return
        }
        let date = fields.historyDate.trimmingCharacters(in: .whitespacesAndNewlines)
        let epoch = SeerEpoch(date)
        guard date.isEmpty || epoch != nil else {
            advanced = true
            result = .failed("Copy the history date from Activity, or leave it blank for current history.")
            return
        }
        let digest = fields.fingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digest.isEmpty || digest.wholeMatch(of: #/0x(0|[1-9a-f][0-9a-f]{0,3}(\.[0-9a-f]{4})*)/#) != nil else {
            advanced = true
            result = .failed("Copy the request fingerprint from Activity, or leave it blank.")
            return
        }
        result = .loading
        search = Search(operation: id, epoch: epoch, digest: digest.isEmpty ? nil : digest)
    }
}

private struct SeerReceiptRow: View {
    let record: SeerActivityRecord

    var body: some View {
        let receipt = record.receipt
        Section {
            if receipt.isMissing {
                Text("No saved result for \(receipt.operation)").font(.headline)
                Text("History date: \(receipt.epoch)").font(.subheadline)
            } else {
                Text(receipt.title).font(.headline)
                Text(receipt.state)
                    .foregroundStyle(receipt.isOK && !receipt.isUncertain ? Color.primary : SeerTone.danger)
                if let date = receipt.observedAt.flatMap(SeerTime.date) { Text(SeerTime.display(date)) }
            }
            Text(receipt.outcome)
                .accessibilityIdentifier("seer-lookup-outcome")
            DisclosureGroup("Technical details") {
                fact("Operation ID", receipt.operation)
                fact("History date", receipt.epoch)
                if let digest = record.digest { fact("Request fingerprint", digest) }
                fact("Result code", "\(receipt.status) / \(receipt.reason)")
                fact("Library effect", receipt.effect)
                if let authority = receipt.authority { fact("Initiated by", authority) }
                if let revision = receipt.revision { fact("State revision", String(revision)) }
                if let plan = record.plan { fact("Approved plan", plan) }
                if let attempt = record.attempt { fact("Attempt", String(attempt)) }
            }
        } header: {
            Text("Search result")
                .foregroundStyle(Color(uiColor: .label))
                .accessibilityIdentifier("seer-lookup-result")
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.subheadline.weight(.semibold))
            Text(value).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

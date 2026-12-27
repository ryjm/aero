import SwiftUI

struct SeerSettingsProviders: Sendable {
    let epoch: SeerEpoch?
    let accounts: [SeerProvider: SeerAccount]?
    let slots: [SeerProvider: SeerAccountSlot]?
    let logins: [SeerLogin]?

    static func read(_ client: SeerClient) async -> Self {
        async let context = try? client.settingsContext()
        async let slots = try? client.accountSlots()
        async let logins = try? client.logins()
        let orientation = await context
        return await Self(epoch: orientation?.epoch, accounts: orientation?.accounts, slots: slots, logins: logins)
    }

    func login(_ provider: SeerProvider) -> SeerLogin? {
        logins?.first { $0.id == provider.loginID }
    }

    func choice(_ provider: SeerProvider) -> SeerProviderChoice? {
        guard let epoch, let accounts, let slots, logins != nil,
              accounts[provider] == slots[provider]?.summary else { return nil }
        let login = login(provider)
        guard login == nil || login?.provider == provider else { return nil }
        return SeerProviderChoice(epoch: epoch, provider: provider, slot: slots[provider], login: login)
    }
}

/// What a sign-in poll does with the accounts it just read.
enum SeerSignInPoll: Equatable {
    /// The read was incomplete; what is shown stays and the next poll reads again.
    case wait
    case publish
    /// The history was replaced, so the whole page is out of date.
    case reload

    init(shown: SeerSettingsProviders?, read: SeerSettingsProviders) {
        if read.epoch == nil || read.accounts == nil || read.slots == nil || read.logins == nil {
            self = .wait
        } else {
            self = read.epoch == shown?.epoch ? .publish : .reload
        }
    }
}

struct SeerSettingsScreen: View {
    let store: SeerStore
    let isPresented: SeerPresentationCheck
    let open: (SeerRoute) -> Void
    let openWeb: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var snapshot: Snapshot?
    @State private var generation = 0
    @State private var reloads = 0
    @State private var retirement: FormTarget?
    @State private var acknowledged = false

    private struct Version: Hashable {
        let read: Int
        let change: Int
    }

    private struct FormTarget: Identifiable {
        let choice: SeerSettingsChoice
        let id: Version
    }

    private struct Snapshot {
        let generation: Int
        let revision: Int
        var providers: SeerSettingsProviders
        let orphans: [SeerSource]?
        let rwkv: SeerRwkvStatus?
        private(set) var changes: [SeerProvider: Int] = [:]

        func target(_ choice: SeerSettingsChoice) -> FormTarget {
            FormTarget(choice: choice, id: Version(read: generation, change: choice.provider.flatMap { changes[$0] } ?? 0))
        }

        mutating func publish(_ next: SeerSettingsProviders) {
            for provider in SeerProvider.allCases where providers.choice(provider) != next.choice(provider) {
                changes[provider, default: 0] += 1
            }
            providers = next
        }
    }

    private struct ReadKey: Equatable {
        let active: Bool
        let revision: Int
        let reloads: Int
    }

    private var readKey: ReadKey {
        ReadKey(active: phase == .active && isPresented(), revision: store.contentRevision, reloads: reloads)
    }
    private var fresh: Bool {
        phase == .active && snapshot?.generation == generation && snapshot?.revision == store.contentRevision
    }
    private var writesDisabled: Bool { !fresh || store.mutationPending || !store.acceptsLibraryWrites || store.hasOutstandingAssistantOrInboxForm }
    private var pollGeneration: Int? {
        guard isPresented(), fresh, let providers = snapshot?.providers,
              SeerProvider.allCases.contains(where: { providers.login($0)?.inFlight == true }) else { return nil }
        return generation
    }

    var body: some View {
        Form {
            if phase == .active, let snapshot {
                scheduling(snapshot.rwkv)
                providers(snapshot)
                sources(snapshot)
                activity(snapshot)
                advanced
            } else {
                ProgressView("Loading settings…")
            }
        }
        .lineLimit(nil)
        .scrollDismissesKeyboard(.interactively)
        .task(id: readKey) { await load() }
        .task(id: pollGeneration) {
            guard let ticket = pollGeneration else { return }
            while pollGeneration == ticket && !Task.isCancelled && isPresented() {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard pollGeneration == ticket, !Task.isCancelled, isPresented() else { return }
                let providers = await SeerSettingsProviders.read(store.client)
                guard pollGeneration == ticket, !Task.isCancelled, isPresented() else { return }
                switch SeerSignInPoll(shown: snapshot?.providers, read: providers) {
                case .wait: continue
                case .publish: snapshot?.publish(providers)
                case .reload:
                    reloads += 1
                    return
                }
            }
        }
        .refreshable { await load() }
        .sheet(item: $retirement) { target in
            NavigationStack {
                Form {
                    Text(shows(target) ? "Finish outstanding requests first. This clears their receipts and invalidates old forms. Reload other open tabs afterward." : "Settings changed. Close this form and review the current history.")
                    Toggle("I checked my outstanding requests.", isOn: $acknowledged)
                        .accessibilityIdentifier("seer-ack-clear-history")
                    Button("Clear activity history", role: .destructive) {
                        if acknowledged, send(.retireOperationEpoch, for: target) { retirement = nil }
                    }
                    .buttonStyle(SeerButtonStyle(.destructive))
                    .accessibilityIdentifier("seer-confirm-clear-history")
                    .disabled(!acknowledged || writesDisabled || !shows(target))
                }
                .navigationTitle("Clear history?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SeerSheetClose(title: "Cancel") { retirement = nil }
                    }
                }
            }
        }
    }

    private func load() async {
        guard !Task.isCancelled, isPresented() else { return }
        generation += 1
        guard phase == .active else { snapshot = nil; return }
        let ticket = generation, revision = store.contentRevision
        let client = store.client, library = store.library.value
        async let providers = SeerSettingsProviders.read(client)
        async let orphans = Self.unusedSources(client, library: library)
        async let rwkv = try? client.rwkv()
        let loaded = await Snapshot(generation: ticket, revision: revision, providers: providers, orphans: orphans, rwkv: rwkv)
        guard !Task.isCancelled, isPresented(), phase == .active, ticket == generation, revision == store.contentRevision else { return }
        snapshot = loaded
    }

    private nonisolated static func unusedSources(_ client: SeerClient, library: SeerLibrary?) async -> [SeerSource]? {
        guard let library else { return nil }
        return try? await SeerSourceInventory.read(client).unused(in: library)
    }

    private func shows(_ target: FormTarget) -> Bool {
        guard isPresented(), fresh, let snapshot, snapshot.providers.epoch == target.choice.epoch else { return false }
        return snapshot.target(target.choice).id == target.id
    }

    @discardableResult
    private func send(_ action: SeerSettingsAction, for target: FormTarget) -> Bool {
        guard !writesDisabled else { return false }
        return store.submit(action, for: target.choice, while: { shows(target) }) != nil
    }

    @ViewBuilder private func providers(_ snapshot: Snapshot) -> some View {
        let data = snapshot.providers
        if let accounts = data.accounts {
            Section {
                ForEach(SeerProvider.allCases) { provider in
                    let account = accounts[provider], login = data.login(provider)
                    if let row = data.choice(provider) {
                        DisclosureGroup {
                            if let account, login == nil || login?.status == .done {
                                accountDetails(account)
                            }
                            providerActions(provider, account: account, login: login, target: snapshot.target(.account(row)))
                        } label: {
                            summary(provider, account: account, login: login)
                        }
                    } else {
                        summary(provider, account: account, login: nil)
                    }
                }
            } header: { header("Accounts on this ship") }
        }
        if SeerProvider.allCases.contains(where: { data.choice($0) == nil }) {
            Section {
                Text(data.logins == nil ? "Sign-in status unavailable." : "Account status unavailable.")
                webSignIn
            }
        }
    }

    @ViewBuilder private func providerActions(_ provider: SeerProvider, account: SeerAccount?, login: SeerLogin?, target: FormTarget) -> some View {
        if let login {
            switch login.status {
            case .pending: ProgressView("Starting sign-in…")
            case .working: ProgressView(login.authURL.isEmpty && login.userCode.isEmpty ? "Contacting the provider…" : "Completing sign-in…")
            case .challenge: challenge(login, target: target)
            case .done:
                if account != nil { signedInActions(provider, target: target) }
            case .failed:
                Text(login.failure)
                    .foregroundStyle(SeerTone.danger)
                    .accessibilityIdentifier("seer-login-failure-\(provider.rawValue)")
                Button("Try again") { send(.retryLogin(id: login.id), for: target) }
                    .disabled(writesDisabled)
            }
            let label = login.inFlight ? "Cancel" : "Dismiss"
            Button(label) { send(.cancelLogin(id: login.id), for: target) }
                .disabled(writesDisabled)
                .accessibilityIdentifier("seer-login-\(label.lowercased())-\(provider.rawValue)")
        } else {
            Button(account == nil ? "Sign in to \(provider.title)" : "Sign in again") { send(.requestLogin(provider), for: target) }
                .disabled(writesDisabled)
                .accessibilityIdentifier("seer-sign-in-\(provider.rawValue)")
            if account != nil { signedInActions(provider, target: target) }
            DisclosureGroup {
                Text(provider.credentialsHint).font(.subheadline)
                SeerSecretForm(label: "Credentials", button: "Save on this ship", fieldID: "seer-credentials-\(provider.rawValue)",
                               buttonID: "seer-save-credentials-\(provider.rawValue)") {
                    send(.importAccount(provider, credentials: $0), for: target)
                }
                .id(target.id)
                .disabled(writesDisabled)
            } label: {
                Text("Import credentials").accessibilityIdentifier("seer-import-\(provider.rawValue)")
            }
        }
    }

    private func summary(_ provider: SeerProvider, account: SeerAccount?, login: SeerLogin?) -> some View {
        let status: String = switch login?.status {
        case .pending, .working: "Signing in…"
        case .challenge: "Finish signing in"
        case .failed: "Sign-in incomplete"
        case .done, nil:
            if let account {
                if account.renewalTerminal { "Sign in again" }
                else if !account.renewalError.isEmpty { "Renewal failed" }
                else if account.renewing { "Renewing…" }
                else { "Signed in · \(account.methodTitle)" }
            } else { "Not signed in" }
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(provider.title)
            Text(status).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("seer-account-summary-\(provider.rawValue)")
    }

    @ViewBuilder private func accountDetails(_ account: SeerAccount) -> some View {
        if !account.account.isEmpty { Text(account.account).privacySensitive() }
        if let date = account.expires { Text("Expires \(SeerTime.display(date))") }
        if !account.renewalError.isEmpty { Text(SeerReceipt.problem(account.renewalError)).foregroundStyle(SeerTone.danger) }
        if account.renewalTerminal { Text("Renewal stopped. Sign in again.").foregroundStyle(SeerTone.danger) }
    }

    @ViewBuilder private func signedInActions(_ provider: SeerProvider, target: FormTarget) -> some View {
        Button("Refresh model list") { send(.refreshCatalog(provider), for: target) }
            .disabled(writesDisabled)
            .accessibilityIdentifier("seer-refresh-catalog-\(provider.rawValue)")
        Button("Sign out on this ship", role: .destructive) { send(.requestLogout(provider), for: target) }
            .tint(SeerInk.danger)
            .disabled(writesDisabled)
            .accessibilityIdentifier("seer-sign-out-\(provider.rawValue)")
    }

    @ViewBuilder private func challenge(_ login: SeerLogin, target: FormTarget) -> some View {
        if let url = login.providerURL, login.provider == .claude || !login.userCode.isEmpty {
            let claude = login.provider == .claude
            Text(claude ? "Authorize on the provider’s page, then paste the code here." : "Enter this code on the provider’s page to approve access.")
            Button("Open sign-in page", systemImage: "arrow.up.right.square") {
                guard shows(target) else { return }
                openURL(url)
            }
            .disabled(!fresh)
            .accessibilityIdentifier("seer-open-sign-in-\(login.provider.rawValue)")
            if claude {
                SeerSecretForm(label: "One-time code", button: "Complete sign-in", fieldID: "seer-login-code-claude", buttonID: "seer-submit-login-code") {
                    send(.submitLoginCode(id: login.id, code: $0), for: target)
                }
                .id(target.id)
                .disabled(writesDisabled)
            } else {
                Text(login.userCode)
                    .font(.title2.monospaced())
                    .privacySensitive()
                    .accessibilityLabel("One-time code \(login.userCode)")
                    .accessibilityIdentifier("seer-login-user-code")
            }
            if let date = login.deadline { Text("Expires \(SeerTime.display(date))").font(.subheadline) }
        } else {
            webSignIn
        }
    }

    private var webSignIn: some View {
        Button("Continue sign-in on the web", systemImage: "arrow.up.right.square", action: openWeb)
            .accessibilityIdentifier("seer-web-settings")
    }

    private func sources(_ snapshot: Snapshot) -> some View {
        let orphans = snapshot.orphans, epoch = snapshot.providers.epoch
        return Section {
            DisclosureGroup {
                if let orphans {
                    Text("\(orphans.count) unused \(orphans.count == 1 ? "source" : "sources"). Archiving keeps the saved text.")
                    ForEach(orphans.prefix(20)) { Text($0.label) }
                    if !orphans.isEmpty, let epoch {
                        let target = snapshot.target(.unusedSources(epoch, orphans))
                        Button("Archive unused sources") { send(.archiveOrphanContexts, for: target) }
                            .disabled(writesDisabled)
                            .accessibilityIdentifier("seer-archive-unused")
                    }
                } else {
                    Text("Unused sources unavailable. Pull to refresh.")
                }
                Text("Unused copies older than 30 days can be removed.")
                let collection = epoch.map { snapshot.target(.collection($0)) }
                Button("Remove unused copies", role: .destructive) {
                    if let collection { send(.collectRetained, for: collection) }
                }
                    .tint(SeerInk.danger)
                    .disabled(writesDisabled || collection == nil)
                    .accessibilityIdentifier("seer-collect-unused")
            } label: { Text("Unused sources").accessibilityIdentifier("seer-unused-sources") }
        } header: { header("Saved sources") }
    }

    private func scheduling(_ status: SeerRwkvStatus?) -> some View {
        Section {
            if let status {
                let order = status.enabled && status.fresh ? "Likely forgotten first" : "By your grades"
                DisclosureGroup {
                    Text(status.ordering).accessibilityIdentifier("seer-rwkv-ordering")
                } label: {
                    LabeledContent("Review order", value: order)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Review order")
                        .accessibilityValue(order)
                        .accessibilityIdentifier("seer-review-order")
                }
            } else {
                Text("Scheduling status unavailable. Pull to refresh.")
            }
        }
    }

    private func activity(_ snapshot: Snapshot) -> some View {
        let target = snapshot.providers.epoch.map { snapshot.target(.history($0)) }
        return Section {
            Button("Clear activity history", role: .destructive) {
                acknowledged = false
                retirement = target
            }
            .tint(SeerInk.danger)
            .disabled(writesDisabled || target == nil)
            .accessibilityIdentifier("seer-clear-history")
        }
    }

    private var advanced: some View {
        Section {
            DisclosureGroup {
                Button("Saved copies (web)", action: openWeb)
                    .accessibilityIdentifier("seer-web-saved-copy")
                Button("Look up an action") { open(.activity) }
                    .accessibilityIdentifier("seer-activity-lookup")
            } label: {
                Text("Advanced").accessibilityIdentifier("seer-settings-advanced")
            }
        }
    }

    private func header(_ text: String) -> some View { Text(text).seerSectionHeading() }
}

private struct SeerSecretForm: View {
    let label: String
    let button: String
    let fieldID: String
    let buttonID: String
    let submit: (String) -> Bool
    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading) {
            Text(label).font(.subheadline).accessibilityHidden(true)
            SecureField(label, text: $text, prompt: Text(""))
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .privacySensitive()
                .focused($editing)
                .submitLabel(.done)
                .onSubmit { editing = false }
                .accessibilityIdentifier(fieldID)
            Button(button) {
                if submit(text) { text = ""; editing = false }
            }
            .buttonStyle(SeerButtonStyle(.quiet))
            .fixedSize(horizontal: false, vertical: true)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier(buttonID)
        }
        .onDisappear { text = "" }
    }
}

private extension SeerLogin {
    var providerURL: URL? {
        guard authURL.utf8.count <= 512, let url = URLComponents(string: authURL), url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil, let host = url.host else { return nil }
        switch provider {
        case .codex:
            guard ["auth.openai.com", "chatgpt.com", "platform.openai.com"].contains(host) else { return nil }
        case .claude:
            guard (["platform.claude.com", "claude.ai"].contains(host) && url.path == "/oauth/authorize") ||
                    (host == "claude.com" && url.path == "/cai/oauth/authorize") else { return nil }
        }
        return url.url
    }
}

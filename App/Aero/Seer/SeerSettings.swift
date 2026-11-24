import SwiftUI

struct SeerSettingsScreen: View {
    let store: SeerStore
    let isPresented: () -> Bool
    let open: (SeerRoute) -> Void
    let openWeb: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var snapshot: Snapshot?
    @State private var generation = 0
    @State private var showRetirement = false
    @State private var acknowledged = false

    private struct Providers: Sendable {
        let accounts: [SeerProvider: SeerAccount]?
        let logins: [SeerLogin]?

        func login(_ provider: SeerProvider) -> SeerLogin? {
            logins?.first { $0.id == provider.loginID && $0.provider == provider }
        }

        static func read(_ client: SeerClient) async -> Self {
            async let accounts = try? client.accounts()
            async let logins = try? client.logins()
            return await Self(accounts: accounts, logins: logins)
        }
    }

    private struct Snapshot {
        let generation: Int
        let revision: Int
        var providers: Providers
        let orphans: [SeerSource]?
        let rwkv: SeerRwkvStatus?
    }

    private struct ReadKey: Equatable {
        let active: Bool
        let revision: Int
    }

    private var readKey: ReadKey { ReadKey(active: phase == .active, revision: store.contentRevision) }
    private var fresh: Bool {
        phase == .active && snapshot?.generation == generation && snapshot?.revision == store.contentRevision
    }
    private var writesDisabled: Bool { !fresh || store.libraryActionsDisabled }
    private var pollGeneration: Int? {
        guard fresh, let providers = snapshot?.providers,
              SeerProvider.allCases.contains(where: { providers.login($0)?.inFlight == true }) else { return nil }
        return generation
    }

    var body: some View {
        Form {
            if phase == .active, let snapshot {
                providers(snapshot.providers)
                sources(snapshot.orphans)
                scheduling(snapshot.rwkv)
                activity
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
                let providers = await Providers.read(store.client)
                guard pollGeneration == ticket, !Task.isCancelled, isPresented() else { return }
                snapshot?.providers = providers
            }
        }
        .refreshable { await load() }
        .sheet(isPresented: $showRetirement) {
            NavigationStack {
                Form {
                    Text("Clearing history invalidates old forms. Reload other open tabs afterward.")
                    Toggle("I checked my outstanding requests.", isOn: $acknowledged)
                        .accessibilityIdentifier("seer-ack-clear-history")
                    Button("Clear activity history", role: .destructive) {
                        if acknowledged, send(.retireOperationEpoch) { showRetirement = false }
                    }
                    .buttonStyle(SeerDestructiveButtonStyle())
                    .accessibilityIdentifier("seer-confirm-clear-history")
                    .disabled(!acknowledged || writesDisabled)
                }
                .navigationTitle("Clear history?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SeerSheetClose(title: "Cancel") { showRetirement = false }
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
        async let providers = Providers.read(client)
        async let orphans = try? Self.unusedSources(client, library: library)
        async let rwkv = try? client.rwkv()
        let loaded = await Snapshot(generation: ticket, revision: revision, providers: providers, orphans: orphans, rwkv: rwkv)
        guard !Task.isCancelled, isPresented(), phase == .active, ticket == generation, revision == store.contentRevision else { return }
        snapshot = loaded
    }

    private nonisolated static func unusedSources(_ client: SeerClient, library: SeerLibrary?) async throws -> [SeerSource]? {
        guard let library else { return nil }
        async let contexts = client.read(SeerReadQuery(kind: .context))
        async let captures = client.read(SeerReadQuery(kind: .capture))
        async let changes = client.read(SeerReadQuery(kind: .change))
        let captureIDs = Set(try await captures.map { try $0.field("capture_id").string() })
        let changeIDs = Set(try await changes.map { try $0.field("change_id").string() })
        return try await contexts.map(SeerSource.init).filter {
            $0.active && !$0.scopeExists(in: library, captures: captureIDs, changes: changeIDs)
        }
    }

    @discardableResult
    private func send(_ action: SeerSettingsAction) -> Bool {
        guard isPresented(), !writesDisabled else { return false }
        return store.submit(.settings(action)) != nil
    }

    @ViewBuilder private func providers(_ data: Providers) -> some View {
        if let accounts = data.accounts {
            ForEach(SeerProvider.allCases) { provider in
                Section {
                    let account = accounts[provider], login = data.login(provider)
                    if login == nil || login?.status == .done { summary(provider, account) }
                    if data.logins != nil { providerActions(provider, account: account, login: login) }
                } header: { header(provider.title) }
            }
        }
        if data.accounts == nil || data.logins == nil {
            Section {
                Text(data.accounts == nil ? "Account status unavailable." : "Sign-in status unavailable.")
                webSignIn
            }
        }
    }

    @ViewBuilder private func providerActions(_ provider: SeerProvider, account: SeerAccount?, login: SeerLogin?) -> some View {
        if let login {
            switch login.status {
            case .pending: ProgressView("Starting sign-in…")
            case .working: ProgressView(login.authURL.isEmpty && login.userCode.isEmpty ? "Contacting the provider…" : "Completing sign-in…")
            case .challenge: challenge(login)
            case .done:
                if account != nil { signedInActions(provider) }
            case .failed:
                Text(login.failure)
                    .foregroundStyle(SeerTone.danger)
                    .accessibilityIdentifier("seer-login-failure-\(provider.rawValue)")
                Button("Try again") { send(.retryLogin(id: login.id)) }
                    .disabled(writesDisabled)
            }
            let label = login.inFlight ? "Cancel" : "Dismiss"
            Button(label) { send(.cancelLogin(id: login.id)) }
                .disabled(writesDisabled)
                .accessibilityIdentifier("seer-login-\(label.lowercased())-\(provider.rawValue)")
        } else {
            Button(account == nil ? "Sign in to \(provider.title)" : "Sign in again") { send(.requestLogin(provider)) }
                .disabled(writesDisabled)
                .accessibilityIdentifier("seer-sign-in-\(provider.rawValue)")
            if account != nil { signedInActions(provider) }
            DisclosureGroup {
                Text(provider.credentialsHint).font(.subheadline)
                SeerSecretForm(label: "Credentials", button: "Save on this ship", fieldID: "seer-credentials-\(provider.rawValue)",
                               buttonID: "seer-save-credentials-\(provider.rawValue)") {
                    send(.importAccount(provider, credentials: $0))
                }
                .disabled(writesDisabled)
            } label: {
                Text("Import credentials").accessibilityIdentifier("seer-import-\(provider.rawValue)")
            }
        }
    }

    private func summary(_ provider: SeerProvider, _ account: SeerAccount?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let account {
                Text("Signed in · \(account.methodTitle)")
                if !account.account.isEmpty { Text(account.account).privacySensitive() }
                if let date = account.expires { Text("Expires \(SeerTime.display(date))") }
                if account.renewing { Text("Renewing…") }
                if !account.renewalError.isEmpty { Text(SeerReceipt.problem(account.renewalError)).foregroundStyle(SeerTone.danger) }
                if account.renewalTerminal { Text("Renewal stopped. Sign in again.").foregroundStyle(SeerTone.danger) }
            } else {
                Text("Not signed in on this ship.")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("seer-account-summary-\(provider.rawValue)")
    }

    @ViewBuilder private func signedInActions(_ provider: SeerProvider) -> some View {
        Button("Refresh model list") { send(.refreshCatalog(provider)) }
            .disabled(writesDisabled)
            .accessibilityIdentifier("seer-refresh-catalog-\(provider.rawValue)")
        Button("Sign out on this ship", role: .destructive) { send(.requestLogout(provider)) }
            .tint(SeerTone.danger)
            .disabled(writesDisabled)
            .accessibilityIdentifier("seer-sign-out-\(provider.rawValue)")
    }

    @ViewBuilder private func challenge(_ login: SeerLogin) -> some View {
        if let url = login.providerURL, login.provider == .claude || !login.userCode.isEmpty {
            let claude = login.provider == .claude
            Text(claude ? "Authorize on the provider’s page, then paste the code here." : "Enter this code on the provider’s page to approve access.")
            Button("Open sign-in page") {
                guard isPresented(), fresh, snapshot?.providers.login(login.provider) == login else { return }
                openURL(url)
            }
            .disabled(!fresh)
            .accessibilityIdentifier("seer-open-sign-in-\(login.provider.rawValue)")
            if claude {
                SeerSecretForm(label: "One-time code", button: "Complete sign-in", fieldID: "seer-login-code-claude", buttonID: "seer-submit-login-code") {
                    guard snapshot?.providers.login(login.provider) == login else { return false }
                    return send(.submitLoginCode(id: login.id, code: $0))
                }
                .id(login.attempt)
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
        Button("Continue sign-in on the web", action: openWeb)
            .accessibilityIdentifier("seer-web-settings")
    }

    private func sources(_ orphans: [SeerSource]?) -> some View {
        Section {
            DisclosureGroup {
                if let orphans {
                    Text("\(orphans.count) unused \(orphans.count == 1 ? "source" : "sources"). Archiving keeps the saved text.")
                    ForEach(orphans.prefix(20)) { Text($0.label) }
                    if !orphans.isEmpty {
                        Button("Archive unused sources") { send(.archiveOrphanContexts) }
                            .disabled(writesDisabled)
                            .accessibilityIdentifier("seer-archive-unused")
                    }
                } else {
                    Text("Unused sources unavailable. Pull to refresh.")
                }
                Text("Unused copies older than 30 days can be removed.")
                Button("Remove unused copies", role: .destructive) { send(.collectRetained) }
                    .tint(SeerTone.danger)
                    .disabled(writesDisabled)
                    .accessibilityIdentifier("seer-collect-unused")
            } label: { Text("Unused sources").accessibilityIdentifier("seer-unused-sources") }
            Button("Choose a saved copy to delete on the web", action: openWeb)
                .accessibilityIdentifier("seer-web-saved-copy")
        } header: { header("Saved sources") }
    }

    private func scheduling(_ status: SeerRwkvStatus?) -> some View {
        Section {
            if let status {
                Text(status.ordering).accessibilityIdentifier("seer-rwkv-ordering")
                DisclosureGroup("RWKV configuration") {
                    Text(status.enabled ? "Enabled" : "Disabled")
                    Text("Target recall: \(status.target.formatted(.percent))")
                    Text("Daily limits: \(status.minDaily)–\(status.maxDaily)")
                    if let head = status.head { Text("Head: \(head)") }
                    if let url = status.artifactURL { Text("Artifact: \(url)") }
                    if let hash = status.artifactHash { Text("Artifact hash: \(hash)").font(.footnote.monospaced()) }
                }
            } else {
                Text("Scheduling status unavailable. Pull to refresh.")
            }
        } header: { header("Review scheduling") }
    }

    private var activity: some View {
        Section {
            Button("Find an action by ID") { open(.activity) }
                .accessibilityIdentifier("seer-activity-lookup")
            Button("Clear activity history", role: .destructive) {
                acknowledged = false
                showRetirement = true
            }
            .tint(SeerTone.danger)
            .disabled(writesDisabled)
            .accessibilityIdentifier("seer-clear-history")
        } header: { header("Activity") }
    }

    private func header(_ text: String) -> some View { Text(text).foregroundStyle(Color(uiColor: .label)) }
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
            Text(label).font(.subheadline)
            SecureField(label, text: $text, prompt: Text(""))
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .privacySensitive()
                .focused($editing)
                .accessibilityIdentifier(fieldID)
            Button(button) {
                if submit(text) { text = ""; editing = false }
            }
            .buttonStyle(.bordered)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier(buttonID)
        }
        .onDisappear { text = "" }
    }
}

private extension SeerLogin {
    /// Provider verification links never receive the ship's session. Match the desk's provider origins.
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

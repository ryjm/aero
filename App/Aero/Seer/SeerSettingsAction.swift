import AeroKit

/// Settings form names and their `web-command` actions are not interchangeable:
/// `/actions/request-logout` applies `%clear-account`.
enum SeerSettingsAction: Equatable, Sendable {
    case requestLogin(SeerProvider)
    case retryLogin(id: String)
    case cancelLogin(id: String)
    case submitLoginCode(id: String, code: String)
    case requestLogout(SeerProvider)
    case refreshCatalog(SeerProvider)
    case importAccount(SeerProvider, credentials: String)
    case archiveOrphanContexts, collectRetained, retireOperationEpoch

    var route: String {
        switch self {
        case .requestLogin: "request-login"
        case .retryLogin: "retry-login"
        case .cancelLogin: "cancel-login"
        case .submitLoginCode: "submit-login-code"
        case .requestLogout: "request-logout"
        case .refreshCatalog: "refresh-catalog"
        case .importAccount: "import-account"
        case .archiveOrphanContexts: "archive-orphan-contexts"
        case .collectRetained: "collect-retained"
        case .retireOperationEpoch: "retire-operation-epoch"
        }
    }

    var receiptAction: String {
        if case .requestLogout = self { return "clear-account" }
        return route
    }

    var isFormAddressable: Bool {
        switch self {
        case let .retryLogin(id), let .cancelLogin(id), let .submitLoginCode(id, _): (try? Term(id)) != nil
        default: true
        }
    }

    func acceptsSuccess(reason: String, effect: String) -> Bool {
        guard effect == "none" else { return false }
        if reason == "ok" { return true }
        guard reason == "no-change" else { return false }
        switch self {
        case .archiveOrphanContexts, .collectRetained, .refreshCatalog, .requestLogout: return true
        default: return false
        }
    }

    var fields: SeerForm {
        switch self {
        case let .requestLogin(provider), let .requestLogout(provider), let .refreshCatalog(provider):
            SeerForm([("provider", provider.rawValue), ("return", "settings")])
        case let .retryLogin(id), let .cancelLogin(id):
            SeerForm([("login-id", id), ("return", "settings")])
        case let .submitLoginCode(id, code):
            SeerForm([("login-id", id), ("return", "settings"), ("code", code)])
        case let .importAccount(provider, credentials):
            SeerForm([("provider", provider.rawValue), ("return", "settings"), ("credentials", credentials)])
        case .archiveOrphanContexts, .collectRetained, .retireOperationEpoch: SeerForm([])
        }
    }
}

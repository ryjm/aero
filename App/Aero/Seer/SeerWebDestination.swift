import AeroKit
import SwiftUI

enum SeerWebDestination {
    case stack(StackKey), inbox, shared, settings, activity

    var path: ShipPath? {
        switch self {
        case let .stack(key):
            guard key.name.isFormAddressable else { return nil }
            return try? ShipPath("/stack/\(key.owner.name)/\(key.name.rawValue)")
        case .inbox: return try? ShipPath("/inbox")
        case .shared: return try? ShipPath("/subscriptions")
        case .settings: return try? ShipPath("/settings")
        case .activity: return try? ShipPath("/activity")
        }
    }
}

private struct SeerOpenWebKey: EnvironmentKey {
    static let defaultValue: (@MainActor (SeerWebDestination) -> Void)? = nil
}

extension EnvironmentValues {
    var seerOpenWeb: (@MainActor (SeerWebDestination) -> Void)? {
        get { self[SeerOpenWebKey.self] }
        set { self[SeerOpenWebKey.self] = newValue }
    }
}

import Foundation

enum TaskLook: String, CaseIterable {
    case quiet, pier, slab

    static let selected: TaskLook = {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "ryjm.aero.look-task"), let look = TaskLook(rawValue: raw) {
            return look
        }
        #endif
        return .pier
    }()

    var paneTabs: Bool { self != .quiet }
    var sheet: Bool { self == .slab }

    var opening: WebOpening {
        switch self {
        case .quiet: .none
        case .pier: .tile
        case .slab: .flood
        }
    }
}

enum WebOpening {
    case none, tile, flood
}

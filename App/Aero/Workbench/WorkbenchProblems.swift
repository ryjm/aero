import AeroKit
import Foundation

extension WorkbenchProblem {
    static func friendly(_ error: any Error) -> Self {
        if let problem = error as? Self { return problem }
        if let problem = error as? DotProblem {
            switch problem {
            case let .parse(line, column, message):
                return Self(title: "Check the graph source", message: message, line: line, column: column)
            case let .unsupportedEngine(_, message), let .unsupportedFormat(_, message),
                 let .unsupportedFeature(message), let .layout(message), let .other(_, message):
                return Self(title: "Couldn’t render graph", message: message)
            }
        }
        if let failure = error as? ObeliskFailure {
            return Self(title: "Couldn’t run script", message: failure.message, retryable: failure.retryable)
        }
        if let failure = error as? UruiFailure {
            return Self(title: "Couldn’t load content", message: failure.message, retryable: failure.retryable)
        }
        if let failure = error as? AeroError, case .unauthorized = failure {
            return Self(title: "Sign in again", message: "Reconnect to your ship to continue.")
        }
        if let failure = error as? GraphVizWireError, case .emptySource = failure {
            return Self(title: "Enter graph source", message: "Write DOT before rendering.")
        }
        if error is UruiWireError || error is ObeliskWireError || error is GraphVizWireError || error is HeathcliffWireError {
            return Self(title: "Unreadable reply", message: "Aero couldn’t read the ship’s reply.", retryable: true)
        }
        return Self(title: "Ship unavailable", message: "Check your connection and try again.", retryable: true)
    }
}

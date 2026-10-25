import Foundation

struct WebFailure: Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        case offline, timedOut, unreachable, status(Int), other(String)
    }

    let reason: Reason
    let url: URL?

    init(reason: Reason, url: URL?) {
        self.reason = reason
        self.url = url
    }

    init?(error: any Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return nil }
        if error.domain == "WebKitErrorDomain", error.code == 102 { return nil }
        url = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL
        guard error.domain == NSURLErrorDomain else {
            reason = .other(error.localizedDescription)
            return
        }
        switch error.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff:
            reason = .offline
        case NSURLErrorTimedOut:
            reason = .timedOut
        case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost,
             NSURLErrorDNSLookupFailed, NSURLErrorSecureConnectionFailed, NSURLErrorBadServerResponse:
            reason = .unreachable
        default:
            reason = .other(error.localizedDescription)
        }
    }

    var title: String { "This page didn't load" }

    var symbol: String {
        switch reason {
        case .offline: "wifi.slash"
        case .timedOut: "hourglass"
        case .unreachable: "antenna.radiowaves.left.and.right.slash"
        case .status(404): "questionmark.folder"
        case .status(401), .status(403): "lock"
        case .status, .other: "exclamationmark.triangle"
        }
    }

    var detail: String {
        switch reason {
        case .offline: "This iPhone is offline."
        case .timedOut: "Your ship took too long to answer."
        case .unreachable: "Couldn't reach your ship."
        case .status(404): "Your ship has no page here (404)."
        case let .status(code) where code >= 500: "Your ship ran into an error (\(code))."
        case let .status(code): "Your ship turned the page away (\(code))."
        case let .other(message): message
        }
    }
}

struct WebLoad: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case loading(Double), shown, failed(WebFailure)
    }

    private(set) var phase: Phase = .loading(0)
    private(set) var covering = false
    private var status: Int?
    private var committed = false
    private var opened = false

    var failure: WebFailure? {
        guard case let .failed(failure) = phase else { return nil }
        return failure
    }

    var opening: Bool {
        guard case .loading = phase else { return false }
        return !opened
    }

    mutating func start() {
        phase = .loading(0)
        covering = false
        status = nil
        committed = false
    }

    mutating func progress(_ value: Double) {
        guard case let .loading(current) = phase else { return }
        phase = .loading(max(current, min(max(value, 0), 1)))
    }

    mutating func respond(status: Int) {
        self.status = status >= 400 ? status : nil
    }

    mutating func commit(url: URL?) {
        committed = true
        if let status { phase = .failed(WebFailure(reason: .status(status), url: url)) }
    }

    mutating func ready() {
        guard committed, status == nil, case .loading = phase else { return }
        opened = true
    }

    mutating func finish(url: URL?) {
        phase = status.map { .failed(WebFailure(reason: .status($0), url: url)) } ?? .shown
        if phase == .shown { opened = true }
        status = nil
        covering = false
    }

    mutating func fail(_ error: any Error, showing: Bool = false) {
        status = nil
        covering = false
        if let failure = WebFailure(error: error) {
            phase = .failed(failure)
        } else if showing {
            phase = .shown
        }
    }

    mutating func failBeforeCommit(_ error: any Error, over shown: Bool) {
        fail(error, showing: shown)
        if case .failed = phase { covering = shown }
    }

    mutating func uncover() -> Bool {
        guard covering else { return false }
        phase = .shown
        covering = false
        return true
    }
}

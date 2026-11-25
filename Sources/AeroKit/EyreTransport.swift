#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Foundation

private func cookieFreeConfiguration(timeout: TimeInterval? = nil) -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    // Eyre names the guest cookie urbauth-~ship, the same name as the session cookie.
    // A cookie jar would keep that guest value and replace the login.
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.httpCookieAcceptPolicy = .never
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    if let timeout {
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
    }
    return config
}

private final class RefuseRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct HTTPResult: Sendable {
    var status: Int
    var headers: [String: String]
    var body: Data

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

final class EyreTransport: Sendable {
    let session: URLSession
    let cleanup: URLSession
    let manifestSession: URLSession
    let shipURL: URL
    let sessions = SSESessions()
    private let redirectDelegate = RefuseRedirects()

    init(shipURL: URL) {
        session = URLSession(configuration: cookieFreeConfiguration())
        cleanup = URLSession(configuration: cookieFreeConfiguration(timeout: 30))
        // A cookieless glob probe is a 307 to login. Following it would hide that status.
        manifestSession = URLSession(
            configuration: cookieFreeConfiguration(),
            delegate: redirectDelegate,
            delegateQueue: nil
        )
        self.shipURL = shipURL
    }

    func send(
        path: String,
        method: String,
        cookie: String?,
        body: Data?,
        contentType: String?,
        extra: [String: String] = [:],
        session override: URLSession? = nil,
        redirects: Bool = true,
        preserveNetworkError: Bool = false
    ) async throws -> HTTPResult {
        let request = try makeRequest(
            path: path,
            method: method,
            cookie: cookie,
            body: body,
            contentType: contentType,
            extra: extra
        )
        return try await send(request, session: override, redirects: redirects, preserveNetworkError: preserveNetworkError)
    }

    /// Dispatches a request already built by `makeRequest`.
    func send(
        _ request: URLRequest,
        session override: URLSession? = nil,
        redirects: Bool = true,
        preserveNetworkError: Bool = false
    ) async throws -> HTTPResult {
        let client = redirects ? (override ?? session) : manifestSession
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await client.data(for: request)
        } catch {
            if preserveNetworkError { throw error }
            throw AeroError.http(status: 0, body: "")
        }
        guard let http = response as? HTTPURLResponse else {
            throw AeroError.http(status: 0, body: "")
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            headers["\(key)".lowercased()] = "\(value)"
        }
        return HTTPResult(status: http.statusCode, headers: headers, body: data)
    }

    func stream(_ request: URLRequest) -> SSEConnection {
        SSEConnection(session: session, request: request, tracker: sessions)
    }

    func makeRequest(
        path: String,
        method: String,
        cookie: String?,
        body: Data?,
        contentType: String?,
        extra: [String: String] = [:]
    ) throws -> URLRequest {
        guard let url = shipRequestURL(shipURL, target: path) else {
            throw AeroError.invalidURL(shipURL.absoluteString)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.httpShouldHandleCookies = false
        request.timeoutInterval = path.hasPrefix("/~/channel/") && method == "GET" ? 120 : 30
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if let cookie {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        for (name, value) in extra {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }
}

func shipRequestURL(_ shipURL: URL, target: String) -> URL? {
    guard var components = URLComponents(url: shipURL, resolvingAgainstBaseURL: false),
          components.scheme == "http" || components.scheme == "https",
          components.host?.isEmpty == false
    else {
        return nil
    }
    let path: Substring
    let query: Substring?
    if let mark = target.firstIndex(of: "?") {
        path = target[..<mark]
        query = target[target.index(after: mark)...]
    } else {
        path = target[...]
        query = nil
    }
    guard path.hasPrefix("/"), isPercentEncoded(path, allowing: [UInt8(ascii: "/")]) else { return nil }
    if let query, query.isEmpty || !isPercentEncoded(query, allowing: [UInt8(ascii: "="), UInt8(ascii: "&")]) {
        return nil
    }
    components.percentEncodedPath = String(path)
    components.percentEncodedQuery = query.map(String.init)
    components.fragment = nil
    return components.url
}

private func isPercentEncoded(_ text: Substring, allowing extra: Set<UInt8>) -> Bool {
    var pendingHex = 0
    for byte in text.utf8 {
        if pendingHex > 0 {
            guard isHexDigit(byte) else { return false }
            pendingHex -= 1
        } else if byte == UInt8(ascii: "%") {
            pendingHex = 2
        } else if !ShipRoute.isUnreserved(byte), !extra.contains(byte) {
            return false
        }
    }
    return pendingHex == 0
}

private func isHexDigit(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "0")...UInt8(ascii: "9"),
         UInt8(ascii: "A")...UInt8(ascii: "F"),
         UInt8(ascii: "a")...UInt8(ascii: "f"):
        return true
    default:
        return false
    }
}

enum SSESignal: Sendable {
    case status(Int)
    case data(Data)
    case done
}

final class SSESessions: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var invalidatedCount = 0

    var open: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    var invalidated: Int {
        lock.lock()
        defer { lock.unlock() }
        return invalidatedCount
    }

    func opened() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    func closed() {
        lock.lock()
        count -= 1
        lock.unlock()
    }

    func didInvalidate() {
        lock.lock()
        invalidatedCount += 1
        lock.unlock()
    }
}

final class SSEConnection: @unchecked Sendable {
    let signals: AsyncStream<SSESignal>
    private let task: URLSessionDataTask
    private let finish: FinishBox

    init(session: URLSession, request: URLRequest, tracker: SSESessions) {
        let (stream, continuation) = AsyncStream<SSESignal>.makeStream()
        signals = stream
        let finish = FinishBox()
        let delegate = SSEDelegate(continuation: continuation, finish: finish, tracker: tracker)
        let config = session.configuration
        let owned = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let task = owned.dataTask(with: request)
        self.task = task
        self.finish = finish
        finish.set { [owned, tracker] in
            tracker.closed()
            owned.finishTasksAndInvalidate()
        }
        tracker.opened()
        task.resume()
    }

    func cancel() {
        task.cancel()
        finish.takeAndRun()
    }
}

private final class FinishBox: @unchecked Sendable {
    private let lock = NSLock()
    private var body: (@Sendable () -> Void)?

    func set(_ body: @escaping @Sendable () -> Void) {
        lock.lock()
        self.body = body
        lock.unlock()
    }

    func takeAndRun() {
        lock.lock()
        let body = self.body
        self.body = nil
        lock.unlock()
        body?()
    }
}

private final class SSEDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let continuation: AsyncStream<SSESignal>.Continuation
    let finish: FinishBox
    let tracker: SSESessions
    private var sentStatus = false

    init(continuation: AsyncStream<SSESignal>.Continuation, finish: FinishBox, tracker: SSESessions) {
        self.continuation = continuation
        self.finish = finish
        self.tracker = tracker
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
        tracker.didInvalidate()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        sentStatus = true
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        continuation.yield(.status(status))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        continuation.yield(.data(data))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if !sentStatus, let status = (task.response as? HTTPURLResponse)?.statusCode {
            continuation.yield(.status(status))
        }
        continuation.yield(.done)
        continuation.finish()
        finish.takeAndRun()
    }
}

struct SessionCookie: Equatable, Sendable {
    var headerValue: String
    var ship: Ship

    init?(setCookie: String) {
        let pair = setCookie.split(separator: ";", maxSplits: 1).first.map(String.init) ?? setCookie
        let trimmed = pair.trimmingCharacters(in: .whitespaces)
        guard let split = trimmed.firstIndex(of: "=") else { return nil }
        let name = String(trimmed[..<split])
        let value = String(trimmed[trimmed.index(after: split)...])
        guard name.hasPrefix("urbauth-"), !value.isEmpty else { return nil }
        let shipName = String(name.dropFirst("urbauth-".count))
        guard let ship = Ship(shipName) else { return nil }
        headerValue = "\(name)=\(value)"
        self.ship = ship
    }
}

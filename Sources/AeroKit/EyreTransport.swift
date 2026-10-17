#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Foundation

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
    let shipURL: URL
    let sessions = SSESessions()

    init(shipURL: URL) {
        let config = URLSessionConfiguration.ephemeral
        // Eyre names the guest cookie urbauth-~ship, the same name as the session cookie.
        // A cookie jar would keep that guest value and replace the login.
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
        self.shipURL = shipURL
    }

    func send(
        path: String,
        method: String,
        cookie: String?,
        body: Data?,
        contentType: String?,
        extra: [String: String] = [:]
    ) async throws -> HTTPResult {
        let request = try makeRequest(
            path: path,
            method: method,
            cookie: cookie,
            body: body,
            contentType: contentType,
            extra: extra
        )
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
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
        guard var components = URLComponents(url: shipURL, resolvingAgainstBaseURL: false),
              components.scheme == "http" || components.scheme == "https",
              components.host != nil
        else {
            throw AeroError.invalidURL(shipURL.absoluteString)
        }
        components.path = path
        components.query = nil
        components.fragment = nil
        guard let url = components.url else {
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

enum SSESignal: Sendable {
    case status(Int)
    case data(Data)
    case done
}

final class SSESessions: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var open: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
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
}

final class SSEConnection: @unchecked Sendable {
    let signals: AsyncStream<SSESignal>
    private let task: URLSessionDataTask
    private let owned: URLSession
    private let delegate: SSEDelegate
    private let retireLock = NSLock()
    private var retired = false
    private let tracker: SSESessions

    init(session: URLSession, request: URLRequest, tracker: SSESessions) {
        let (stream, continuation) = AsyncStream<SSESignal>.makeStream()
        signals = stream
        let delegate = SSEDelegate(continuation: continuation)
        self.delegate = delegate
        let config = session.configuration
        let owned = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        self.owned = owned
        let task = owned.dataTask(with: request)
        self.task = task
        self.tracker = tracker
        delegate.onFinish = { [self] in
            self.retire()
        }
        tracker.opened()
        task.resume()
    }

    func cancel() {
        task.cancel()
        retire()
        owned.invalidateAndCancel()
    }

    func retire() {
        retireLock.lock()
        let already = retired
        retired = true
        retireLock.unlock()
        guard !already else { return }
        delegate.onFinish = nil
        tracker.closed()
        owned.finishTasksAndInvalidate()
    }
}

private final class SSEDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let continuation: AsyncStream<SSESignal>.Continuation
    var onFinish: (@Sendable () -> Void)?
    private var sentStatus = false

    init(continuation: AsyncStream<SSESignal>.Continuation) {
        self.continuation = continuation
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
        onFinish?()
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

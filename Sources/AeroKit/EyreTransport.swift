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
        contentType: String?
    ) async throws -> HTTPResult {
        let request = try makeRequest(
            path: path,
            method: method,
            cookie: cookie,
            body: body,
            contentType: contentType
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

    func makeRequest(
        path: String,
        method: String,
        cookie: String?,
        body: Data?,
        contentType: String?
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
        request.timeoutInterval = 30
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if let cookie {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        return request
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

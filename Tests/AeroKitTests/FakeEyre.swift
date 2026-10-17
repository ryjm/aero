#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation

struct RecordedRequest: Equatable, Sendable {
    var method: String
    var path: String
    var headers: [String: String]
    var body: String
}

final class FakeEyre: @unchecked Sendable {
    let url: URL
    let shipName: String
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var stopped = false
    private var recorded: [RecordedRequest] = []
    private var serial = 0
    private var token = ""
    var code: String
    var scryBody = #"{"initial":{}}"#
    var scryForbiddenRemaining = 0
    var extraSetCookie: String?

    init(code: String = "lidlut-tabwed-pillex-ridrup", shipName: String = "~sampel-palnet") {
        self.code = code
        self.shipName = shipName
        signal(SIGPIPE, SIG_IGN)
        let fd = socket(AF_INET, streamType, 0)
        precondition(fd >= 0)
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        precondition(bound == 0)
        precondition(listen(fd, 16) == 0)
        var boundAddr = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        precondition(named == 0)
        let port = UInt16(bigEndian: boundAddr.sin_port)
        listenFD = fd
        url = URL(string: "http://127.0.0.1:\(port)")!
        Thread.detachNewThread { [self] in
            self.acceptLoop()
        }
    }

    deinit {
        stop()
    }

    func stop() {
        lock.lock()
        stopped = true
        let fd = listenFD
        listenFD = -1
        lock.unlock()
        if fd >= 0 { close(fd) }
    }

    func requests() -> [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    private func acceptLoop() {
        while true {
            lock.lock()
            let stop = stopped
            let fd = listenFD
            lock.unlock()
            if stop || fd < 0 { return }
            let client = accept(fd, nil, nil)
            if client < 0 { return }
            Thread.detachNewThread { [self] in
                self.handle(client)
            }
        }
    }

    private func handle(_ fd: Int32) {
        defer { close(fd) }
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        guard let request = readRequest(fd) else { return }
        lock.lock()
        recorded.append(request)
        let response = route(request)
        lock.unlock()
        writeResponse(fd, response)
    }

    private func route(_ request: RecordedRequest) -> FakeResponse {
        if request.method == "POST", request.path == "/~/login" {
            serial += 1
            guard request.body == "password=\(code)" else {
                return FakeResponse(status: 400, headers: [], body: "no")
            }
            token = "0vsession.\(serial)"
            let cookie = "urbauth-\(shipName)=\(token); Path=/; Max-Age=2592000"
            return FakeResponse(status: 200, headers: [("Set-Cookie", cookie)], body: token)
        }
        let authed = request.headers["cookie"] == "urbauth-\(shipName)=\(token)" && !token.isEmpty
        if !authed {
            let guest = "urbauth-\(shipName)=0vguest; Path=/; Max-Age=604800"
            return FakeResponse(status: 200, headers: [("Set-Cookie", guest)], body: #"{"guest":true}"#)
        }
        if request.method == "GET", request.path.hasPrefix("/~/scry/") {
            if scryForbiddenRemaining > 0 {
                scryForbiddenRemaining -= 1
                return FakeResponse(status: 403, headers: [], body: "no")
            }
            var headers: [(String, String)] = []
            if let extraSetCookie {
                headers.append(("Set-Cookie", extraSetCookie))
            }
            return FakeResponse(status: 200, headers: headers, body: scryBody)
        }
        if request.method == "POST", request.path.hasPrefix("/spider/") {
            return FakeResponse(status: 200, headers: [], body: #"{"ran":true}"#)
        }
        return FakeResponse(status: 404, headers: [], body: "missing")
    }

    private func readRequest(_ fd: Int32) -> RecordedRequest? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.range(of: Data("\r\n\r\n".utf8)) == nil {
            let count = buffer.withUnsafeMutableBytes { raw in
                read(fd, raw.baseAddress, raw.count)
            }
            if count <= 0 { return nil }
            data.append(buffer, count: count)
            if data.count > 1_000_000 { return nil }
        }
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<split.lowerBound], as: UTF8.self)
        let lines = head.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let start = lines.first else { return nil }
        let parts = start.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon]).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        let length = Int(headers["content-length"] ?? "") ?? 0
        var body = Data(data[split.upperBound...])
        while body.count < length {
            let count = buffer.withUnsafeMutableBytes { raw in
                read(fd, raw.baseAddress, raw.count)
            }
            if count <= 0 { break }
            body.append(buffer, count: count)
        }
        if body.count > length { body = body.prefix(length) }
        return RecordedRequest(
            method: String(parts[0]),
            path: String(parts[1]),
            headers: headers,
            body: String(decoding: body, as: UTF8.self)
        )
    }

    private func writeResponse(_ fd: Int32, _ response: FakeResponse) {
        var text = "HTTP/1.1 \(response.status) OK\r\nContent-Length: \(response.body.utf8.count)\r\nConnection: close\r\n"
        for (name, value) in response.headers {
            text += "\(name): \(value)\r\n"
        }
        text += "\r\n\(response.body)"
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let wrote = bytes.withUnsafeBytes { raw in
                write(fd, raw.baseAddress! + offset, bytes.count - offset)
            }
            if wrote <= 0 { return }
            offset += wrote
        }
    }
}

private struct FakeResponse {
    var status: Int
    var headers: [(String, String)]
    var body: String
}

private let streamType: Int32 = {
    #if os(Linux)
    Int32(SOCK_STREAM.rawValue)
    #else
    SOCK_STREAM
    #endif
}()

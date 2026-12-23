import Foundation

/// URLProtocol falso: nenhuma requisição sai da máquina. Uso serial (um teste por vez).
final class FakeURLProtocol: URLProtocol, @unchecked Sendable {
    enum Reply {
        case http(status: Int, contentType: String, body: Data)
        case failure(URLError.Code)
        /// Cabeçalho e parte do corpo entregues, depois a conexão cai (ex.: stream interrompido).
        case partial(status: Int, contentType: String, body: Data, then: URLError.Code)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies: [Reply] = []
    nonisolated(unsafe) private static var captured: [URLRequest] = []

    static func reset(_ replies: [Reply]) {
        lock.withLock { self.replies = replies; captured = [] }
    }
    static var requests: [URLRequest] { lock.withLock { captured } }

    static func makeSession() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [FakeURLProtocol.self]
        return URLSession(configuration: c)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var req = request
        if req.httpBody == nil, let stream = req.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(); var buf = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&buf, maxLength: buf.count)
                if count == 0 { break }
                if count < 0 {
                    client?.urlProtocol(self, didFailWithError: stream.streamError ?? URLError(.cannotDecodeRawData))
                    return
                }
                data.append(buf, count: count)
            }
            req.httpBody = data
        }
        let reply: Reply? = Self.lock.withLock {
            Self.captured.append(req)
            return Self.replies.isEmpty ? nil : Self.replies.removeFirst()
        }
        switch reply {
        case .none:
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
        case .failure(let code)?:
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .http(let status, let type, let body)?:
            let r = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                    headerFields: ["Content-Type": type])!
            client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .partial(let status, let type, let body, let code)?:
            let r = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                    headerFields: ["Content-Type": type])!
            client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocol(self, didFailWithError: URLError(code))
        }
    }
    override func stopLoading() {}
}

struct Fixture {
    let status: Int
    let contentType: String
    let body: Data
    let bodyJSON: [String: Any]

    /// Carrega uma fixture real capturada pela Prova (wrapper `_meta` + `body`).
    static func load(_ name: String, file: StaticString = #filePath) throws -> Fixture {
        let dir = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appendingPathComponent("Fixtures")
        let raw = try Data(contentsOf: dir.appendingPathComponent("\(name).json"))
        let root = try JSONSerialization.jsonObject(with: raw) as! [String: Any]
        let meta = root["_meta"] as! [String: Any]
        let body = root["body"]!
        // Corpo SSE (text/event-stream) é gravado como texto bruto; o resto como JSON.
        let data: Data
        if let text = body as? String { data = Data(text.utf8) } else { data = try JSONSerialization.data(withJSONObject: body) }
        return Fixture(status: meta["status"] as! Int, contentType: meta["contentType"] as! String,
                       body: data, bodyJSON: (body as? [String: Any]) ?? [:])
    }

    var reply: FakeURLProtocol.Reply { .http(status: status, contentType: contentType, body: body) }
}

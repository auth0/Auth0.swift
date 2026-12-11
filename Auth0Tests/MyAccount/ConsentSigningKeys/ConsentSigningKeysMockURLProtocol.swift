#if WEB_AUTH_PLATFORM
import Foundation

// A URLProtocol dedicated to the consent signing keys tests. It has its own state, so these tests can't interfere
// with the other suites that stub the network.
final class ConsentSigningKeysMockURLProtocol: URLProtocol {

    struct Captured {
        let request: URLRequest
        let body: Data?
    }

    typealias Handler = @Sendable (URLRequest) -> (statusCode: Int, headers: [String: String], body: Data?)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: Handler?
    nonisolated(unsafe) private static var _captured: [Captured] = []

    static var handler: Handler? {
        get { lock.withLock { _handler } }
        set { lock.withLock { _handler = newValue } }
    }

    static var captured: [Captured] { lock.withLock { _captured } }

    static func reset() {
        lock.withLock {
            _handler = nil
            _captured = []
        }
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConsentSigningKeysMockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read)
        Self.lock.withLock { Self._captured.append(Captured(request: request, body: body)) }

        guard let handler = Self.handler, let url = request.url,
              let response = Self.response(for: handler(request), url: url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response.0, cacheStoragePolicy: .notAllowed)
        if let data = response.1 { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func response(for stub: (statusCode: Int, headers: [String: String], body: Data?),
                                 url: URL) -> (HTTPURLResponse, Data?)? {
        guard let response = HTTPURLResponse(url: url, statusCode: stub.statusCode, httpVersion: nil,
                                             headerFields: stub.headers) else { return nil }
        return (response, stub.body)
    }

    private static func read(_ stream: InputStream) -> Data {
        var data = Data()
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

}
#endif

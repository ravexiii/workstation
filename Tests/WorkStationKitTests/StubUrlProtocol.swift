import Foundation

/** Подменяет сеть в URLSession: ответ задаёт [handler]; ошибка, которую он бросил, — сбой запроса. */
final class StubUrlProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (status: Int, body: Data))?
    /** Куда перенаправить запрос (ответ 302 с Location); nil — отвечает handler. */
    static var redirect: ((URLRequest) -> URL?)?
    /** Заголовки ответа handler; nil — без заголовков. */
    static var headers: [String: String]?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let target = Self.redirect?(request), let url = request.url {
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target.absoluteString])!
            var redirected = request
            redirected.url = target
            client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        guard let handler = Self.handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let status: Int
        let body: Data
        do {
            (status, body) = try handler(request)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension URLSession {
    /** Сессия, все запросы которой обрабатывает StubUrlProtocol. */
    static func stubbed() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubUrlProtocol.self]
        return URLSession(configuration: configuration)
    }
}

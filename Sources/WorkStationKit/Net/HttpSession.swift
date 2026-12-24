import Foundation

extension URLSession {
    /**
     * Для запросов с токеном: без cookie и кэша — ответы с данными доски не ложатся на диск, а сервер не подменит
     * сессию cookie. Хранилище учётных данных — общее: через него идёт пароль корпоративного прокси, а токен
     * в нём не бывает (он в заголовке Authorization). Системный прокси — как у общей сессии.
     */
    public static let api: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()
}

/**
 * Редирект — только по https на тот же хост и порт. Иначе токен из заголовка Authorization ушёл бы туда,
 * куда велит ответ сервера (или прокси, который его подменил). Отказ — и запрос заканчивается самим ответом 3xx.
 */
final class SameServerRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = SameServerRedirects()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(isSameServer(task.originalRequest?.url, request.url) ? request : nil)
    }
}

func isSameServer(_ original: URL?, _ target: URL?) -> Bool {
    guard let original, let target, original.scheme?.lowercased() == "https", target.scheme?.lowercased() == "https",
          let host = original.host?.lowercased(), host == target.host?.lowercased()
    else { return false }
    return (original.port ?? 443) == (target.port ?? 443)
}

// При выходе до первого next() Foundation может удерживать задачу и буфер ответа.
// Одного cancel() недостаточно. После отмены запрашиваем максимум один байт,
// чтобы завершить ожидание AsyncBytes, не загружая страницу ошибки целиком.
private func discardUnreadBody(_ bytes: URLSession.AsyncBytes) async {
    bytes.task.cancel()
    var iterator = bytes.makeAsyncIterator()
    _ = try? await iterator.next()
}

func requireSuccess(_ response: URLResponse, bytes: URLSession.AsyncBytes,
                    unexpected: Error, httpError: (HTTPURLResponse) -> Error) async throws {
    if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) { return }
    await discardUnreadBody(bytes)
    guard let http = response as? HTTPURLResponse else { throw unexpected }
    throw httpError(http)
}

/**
 * Тело ответа, если оно не больше [maxBytes]; nil — больше, дальше не читаем. Сервер, прокси или страница входа
 * не должны суметь занять всю память агента.
 */
func readBody(_ bytes: URLSession.AsyncBytes, maxBytes: Int) async throws -> Data? {
    var body = Data()
    let expected = bytes.task.response?.expectedContentLength ?? -1
    if expected > Int64(maxBytes) {
        await discardUnreadBody(bytes)
        return nil
    }
    if expected > 0 { body.reserveCapacity(Int(expected)) }
    for try await byte in bytes {
        guard body.count < maxBytes else {
            bytes.task.cancel()
            return nil
        }
        body.append(byte)
    }
    return body
}

import Foundation

/**
 * Отдаёт пароль, только когда сервер почты его попросил, и только один раз за запрос — что бы ни решил URLSession
 * (переподключение, другой способ входа, повтор по HTTP/1.1): вторая просьба значит «не подошёл», а повторять нельзя —
 * каждая попытка идёт в счёт блокировки доменной учётки. Прокси и другим серверам пароль домена не отдаётся.
 * Только NTLM — так почта пускает внутри сети компании и по VPN. Снаружи она просит Basic через другой шлюз, который
 * учётку CORP\логин не принимает, — там пароль не отдаём: иначе каждый уход из сети блокировал бы почту.
 * Negotiate (Kerberos) без билета не войдёт — пропускаем, и сервер предлагает NTLM.
 * Редиректы не выполняются: EWS на месте не перенаправляет, а переход отправил бы пароль ещё раз.
 */
final class PasswordOnce: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let credential: URLCredential
    private let host: String
    private let lock = NSLock()
    private var isSent = false
    private var isRejected = false

    init(login: String, password: String, host: String) {
        // Без сохранения: пароль живёт в своей записи связки ключей, а не в общем хранилище URLSession
        credential = URLCredential(user: login, password: password, persistence: .none)
        self.host = host
    }

    /** Пароль ушёл на сервер — дальше любой исход, кроме ответа почты, не значит, что он подошёл. */
    var didSendPassword: Bool { lock.withLock { isSent } }

    /** Сервер попросил пароль второй раз — первый не подошёл. */
    var wasRejected: Bool { lock.withLock { isRejected } }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        guard !space.isProxy(), space.host == host, space.protocol == NSURLProtectionSpaceHTTPS else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodNTLM:
            guard takePassword(previousFailures: challenge.previousFailureCount) else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            completionHandler(.useCredential, credential)
        case NSURLAuthenticationMethodNegotiate, NSURLAuthenticationMethodHTTPBasic:
            completionHandler(.rejectProtectionSpace, nil)
        default:
            // Сертификат сервера проверяет система
            completionHandler(.performDefaultHandling, nil)
        }
    }

    /** true — пароль можно отдать: в первый и последний раз. */
    private func takePassword(previousFailures: Int) -> Bool {
        lock.withLock {
            guard !isSent, previousFailures == 0 else {
                isRejected = true
                return false
            }
            isSent = true
            return true
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

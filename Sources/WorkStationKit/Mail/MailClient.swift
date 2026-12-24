import Foundation

private let requestTimeout: TimeInterval = 30
// Сколько поток может молчать: Exchange шлёт в нём «жив» чаще, а без них соединение, видимо, оборвалось
private let streamIdleTimeout: TimeInterval = 5 * 60
// Тело ответа с ошибкой вместо потока — короткая страница, больше не читаем
private let maxErrorBodyBytes = 64 * 1024
// Ответ EWS на наши запросы — килобайты (одно письмо, счётчик); больше — не EWS
private let maxResponseBytes = 4 * 1024 * 1024
// Конверт события — пара килобайт; мегабайт без конца конверта — значит, пришёл не поток EWS (страница прокси)
private let maxEnvelopeBytes = 1024 * 1024

/**
 * Своя сессия: без сохранённых паролей и cookie — уходит только пароль, который отдал PasswordOnce.
 * Системный прокси она берёт так же, как общая.
 */
extension URLSession {
    public static let mail: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()
}

public enum MailError: LocalizedError, Equatable {
    case loginRejected
    /** Пароль ушёл, а вместо ответа почты — обрыв или чужая ошибка: подошёл ли он, неизвестно. */
    case loginUnconfirmed(String)
    case http(Int)
    case network(String)
    case server(String)
    /** Подписка на изменения истекла — нужна новая. */
    case subscriptionExpired
    /** Сервер не предложил вход по NTLM — пароль не отправлялся: Mac, видимо, вне сети компании. */
    case windowsLoginUnavailable
    case unexpectedResponse

    public var errorDescription: String? {
        switch self {
        case .loginRejected:
            return "Почта не приняла логин или пароль. Логин — с доменом, как в Windows: ДОМЕН\\логин"
        case .loginUnconfirmed(let message):
            return "Почта не ответила толком после пароля, принят ли он — неизвестно: \(message)"
        case .http(let code):
            return "Почта ответила HTTP \(code)"
        case .network(let message):
            return "Нет связи с почтой: \(message)"
        case .server(let message):
            return "Почта вернула ошибку: \(message)"
        case .subscriptionExpired:
            return "Подписка на новые письма истекла"
        case .windowsLoginUnavailable:
            return "Почта не пускает по учётке Windows — похоже, Mac вне сети компании: подключите VPN"
        case .unexpectedResponse:
            return "Неожиданный ответ почты"
        }
    }
}

/**
 * Exchange Web Services: тот же сервер, что OWA, но с ответом для программ. Вход — логином и паролем домена
 * (см. PasswordOnce). По https, сертификат проверяется системной связкой ключей.
 */
public final class MailClient: Sendable {
    private let settings: MailSettings
    private let password: String
    private let session: URLSession

    public init(settings: MailSettings, password: String, session: URLSession = .mail) {
        self.settings = settings
        self.password = password
        self.session = session
    }

    /** Сколько непрочитанных писем во «Входящих», не считая писем по правилам [excluding]. */
    public func unreadCount(excluding rules: MailFilterRules) async throws -> Int {
        try await inboxSummary(excluding: rules).unreadCount
    }

    func inboxSummary(excluding rules: MailFilterRules) async throws -> InboxSummary {
        let response = try await send(EwsRequest.inboxSummary(excluding: rules))
        guard let total = response.totalItemsInView else { throw MailError.unexpectedResponse }
        return InboxSummary(unreadCount: total, newest: response.firstItem)
    }

    /** Начало текста письма; nil — у письма его нет. */
    func preview(itemId: String) async throws -> String? {
        try await send(EwsRequest.preview(itemId: itemId)).preview.flatMap(nonBlank)
    }

    func subscribe() async throws -> String {
        guard let id = try await send(EwsRequest.subscribe).subscriptionId else { throw MailError.unexpectedResponse }
        return id
    }

    /**
     * Держит соединение, пока сервер его не закроет (до 30 минут), и зовёт [onChange] на каждую пачку событий.
     * Штатное закрытие — возврат, обрыв или ошибка — исключение.
     */
    func streamChanges(subscriptionId: String, onChange: @Sendable () async -> Void) async throws {
        let login = makeLogin()
        let request = makeRequest(EwsRequest.streamingEvents(subscriptionId: subscriptionId), timeout: streamIdleTimeout)
        do {
            let (stream, response) = try await session.bytes(for: request, delegate: login)
            // SOAP Closed, ошибка или лимит тела могут прийти задолго до конца HTTP-ответа.
            defer { stream.task.cancel() }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                let body = try await readBody(stream)
                _ = try Self.checkedResponse(from: .success((body, response)), login: login)
                throw MailError.unexpectedResponse
            }
            try await readEvents(stream, onChange: onChange)
        } catch let error as URLError {
            _ = try Self.checkedResponse(from: .failure(error), login: login)
            throw MailError.unexpectedResponse
        }
    }

    private func readEvents(_ bytes: URLSession.AsyncBytes, onChange: @Sendable () async -> Void) async throws {
        var splitter = EnvelopeSplitter()
        do {
            for try await byte in bytes {
                guard let envelope = splitter.append(byte) else {
                    if splitter.bufferedBytes > maxEnvelopeBytes { throw MailError.unexpectedResponse }
                    continue
                }
                let response = EwsResponse(envelope)
                if let error = response.error { throw error }
                if response.eventCount > 0 { await onChange() }
                if response.connectionStatus == "Closed" { return }
            }
        } catch let error as URLError {
            // Ответ 200 уже пришёл, значит вход прошёл — это просто обрыв
            throw MailError.network(error.localizedDescription)
        }
    }

    /** Начало тела: для разбора ошибки его хватает, а остальное — не читаем. */
    private func readBody(_ bytes: URLSession.AsyncBytes) async throws -> Data {
        var body = Data()
        for try await byte in bytes {
            guard body.count < maxErrorBodyBytes else { break }
            body.append(byte)
        }
        return body
    }

    private func send(_ body: String) async throws -> EwsResponse {
        let login = makeLogin()
        let outcome: Result<(Data, URLResponse), URLError>
        do {
            let (bytes, response) = try await session.bytes(for: makeRequest(body, timeout: requestTimeout), delegate: login)
            // Слишком большой ответ — не EWS: дальше он разбирается как пустой, и пароль, если ушёл, считается неподтверждённым
            outcome = .success((try await WorkStationKit.readBody(bytes, maxBytes: maxResponseBytes) ?? Data(), response))
        } catch let error as URLError {
            outcome = .failure(error)
        }
        return try Self.checkedResponse(from: outcome, login: login)
    }

    private static func checkedResponse(from outcome: Result<(Data, URLResponse), URLError>, login: PasswordOnce) throws -> EwsResponse {
        try checkedResponse(from: outcome, passwordSent: login.didSendPassword, passwordRejected: login.wasRejected)
    }

    /**
     * Ответ почты или ошибка. Пароль ушёл, а ответа почты нет (обрыв, 403, страница прокси) — «вход не подтверждён»,
     * а не «нет сети»: повторять такое каждую минуту нельзя, пароль мог быть неверным.
     */
    static func checkedResponse(
        from outcome: Result<(Data, URLResponse), URLError>,
        passwordSent: Bool,
        passwordRejected: Bool
    ) throws -> EwsResponse {
        // Отменённый вход — так URLSession заканчивает запрос, когда PasswordOnce не отдал пароль второй раз
        if passwordRejected { throw MailError.loginRejected }
        let data: Data
        let http: HTTPURLResponse
        switch outcome {
        case .failure(let error) where error.code == .userCancelledAuthentication:
            throw MailError.loginRejected
        case .failure(let error) where error.code == .cancelled:
            // Запрос отменила сама программа (перезапуск потока событий) — о пароле это ничего не говорит
            throw MailError.network(error.localizedDescription)
        case .failure(let error):
            throw passwordSent ? MailError.loginUnconfirmed(error.localizedDescription) : MailError.network(error.localizedDescription)
        case .success((let body, let response)):
            guard let response = response as? HTTPURLResponse else { throw MailError.unexpectedResponse }
            (data, http) = (body, response)
        }
        // 401 без отправленного пароля — не отказ: пароль не проверялся, сервер просто не предложил NTLM
        if http.statusCode == 401 { throw passwordSent ? MailError.loginRejected : MailError.windowsLoginUnavailable }
        let response = EwsResponse(data)
        // Ошибку запроса Exchange присылает и с HTTP 500 (SOAP Fault), и с 200 (ResponseClass="Error"); раз ответила
        // почта — вход прошёл
        if let error = response.error { throw error }
        guard response.isEws, (200..<300).contains(http.statusCode) else {
            let failure = (200..<300).contains(http.statusCode) ? MailError.unexpectedResponse : MailError.http(http.statusCode)
            throw passwordSent ? MailError.loginUnconfirmed(failure.localizedDescription) : failure
        }
        return response
    }

    private func makeLogin() -> PasswordOnce {
        PasswordOnce(login: settings.login, password: password, host: settings.ewsUrl.host ?? "")
    }

    private func makeRequest(_ body: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: settings.ewsUrl, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        return request
    }
}

import Foundation

// Exchange отдаёт EWS по одному адресу на сервере, где бы ни жил OWA
private let ewsPath = "EWS/Exchange.asmx"
// Basic склеивает «логин:пароль» — двоеточие в логине сломало бы разбор на сервере
private let basicAuthSeparator: Character = ":"

/** Какую почту проверять — хранится в mail.json, без пароля: он в связке ключей. */
public struct MailSettings: Codable, Hashable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case serverUrl
        case login
    }

    /** https://mail.example.com/ — сервер Exchange, тот же, что открывается в браузере как OWA. */
    public let serverUrl: URL
    /** С доменом, как в Windows: ДОМЕН\логин или логин@домен. */
    public let login: String

    public init(serverUrl: URL, login: String) {
        self.serverUrl = serverUrl
        self.login = login
    }

    /** mail.json правят и руками: по http пароль ушёл бы открытым текстом. */
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serverUrl = try container.decode(URL.self, forKey: .serverUrl)
        login = try parseMailLogin(container.decode(String.self, forKey: .login))
        guard serverUrl.scheme?.lowercased() == "https" else { throw MailConfigError.insecureMailUrl(serverUrl.absoluteString) }
    }

    var ewsUrl: URL { serverUrl.appendingPathComponent(ewsPath) }

    /** В Exchange 2013+ OWA открывает письмо по ItemId из FindItem. В адрес не попадают логин и текст письма. */
    public func messageLink(itemId: String) -> MailMessageLink? {
        guard var components = URLComponents(url: serverUrl, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https", components.host?.isEmpty == false,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              itemId.range(of: #"\A[A-Za-z0-9+/_-]+={0,2}\z"#, options: .regularExpression) != nil,
              let encoded = itemId.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        components.path = "/owa/"
        // В Base64 встречается «+», который при разборе формы иначе превратится в пробел.
        components.percentEncodedQuery = "ItemID=\(encoded)&exvsurl=1&viewmodel=ReadMessageItem"
        guard let url = components.url else { return nil }
        return MailMessageLink(mailbox: self, destination: url)
    }

    /** me · mail.example.com */
    public var summary: String { "\(login) · \(serverUrl.host ?? serverUrl.absoluteString)" }
}

/** Только для текущего превью. Старый адрес не открываем после смены ящика, даже на том же сервере. */
public struct MailMessageLink: Hashable, Sendable {
    fileprivate let mailbox: MailSettings
    fileprivate let destination: URL

    public func url(for settings: MailSettings) -> URL? {
        settings == mailbox ? destination : nil
    }
}

public enum MailConfigError: LocalizedError, Equatable {
    case invalidMailUrl(String)
    case insecureMailUrl(String)
    case invalidLogin

    public var errorDescription: String? {
        switch self {
        case .invalidMailUrl(let url):
            return "Не похоже на ссылку на почту (нужен адрес вида https://mail.example.com/owa/): \(url)"
        case .insecureMailUrl(let url):
            return "Почта должна открываться по https://, сейчас: \(url)"
        case .invalidLogin:
            return "Логин пустой или с двоеточием — введите его с доменом, как в Windows: ДОМЕН\\логин"
        }
    }
}

/** Сервер почты из ссылки на OWA: https://mail.example.com/owa/#path=/mail/inbox → https://mail.example.com/. */
public func parseMailUrl(_ text: String) throws -> URL {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let components = URLComponents(string: trimmed), let host = components.host, !host.isEmpty else {
        throw MailConfigError.invalidMailUrl(trimmed)
    }
    guard components.scheme?.lowercased() == "https" else { throw MailConfigError.insecureMailUrl(trimmed) }
    var server = URLComponents()
    server.scheme = "https"
    server.host = host
    server.port = components.port
    server.path = "/"
    guard let url = server.url else { throw MailConfigError.invalidMailUrl(trimmed) }
    return url
}

public func parseMailLogin(_ text: String) throws -> String {
    guard let login = nonBlank(text), !login.contains(basicAuthSeparator) else { throw MailConfigError.invalidLogin }
    return login
}

/**
 * Логин с доменом: OWA подставляет домен сама, а EWS — нет, и без него не пускает.
 * ivanov → CORP\ivanov, если домен компании известен (профиль); CORP\ivanov и ivanov@corp.local — как есть.
 */
public func mailLoginWithDomain(_ login: String, defaultDomain: String?) -> String {
    guard let defaultDomain, !login.contains("\\"), !login.contains("@") else { return login }
    return "\(defaultDomain)\\\(login)"
}

/** nil — почта не подключена. */
public func loadMailSettings(paths: AppPaths) throws -> MailSettings? {
    guard FileManager.default.fileExists(atPath: paths.mailConfigFile.path) else { return nil }
    return try JSONDecoder().decode(MailSettings.self, from: Data(contentsOf: paths.mailConfigFile))
}

public func saveMailSettings(_ settings: MailSettings, paths: AppPaths) throws {
    try writeSettings(settings, to: paths.mailConfigFile, paths: paths)
}

public func removeMailSettings(paths: AppPaths) throws {
    for file in [paths.mailConfigFile, paths.mailSetupNeededFile] where FileManager.default.fileExists(atPath: file.path) {
        try FileManager.default.removeItem(at: file)
    }
}

/**
 * Пароль нужно ввести заново: почта его отклонила, связка ключей не отдала или setup не перенёс его в новую версию.
 * Флаг — файл, а не память процесса: после перезапуска агент тоже не должен пробовать тот же пароль — каждая
 * попытка идёт в счёт блокировки доменной учётки.
 */
public func isMailSetupNeeded(paths: AppPaths) -> Bool {
    FileManager.default.fileExists(atPath: paths.mailSetupNeededFile.path)
}

public func markMailSetupNeeded(paths: AppPaths) throws {
    try ensurePrivateDirectory(paths.supportDirectory)
    try Data().write(to: paths.mailSetupNeededFile)
}

/** mail-setup проверил новый пароль — агент снова может ходить в почту. */
public func clearMailSetupNeeded(paths: AppPaths) throws {
    guard isMailSetupNeeded(paths: paths) else { return }
    try FileManager.default.removeItem(at: paths.mailSetupNeededFile)
}

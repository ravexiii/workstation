import Foundation

private let tokenEnvironmentKey = "JIRA_TOKEN"
private let boardIdParameter = "rapidView"
private let quickFilterParameter = "quickFilter"
// Новый интерфейс Jira (Cloud): …/jira/software/c/projects/KEY/boards/12
private let boardPathPattern = #"/boards/([0-9]+)"#
private let cloudHostSuffixes = [".atlassian.net", ".jira.com"]

/** Где живёт Jira: свой сервер компании (PAT) или облако Atlassian (email + API-токен). */
public enum JiraDeployment: String, Codable, Equatable, Sendable {
    case server
    case cloud

    /** По адресу: облачные сайты — на atlassian.net. Свой домен у облака бывает редко — его выбирают вручную. */
    public init(host: String) {
        let lowercased = host.lowercased()
        self = cloudHostSuffixes.contains { lowercased.hasSuffix($0) } ? .cloud : .server
    }
}

/** Всё, что нужно для запроса доски: настройки из config.json и токен из связки ключей. */
public struct JiraConfig: Equatable, Sendable {
    public let board: BoardSettings
    public let token: String

    public init(board: BoardSettings, token: String) {
        self.board = board
        self.token = token
    }
}

/** Какую доску показывать — то, что видно в адресе RapidBoard.jspa. Хранится в config.json, без токена. */
public struct BoardSettings: Codable, Equatable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case baseUrl
        case boardId
        case quickFilterIds
        case deployment
        case email
    }

    public let baseUrl: URL
    public let boardId: Int
    /** Быстрые фильтры, выбранные на доске; пусто — вся доска. */
    public let quickFilterIds: [Int]
    public let deployment: JiraDeployment
    /** Jira Cloud: почта учётки Atlassian — API-токен действует только вместе с ней. */
    public let email: String?

    public init(baseUrl: URL, boardId: Int, quickFilterIds: [Int], deployment: JiraDeployment = .server, email: String? = nil) {
        self.baseUrl = baseUrl
        self.boardId = boardId
        self.quickFilterIds = quickFilterIds
        self.deployment = deployment
        self.email = email
    }

    /** Та же доска, но с почтой учётки — для Jira Cloud. */
    public func with(email: String?) -> BoardSettings {
        BoardSettings(baseUrl: baseUrl, boardId: boardId, quickFilterIds: quickFilterIds, deployment: deployment, email: email)
    }

    /** Та же доска на другом типе Jira — если адрес не подсказал его верно. */
    public func with(deployment: JiraDeployment) -> BoardSettings {
        BoardSettings(baseUrl: baseUrl, boardId: boardId, quickFilterIds: quickFilterIds, deployment: deployment, email: email)
    }

    /** config.json правят и руками: http сюда пропускать нельзя, токен ушёл бы открытым текстом. */
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baseUrl = try container.decode(URL.self, forKey: .baseUrl)
        boardId = try container.decode(Int.self, forKey: .boardId)
        quickFilterIds = try container.decodeIfPresent([Int].self, forKey: .quickFilterIds) ?? []
        // config.json до 1.8 — всегда свой сервер
        deployment = try container.decodeIfPresent(JiraDeployment.self, forKey: .deployment) ?? .server
        email = try container.decodeIfPresent(String.self, forKey: .email).flatMap(nonBlank)
        guard baseUrl.scheme?.lowercased() == "https" else { throw JiraConfigError.insecureBaseUrl(baseUrl.absoluteString) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(baseUrl, forKey: .baseUrl)
        try container.encode(boardId, forKey: .boardId)
        try container.encode(quickFilterIds, forKey: .quickFilterIds)
        try container.encode(deployment, forKey: .deployment)
        try container.encodeIfPresent(email, forKey: .email)
    }

    /** Для окна и превью собираем ссылку из адреса настроенной Jira и ключа задачи. */
    public func taskUrl(for key: String) -> URL? {
        guard baseUrl.scheme?.lowercased() == "https", baseUrl.host?.isEmpty == false,
              baseUrl.user == nil, baseUrl.password == nil, baseUrl.query == nil, baseUrl.fragment == nil,
              key.range(of: #"\A[A-Z][A-Z0-9_]*-[0-9]+\z"#, options: .regularExpression) != nil else { return nil }
        return baseUrl.appendingPathComponent("browse").appendingPathComponent(key)
    }

    /** Адрес назначения токена без пути доски. */
    public var serverName: String {
        let host = baseUrl.host ?? baseUrl.absoluteString
        let port = baseUrl.port ?? 443
        return port == 443 ? host : "\(host):\(port)"
    }

    /** jira.example.com · доска 42 · фильтр 7 */
    public var summary: String {
        let filters = quickFilterIds.isEmpty ? "без фильтра" : "фильтр \(quickFilterIds.map(String.init).joined(separator: ", "))"
        return "\(serverName) · доска \(boardId) · \(filters)"
    }
}

public enum JiraConfigError: LocalizedError, Equatable {
    case notConfigured
    case missingToken
    case invalidBoardUrl(String)
    case insecureBaseUrl(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Доска Jira ещё не выбрана — Настройки → Доска Jira"
        case .missingToken:
            return "Нет токена Jira — Настройки → Доска Jira"
        case .invalidBoardUrl(let url):
            return "Не похоже на ссылку на доску Jira (нужен адрес вида …/RapidBoard.jspa?rapidView=42 или …/boards/12): \(url)"
        case .insecureBaseUrl(let url):
            // Токен уходит в заголовке каждого запроса — по http он полетел бы открытым текстом
            return "Jira должна открываться по https://, сейчас: \(url)"
        }
    }
}

/**
 * Разбирает адрес доски из браузера:
 * - свой сервер: https://jira.example.com/secure/RapidBoard.jspa?rapidView=42&quickFilter=7 — адрес Jira всё до
 *   /secure/, так работает и Jira, развёрнутая не в корне сайта;
 * - облако: https://acme.atlassian.net/jira/software/c/projects/KEY/boards/12?quickFilter=34.
 */
public func parseBoardUrl(_ text: String) throws -> BoardSettings {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let components = URLComponents(string: trimmed), let host = components.host, !host.isEmpty else {
        throw JiraConfigError.invalidBoardUrl(trimmed)
    }
    guard components.scheme?.lowercased() == "https" else { throw JiraConfigError.insecureBaseUrl(trimmed) }
    let items = components.queryItems ?? []
    let boardInPath = components.path.range(of: boardPathPattern, options: .regularExpression)
        .flatMap { Int(components.path[$0].split(separator: "/").last ?? "") }
    guard let boardId = items.first(where: { $0.name == boardIdParameter })?.value.flatMap({ Int($0) }) ?? boardInPath else {
        throw JiraConfigError.invalidBoardUrl(trimmed)
    }
    let quickFilterIds = items.filter { $0.name == quickFilterParameter }.compactMap { $0.value.flatMap { Int($0) } }

    var base = URLComponents()
    base.scheme = "https"
    base.host = host
    base.port = components.port
    let path = components.path
    let deployment = JiraDeployment(host: host)
    // В облаке Jira всегда в корне сайта; на своём сервере — всё до /secure/ или до /jira/software/
    let prefix = path.range(of: "/secure/") ?? path.range(of: "/jira/software/")
    base.path = deployment == .cloud ? "/" : prefix.map { String(path[..<$0.lowerBound]) + "/" } ?? "/"
    guard let baseUrl = base.url else { throw JiraConfigError.invalidBoardUrl(trimmed) }
    return BoardSettings(baseUrl: baseUrl, boardId: boardId, quickFilterIds: quickFilterIds, deployment: deployment)
}

/** Токен из переменной окружения [tokenEnvironmentKey] важнее сохранённого — удобно для разработки. */
public func resolveToken(stored: String?, environment: [String: String]) throws -> String {
    guard let token = environment[tokenEnvironmentKey].flatMap(nonBlank) ?? stored.flatMap(nonBlank) else {
        throw JiraConfigError.missingToken
    }
    return token
}

func nonBlank(_ value: String) -> String? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}

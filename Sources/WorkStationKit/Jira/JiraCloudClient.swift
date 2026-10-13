import Foundation

private let requestTimeout: TimeInterval = 60
// Один ответ — страница задач или настройки доски; несколько мегабайт — уже не они
private let maxResponseBytes = 16 * 1024 * 1024
private let pageSize = 100
// Задачи сверх этого на LCD и в окне всё равно не разобрать — а запросов было бы десятки
private let maxIssues = 1000
private let maxPages = maxIssues / pageSize + 2
private let issueFields = "summary,status,issuetype,priority"
// Сортировка внутри JQL быстрого фильтра не нужна и ломает склейку условий через AND
private let orderByPattern = #"(?i)\s+order\s+by\s+.*$"#
private let scrumBoardType = "scrum"

/**
 * Jira Cloud (atlassian.net): та же доска, что в браузере, — колонки из настроек доски, быстрые фильтры — их JQL,
 * у scrum — задачи активных спринтов. Вход — почта учётки Atlassian и API-токен (Basic). Задачи доски — новым API
 * /rest/software/1.0 (agile/1.0 для них в облаке устарел); если сайт его не знает — старым.
 */
public final class JiraCloudClient: Sendable {
    private let config: JiraConfig
    private let session: URLSession

    public init(config: JiraConfig, session: URLSession = .api) {
        self.config = config
        self.session = session
    }

    public func loadBoard() async throws -> TaskBoard {
        async let board: CloudBoard = get("rest/agile/1.0/board/\(boardId)")
        async let configuration: CloudConfiguration = get("rest/agile/1.0/board/\(boardId)/configuration")
        let jql = try await quickFilterJql()
        let (boardInfo, columns) = try await (board, configuration)
        let sprints = boardInfo.type == scrumBoardType ? try await activeSprints() : []
        let issues = boardInfo.type == scrumBoardType
            ? try await sprintIssues(sprints, jql: jql)
            : try await pagedIssues(path: "board/\(boardId)/issue", jql: jql)
        return makeBoardData(columns: columns, issues: issues, sprints: sprints).toTaskBoard()
    }

    private var boardId: Int { config.board.boardId }

    /** Быстрые фильтры складываются через AND — как на доске, когда выбрано несколько. */
    private func quickFilterJql() async throws -> String? {
        var parts: [String] = []
        for id in config.board.quickFilterIds {
            let filter: CloudQuickFilter = try await get("rest/agile/1.0/board/\(boardId)/quickfilter/\(id)")
            let condition = filter.jql.replacingOccurrences(of: orderByPattern, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !condition.isEmpty { parts.append("(\(condition))") }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " AND ")
    }

    private func activeSprints() async throws -> [CloudSprint] {
        let page: CloudSprintPage = try await get("rest/agile/1.0/board/\(boardId)/sprint", query: [URLQueryItem(name: "state", value: "active")])
        return page.values
    }

    /** У scrum на доске — только активные спринты; спринта нет — доска пустая, как в браузере. */
    private func sprintIssues(_ sprints: [CloudSprint], jql: String?) async throws -> [CloudIssue] {
        var issues: [CloudIssue] = []
        for sprint in sprints where issues.count < maxIssues {
            issues += try await pagedIssues(path: "board/\(boardId)/sprint/\(sprint.id)/issue", jql: jql)
        }
        return Array(issues.prefix(maxIssues))
    }

    private func pagedIssues(path: String, jql: String?) async throws -> [CloudIssue] {
        do {
            return try await tokenPagedIssues(path: "rest/software/1.0/\(path)", jql: jql)
        } catch JiraError.http(let code) where (400..<500).contains(code) && code != 401 && code != 403 && code != 429 {
            // Сайт не знает нового API (404, 405, 410…) — старый; токен, права и «подождите» так не обойти
            return try await offsetPagedIssues(path: "rest/agile/1.0/\(path)", jql: jql)
        }
    }

    private func tokenPagedIssues(path: String, jql: String?) async throws -> [CloudIssue] {
        var issues: [CloudIssue] = []
        var token: String?
        // Страница без задач или тот же токен — сервер ходит по кругу; число страниц ограничено в любом случае
        for _ in 0..<maxPages {
            let query = issueQuery(jql: jql) + (token.map { [URLQueryItem(name: "nextPageToken", value: $0)] } ?? [])
            let page: CloudIssuePage = try await get(path, query: query)
            issues += page.issues
            guard page.isLast == false, !page.issues.isEmpty, let next = page.nextPageToken, next != token, issues.count < maxIssues else {
                break
            }
            token = next
        }
        return issues
    }

    private func offsetPagedIssues(path: String, jql: String?) async throws -> [CloudIssue] {
        var issues: [CloudIssue] = []
        for _ in 0..<maxPages where issues.count < maxIssues {
            let query = issueQuery(jql: jql) + [URLQueryItem(name: "startAt", value: String(issues.count))]
            let page: CloudIssuePage = try await get(path, query: query)
            issues += page.issues
            if page.issues.isEmpty || issues.count >= (page.total ?? 0) { break }
        }
        return issues
    }

    private func issueQuery(jql: String?) -> [URLQueryItem] {
        [URLQueryItem(name: "fields", value: issueFields), URLQueryItem(name: "maxResults", value: String(pageSize))]
            + (jql.map { [URLQueryItem(name: "jql", value: $0)] } ?? [])
    }

    private func makeBoardData(columns: CloudConfiguration, issues: [CloudIssue], sprints: [CloudSprint]) -> BoardData {
        var entities = BoardData.EntityData()
        for issue in issues {
            if let type = issue.fields.issuetype { entities.types[type.id] = BoardData.IssueType(typeName: type.name) }
            if let priority = issue.fields.priority { entities.priorities[priority.id] = BoardData.Priority(priorityName: priority.name) }
        }
        return BoardData(
            columns: columns.columnConfig.columns.map { BoardData.Column(name: $0.name, statusIds: $0.statuses.map(\.id)) },
            issues: issues.map {
                BoardData.Issue(key: $0.key, summary: $0.fields.summary ?? "", statusId: $0.fields.status?.id,
                                typeId: $0.fields.issuetype?.id, priorityId: $0.fields.priority?.id)
            },
            sprints: sprints.map { BoardData.Sprint(name: $0.name, state: "ACTIVE") },
            entities: entities
        )
    }

    private func get<Response: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Response {
        let data = try await fetch(request(path, query: query))
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw JiraError.unexpectedResponse
        }
    }

    private func request(_ path: String, query: [URLQueryItem]) -> URLRequest {
        var components = URLComponents(url: config.board.baseUrl.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!, timeoutInterval: requestTimeout)
        let credentials = Data("\(config.board.email ?? ""):\(config.token)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func fetch(_ request: URLRequest) async throws -> Data {
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: SameServerRedirects.shared)
            guard let http = response as? HTTPURLResponse else { throw JiraError.unexpectedResponse }
            guard (200..<300).contains(http.statusCode) else { throw JiraError.http(http.statusCode) }
            guard let data = try await readBody(bytes, maxBytes: maxResponseBytes) else { throw JiraError.responseTooLarge }
            return data
        } catch let error as URLError {
            throw JiraError.network(error.localizedDescription)
        }
    }
}

private struct CloudBoard: Decodable {
    let type: String?
}

private struct CloudConfiguration: Decodable {
    struct ColumnConfig: Decodable {
        let columns: [Column]
    }

    struct Column: Decodable {
        let name: String
        let statuses: [Status]
    }

    struct Status: Decodable {
        let id: String
    }

    let columnConfig: ColumnConfig
}

private struct CloudQuickFilter: Decodable {
    let jql: String
}

private struct CloudSprintPage: Decodable {
    let values: [CloudSprint]
}

private struct CloudSprint: Decodable {
    let id: Int
    let name: String?
}

private struct CloudIssuePage: Decodable {
    let issues: [CloudIssue]
    let isLast: Bool?
    let nextPageToken: String?
    let total: Int?
}

private struct CloudIssue: Decodable {
    struct Fields: Decodable {
        let summary: String?
        let status: Reference?
        let issuetype: Named?
        let priority: Named?
    }

    struct Reference: Decodable {
        let id: String
    }

    struct Named: Decodable {
        let id: String
        let name: String?
    }

    let key: String
    let fields: Fields
}

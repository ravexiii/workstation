import Foundation

private let boardDataPath = "rest/greenhopper/1.0/xboard/work/allData.json"
private let requestTimeout: TimeInterval = 60
// allData.json большой доски — пара мегабайт; больше — уже не доска
private let maxResponseBytes = 32 * 1024 * 1024

public enum JiraError: LocalizedError, Equatable {
    case http(Int)
    /** 403, но не от проверки токена: нет прав на доску или ответил прокси компании, пока поднимается VPN. */
    case forbidden
    case network(String)
    case unexpectedResponse
    case responseTooLarge

    public var errorDescription: String? {
        switch self {
        case .http(let code) where code == 401 || code == 403:
            return "Jira не приняла токен (HTTP \(code))"
        case .http(407):
            return "Прокси требует авторизации (HTTP 407). Проверьте настройки прокси в macOS."
        case .http(let code) where (300..<400).contains(code):
            // Редирект на другой сервер или на http не выполняется — с ним ушёл бы токен
            return "Jira перенаправляет на другой адрес (HTTP \(code)) — проверьте ссылку на доску"
        case .http(let code):
            return "Jira ответила HTTP \(code)"
        case .forbidden:
            return "Jira не пускает (HTTP 403): нет прав на доску или запрос не дошёл до Jira — проверьте VPN и прокси"
        case .network(let message):
            return "Нет связи с Jira: \(message)"
        case .unexpectedResponse:
            return "Неожиданный ответ Jira"
        case .responseTooLarge:
            return "Ответ Jira больше \(maxResponseBytes / 1024 / 1024) МБ — это не доска"
        }
    }
}

/**
 * В Jira Server 8.x у quick filter нет публичного REST, поэтому берём данные доски
 * из того же эндпоинта, что использует RapidBoard.jspa — фильтр применяется на сервере.
 * Сертификат Jira проверяется через системную связку ключей — корпоративный CA там уже есть.
 */
public final class JiraClient: Sendable {
    private let config: JiraConfig
    private let session: URLSession

    public init(config: JiraConfig, session: URLSession = .api) {
        self.config = config
        self.session = session
    }

    public func loadBoard() async throws -> TaskBoard {
        let data = try await fetch(boardDataRequest())
        do {
            return try JSONDecoder().decode(BoardData.self, from: data).toTaskBoard()
        } catch {
            throw JiraError.unexpectedResponse
        }
    }

    private func boardDataRequest() -> URLRequest {
        var components = URLComponents(
            url: config.board.baseUrl.appendingPathComponent(boardDataPath),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "rapidViewId", value: String(config.board.boardId))]
            + config.board.quickFilterIds.map { URLQueryItem(name: "activeQuickFilters", value: String($0)) }
        var request = URLRequest(url: components.url!, timeoutInterval: requestTimeout)
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func fetch(_ request: URLRequest) async throws -> Data {
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: SameServerRedirects.shared)
            try await requireSuccess(response, bytes: bytes, unexpected: JiraError.unexpectedResponse, httpError: jiraHttpError)
            guard let data = try await readBody(bytes, maxBytes: maxResponseBytes) else { throw JiraError.responseTooLarge }
            return data
        } catch let error as URLError {
            throw JiraError.network(error.localizedDescription)
        }
    }
}

/**
 * Токен отвергнут — 401 или 403, про который Jira сама говорит, что не пустила: неверный вход или капча
 * (заголовки Seraph). Прочий 403 — нет прав на доску или страница прокси: токен тут ни при чём.
 */
func jiraHttpError(_ response: HTTPURLResponse) -> JiraError {
    guard response.statusCode == 403 else { return .http(response.statusCode) }
    let loginReason = response.value(forHTTPHeaderField: "X-Seraph-LoginReason") ?? ""
    let isLoginDenied = ["AUTHENTICATED_FAILED", "AUTHENTICATION_DENIED"].contains { loginReason.contains($0) }
        || response.value(forHTTPHeaderField: "X-Authentication-Denied-Reason") != nil
    return isLoginDenied ? .http(403) : .forbidden
}

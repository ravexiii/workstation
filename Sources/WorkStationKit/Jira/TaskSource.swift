import Foundation

/** Откуда берутся задачи доски: свой сервер Jira или Jira Cloud — дальше они одинаковые. */
public protocol TaskSource: Sendable {
    func loadBoard() async throws -> TaskBoard
}

extension JiraClient: TaskSource {}
extension JiraCloudClient: TaskSource {}

/** Клиент под тип Jira из настроек доски. */
public func makeTaskSource(_ config: JiraConfig, session: URLSession = .api) -> TaskSource {
    switch config.board.deployment {
    case .server: return JiraClient(config: config, session: session)
    case .cloud: return JiraCloudClient(config: config, session: session)
    }
}

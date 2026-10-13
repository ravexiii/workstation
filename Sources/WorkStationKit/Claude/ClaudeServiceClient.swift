import Foundation

// Публичный Statuspage; из закрытой корпоративной сети URLSession идёт к нему через системный прокси
private let summaryUrl = URL(string: "https://status.claude.com/api/v2/summary.json")!
private let requestTimeout: TimeInterval = 20
// summary.json — десятки килобайт
private let maxResponseBytes = 1024 * 1024
// Общий статус страницы краснеет и от сбоев Console или claude.ai; на карточке важен только Claude Code
private let componentName = "Claude Code"

public enum ClaudeServiceError: LocalizedError, Equatable {
    case http(Int)
    case network(String)
    case unexpectedResponse
    case componentMissing

    public var errorDescription: String? {
        switch self {
        case .http(let code): return "status.claude.com ответил HTTP \(code)"
        case .network(let message): return "Нет связи со status.claude.com: \(message)"
        case .unexpectedResponse: return "Неожиданный ответ status.claude.com"
        case .componentMissing: return "На status.claude.com нет компонента «\(componentName)»"
        }
    }
}

private struct StatusSummary: Decodable {
    struct Component: Decodable {
        let id: String
        let name: String
        let status: String
    }

    struct Incident: Decodable {
        let name: String
        let components: [Component]?
    }

    let components: [Component]
    let incidents: [Incident]?
}

/** Статус Claude Code на status.claude.com — строка «Claude Code» в списке компонентов. */
public final class ClaudeServiceClient: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func loadStatus() async throws -> ServiceStatus {
        let data: Data
        do {
            let request = URLRequest(url: summaryUrl, timeoutInterval: requestTimeout)
            let (bytes, response) = try await session.bytes(for: request, delegate: SameServerRedirects.shared)
            guard let http = response as? HTTPURLResponse else { throw ClaudeServiceError.unexpectedResponse }
            guard (200..<300).contains(http.statusCode) else { throw ClaudeServiceError.http(http.statusCode) }
            guard let body = try await readBody(bytes, maxBytes: maxResponseBytes) else { throw ClaudeServiceError.unexpectedResponse }
            data = body
        } catch let error as URLError {
            throw ClaudeServiceError.network(error.localizedDescription)
        }
        guard let summary = try? JSONDecoder().decode(StatusSummary.self, from: data) else {
            throw ClaudeServiceError.unexpectedResponse
        }
        guard let component = summary.components.first(where: { $0.name.caseInsensitiveCompare(componentName) == .orderedSame }) else {
            throw ClaudeServiceError.componentMissing
        }
        // В summary.json попадают только нерешённые инциденты
        let incident = summary.incidents?.first { $0.components?.contains { $0.id == component.id } == true }
        return ServiceStatus(level: serviceLevel(component.status), incident: incident.map { displaySafe($0.name) })
    }
}

private func serviceLevel(_ status: String) -> ServiceLevel {
    switch status {
    case "operational": return .operational
    case "under_maintenance": return .maintenance
    case "partial_outage": return .partialOutage
    case "major_outage": return .majorOutage
    // degraded_performance и незнакомые статусы — точно не «всё хорошо»
    default: return .degraded
    }
}

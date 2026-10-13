import Foundation

public enum BoardState: Equatable, Sendable {
    /** Доску ещё не выбрали — настройка в окне. */
    case notConfigured
    case loading
    case shown(taskCount: Int, updatedAt: Date)
    case failed(String)
    /** Токен истёк или отозван — нужен новый. */
    case tokenRejected
}

public enum MailState: Equatable, Sendable {
    case loading
    case notConnected
    case status(MailStatus)
}

/** Что программа пишет в своём меню в строке меню: по строке на доску и почту и нужно ли что-то сделать человеку. */
public struct AgentStatus: Equatable, Sendable {
    public var board: BoardState
    public var mail: MailState
    public var isBoardHidden = false

    public init(board: BoardState = .loading, mail: MailState = .loading) {
        self.board = board
        self.mail = mail
    }

    /** Строка меню. */
    public var boardLine: String { "Доска: \(boardText)" }

    public var mailLine: String { "Почта: \(mailText)" }

    /** То же для окна, где подпись «Доска» уже есть. */
    public var boardText: String {
        if isBoardHidden { return "скрыта, на LCD заставка" }
        switch board {
        case .notConfigured: return "не настроена"
        case .loading: return "загружается…"
        case .shown(let taskCount, let updatedAt): return "задач \(taskCount), обновлена в \(timeText(updatedAt))"
        case .failed(let message): return message
        case .tokenRejected: return "Jira не приняла токен"
        }
    }

    public var mailText: String {
        switch mail {
        case .loading: return "проверяю…"
        case .notConnected: return "не подключена"
        case .status(.unread(let count)): return "непрочитанных \(count)"
        case .status(.loginRequired): return "нужно войти заново"
        case .status(.unavailable): return "нет связи — Mac вне сети компании?"
        }
    }

    /** Сама программа это не исправит: нужен вход в почту или новый токен Jira. */
    public var needsAttention: Bool {
        board == .tokenRejected || mail == .status(.loginRequired)
    }
}

private func timeText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}

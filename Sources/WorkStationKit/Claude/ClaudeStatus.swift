import Foundation

/** Что показывает карточка Claude на LCD. nil в поле — данных нет: хук не настроен, нет сессий или сети. */
public struct ClaudeStatus: Equatable, Sendable {
    public let activity: ClaudeActivity?
    public let fiveHourLimit: UsageLimit?
    public let weeklyLimit: UsageLimit?
    public let context: ContextUsage?
    /** Компонент «Claude Code» на status.claude.com — не общий статус страницы. */
    public let service: ServiceStatus?

    public init(
        activity: ClaudeActivity?,
        fiveHourLimit: UsageLimit?,
        weeklyLimit: UsageLimit?,
        context: ContextUsage?,
        service: ServiceStatus?
    ) {
        self.activity = activity
        self.fiveHourLimit = fiveHourLimit
        self.weeklyLimit = weeklyLimit
        self.context = context
        self.service = service
    }
}

/** Состояние сессии Claude Code; порядок — по срочности для человека у экрана. */
public enum SessionState: Int, Comparable, Sendable {
    case working
    case waiting
    case attention

    public static func < (lhs: SessionState, rhs: SessionState) -> Bool { lhs.rawValue < rhs.rawValue }
}

/** Самая срочная из живых сессий и сколько ещё сессий открыто. */
public struct ClaudeActivity: Equatable, Sendable {
    public let state: SessionState
    public let project: String?
    public let otherSessions: Int

    public init(state: SessionState, project: String?, otherSessions: Int) {
        self.state = state
        self.project = project
        self.otherSessions = otherSessions
    }
}

/** Окно лимита подписки (5 часов или неделя), как в /usage. */
public struct UsageLimit: Equatable, Sendable {
    public let usedPercent: Int
    public let resetsAt: Date

    public init(usedPercent: Int, resetsAt: Date) {
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }
}

public struct ContextUsage: Equatable, Sendable {
    public let usedPercent: Int
    public let model: String?

    public init(usedPercent: Int, model: String?) {
        self.usedPercent = usedPercent
        self.model = model
    }
}

/** Статусы компонента на Statuspage. */
public enum ServiceLevel: Equatable, Sendable {
    case operational
    case maintenance
    case degraded
    case partialOutage
    case majorOutage
}

public struct ServiceStatus: Equatable, Sendable {
    public let level: ServiceLevel
    /** Нерешённый инцидент, затрагивающий Claude Code, если он есть. */
    public let incident: String?
}

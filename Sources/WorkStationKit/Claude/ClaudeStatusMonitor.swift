import Foundation

private let serviceRefreshInterval: TimeInterval = 5 * 60
// Сбой сети — не повод сразу стирать статус сервиса, но через полчаса он уже недостоверен
private let serviceStaleAfter: TimeInterval = 30 * 60

/**
 * Собирает ClaudeStatus: состояние сессий, лимиты и контекст — из файлов, которые пишут хуки и statusLine Claude Code
 * (ClaudeHooks) и хуки Codex (CodexHooks), статус Claude Code — со status.claude.com; его обновляет в фоне и кэширует.
 */
public actor ClaudeStatusMonitor {
    private let claudeDirectory: URL
    private let codexDirectory: URL?
    private let serviceClient: ClaudeServiceClient
    private let now: @Sendable () -> Date
    private let log: @Sendable (String) -> Void
    private var service: (value: ServiceStatus, loadedAt: Date)?
    private var serviceRequestedAt: Date?
    private var lastServiceError: String?

    public init(
        claudeDirectory: URL = AppPaths().claudeFiles.claudeDirectory,
        codexDirectory: URL? = nil,
        serviceClient: ClaudeServiceClient = ClaudeServiceClient(),
        now: @escaping @Sendable () -> Date = { Date() },
        log: @escaping @Sendable (String) -> Void
    ) {
        self.claudeDirectory = claudeDirectory
        self.codexDirectory = codexDirectory
        self.serviceClient = serviceClient
        self.now = now
        self.log = log
    }

    /** Быстрый: статус сервиса обновляется в фоне, а здесь берётся последний полученный. */
    public func current() -> ClaudeStatus {
        let date = now()
        let files = ClaudeFiles(claudeDirectory: claudeDirectory)
        // Без хуков Claude Code карточки нет — и status.claude.com незачем знать про этот Mac
        if files.isIntegrationUsed, serviceRequestedAt.map({ date.timeIntervalSince($0) >= serviceRefreshInterval }) ?? true {
            serviceRequestedAt = date
            Task { await refreshService() }
        }
        let codexFiles = codexDirectory.map { ClaudeFiles(claudeDirectory: $0) }
        let snapshots = AgentSnapshots(
            claude: readStatusLineSnapshots(in: files.statusLineDirectory),
            codex: codexFiles.map { readStatusLineSnapshots(in: $0.statusLineDirectory) } ?? []
        )
        let records = readSessionRecords(in: files.sessionsDirectory, agent: .claude)
            + (codexFiles.map { readSessionRecords(in: $0.sessionsDirectory, agent: .codex) } ?? [])
        let summary = summarizeSessions(records, now: date)
        return ClaudeStatus(
            activity: summary.map { withFocusLimits($0, snapshots: snapshots, now: date) },
            // Карточка — про подписку Claude: лимиты Codex у острова в фокусе, а не здесь
            fiveHourLimit: snapshots.fiveHourLimit(.claude, now: date),
            weeklyLimit: snapshots.weeklyLimit(.claude, now: date),
            // Контекст — свойство сессии: той, что показана в карточке; без живых сессий его нет
            context: summary.flatMap { snapshots.context(of: $0.sessionId, agent: $0.activity.agent) },
            service: service.flatMap { date.timeIntervalSince($0.loadedAt) < serviceStaleAfter ? $0.value : nil }
        )
    }

    /** Острову — лимит 5 часов агента сессии в фокусе и контекст именно этой сессии. */
    private func withFocusLimits(_ summary: SessionSummary, snapshots: AgentSnapshots, now: Date) -> ClaudeActivity {
        let activity = summary.activity
        guard let focus = activity.focus else { return activity }
        let limited = focus.with(
            fiveHourLimit: snapshots.fiveHourLimit(focus.agent, now: now),
            context: snapshots.context(of: summary.focusSessionId, agent: focus.agent)
        )
        return ClaudeActivity(
            state: activity.state, project: activity.project, otherSessions: activity.otherSessions, focus: limited,
            lastFinishedAt: activity.lastFinishedAt, agent: activity.agent, lastFinishedAgent: activity.lastFinishedAgent
        )
    }

    public func refreshService() async {
        serviceRequestedAt = now()
        do {
            service = (try await serviceClient.loadStatus(), now())
            lastServiceError = nil
        } catch {
            // Пока сеть лежит, ошибка повторяется каждые 5 минут — пишем только смену
            let message = error.localizedDescription
            if message != lastServiceError { log("Claude: \(message)") }
            lastServiceError = message
        }
    }
}

/** Снимки лимитов и контекста по агентам: у Claude Code и Codex подписки разные. */
private struct AgentSnapshots {
    let claude: [SessionSnapshot]
    let codex: [SessionSnapshot]

    func of(_ agent: AgentKind) -> [SessionSnapshot] { agent == .claude ? claude : codex }

    /** Лимиты общие для аккаунта — из самого свежего снимка, где они есть. */
    func fiveHourLimit(_ agent: AgentKind, now: Date) -> UsageLimit? {
        of(agent).lazy.compactMap { $0.snapshot.fiveHourLimit(now: now) }.first
    }

    func weeklyLimit(_ agent: AgentKind, now: Date) -> UsageLimit? {
        of(agent).lazy.compactMap { $0.snapshot.weeklyLimit(now: now) }.first
    }

    func context(of sessionId: String, agent: AgentKind) -> ContextUsage? {
        of(agent).first { $0.sessionId == sessionId }?.snapshot.context
    }
}

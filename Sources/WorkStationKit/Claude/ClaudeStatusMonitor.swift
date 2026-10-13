import Foundation

private let serviceRefreshInterval: TimeInterval = 5 * 60
// Сбой сети — не повод сразу стирать статус сервиса, но через полчаса он уже недостоверен
private let serviceStaleAfter: TimeInterval = 30 * 60

/**
 * Собирает ClaudeStatus: состояние сессий, лимиты и контекст — из файлов, которые пишут хуки и statusLine Claude Code
 * (ClaudeHooks), статус Claude Code — со status.claude.com; его обновляет в фоне и кэширует.
 */
public actor ClaudeStatusMonitor {
    private let claudeDirectory: URL
    private let serviceClient: ClaudeServiceClient
    private let now: @Sendable () -> Date
    private let log: @Sendable (String) -> Void
    private var service: (value: ServiceStatus, loadedAt: Date)?
    private var serviceRequestedAt: Date?
    private var lastServiceError: String?

    public init(
        claudeDirectory: URL = AppPaths().claudeFiles.claudeDirectory,
        serviceClient: ClaudeServiceClient = ClaudeServiceClient(),
        now: @escaping @Sendable () -> Date = { Date() },
        log: @escaping @Sendable (String) -> Void
    ) {
        self.claudeDirectory = claudeDirectory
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
        let snapshots = readStatusLineSnapshots(in: files.statusLineDirectory)
        let summary = summarizeSessions(readSessionRecords(in: files.sessionsDirectory), now: date)
        return ClaudeStatus(
            activity: summary?.activity,
            // Лимиты общие для аккаунта — берём из самого свежего снимка, где они есть
            fiveHourLimit: snapshots.lazy.compactMap { $0.snapshot.fiveHourLimit(now: date) }.first,
            weeklyLimit: snapshots.lazy.compactMap { $0.snapshot.weeklyLimit(now: date) }.first,
            // Контекст — свойство сессии: той, что показана в карточке; без живых сессий его нет
            context: summary.flatMap { summary in snapshots.first { $0.sessionId == summary.sessionId }?.snapshot.context },
            service: service.flatMap { date.timeIntervalSince($0.loadedAt) < serviceStaleAfter ? $0.value : nil }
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

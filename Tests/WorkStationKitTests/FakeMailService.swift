import Foundation
@testable import WorkStationKit

/** Почта в памяти: ответы задаёт тест, запросы считаются. Поток событий по умолчанию не подключается. */
final class FakeMailService: MailService, @unchecked Sendable {
    enum Call: Hashable { case summary, preview, subscribe, stream }

    private let lock = NSLock()
    private var summaryHandler: () throws -> InboxSummary = { throw MailError.network("нет сети") }
    private var previewHandler: () throws -> String? = { nil }
    private var subscribeHandler: () throws -> String = { throw MailError.network("нет сети") }
    private var streamHandler: (@escaping @Sendable () async -> Void) async throws -> Void = { _ in throw MailError.network("нет сети") }
    private var counts: [Call: Int] = [:]

    func respond(unread count: Int, newest: InboxItem? = nil) {
        respond { InboxSummary(unreadCount: count, newest: newest) }
    }

    func respond(_ handler: @escaping () throws -> InboxSummary) {
        lock.withLock { summaryHandler = handler }
    }

    func fail(_ error: MailError) {
        respond { throw error }
    }

    func preview(_ handler: @escaping () throws -> String?) {
        lock.withLock { previewHandler = handler }
    }

    func subscription(_ handler: @escaping () throws -> String) {
        lock.withLock { subscribeHandler = handler }
    }

    func stream(_ handler: @escaping (@escaping @Sendable () async -> Void) async throws -> Void) {
        lock.withLock { streamHandler = handler }
    }

    func calls(_ call: Call) -> Int {
        lock.withLock { counts[call, default: 0] }
    }

    func inboxSummary(_ settings: MailSettings, password: String, excluding rules: MailFilterRules) async throws -> InboxSummary {
        try record(.summary) { summaryHandler }()
    }

    func preview(itemId: String, _ settings: MailSettings, password: String) async throws -> String? {
        try record(.preview) { previewHandler }()
    }

    func subscribe(_ settings: MailSettings, password: String) async throws -> String {
        try record(.subscribe) { subscribeHandler }()
    }

    func streamChanges(
        subscriptionId: String,
        _ settings: MailSettings,
        password: String,
        onChange: @escaping @Sendable () async -> Void
    ) async throws {
        try await record(.stream) { streamHandler }(onChange)
    }

    private func record<Handler>(_ call: Call, _ handler: () -> Handler) -> Handler {
        lock.withLock {
            counts[call, default: 0] += 1
            return handler()
        }
    }
}

/** Ждёт, пока фоновая задача (поток событий) сделает своё; дольше секунды — значит, не сделала. */
func waitUntil(timeout: TimeInterval = 1, _ condition: () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    throw WaitTimeout()
}

private struct WaitTimeout: Error, CustomStringConvertible {
    var description: String { "условие не выполнилось за отведённое время" }
}

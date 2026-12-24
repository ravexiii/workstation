import XCTest
@testable import WorkStationKit

/** Новое письмо и поток событий «Входящих». */
final class MailMonitorPushTests: XCTestCase {
    private let settings = MailSettings(serverUrl: URL(string: "https://mail.example/")!, login: "me")
    private let passwords = MemoryTokenStore()
    private let service = FakeMailService()
    private let clock = TestClock()
    private var paths: AppPaths!
    private lazy var monitor = makeMonitor()

    override func setUpWithError() throws {
        paths = AppPaths(home: try temporaryDirectory())
        try passwords.save("secret", account: mailPasswordAccount(settings))
        try saveMailSettings(settings, paths: paths)
    }

    func testFirstLookIsStartingPointNotNewMail() async {
        service.respond(unread: 1, newest: item("a", minutesFromStart: 0))

        _ = await monitor.refresh()

        let newMail = await monitor.takeNewMail()
        XCTAssertNil(newMail)
    }

    func testPreviewStartsWithUnreadHeaderWithoutNotificationAndClearsWhenRead() async {
        service.respond(unread: 1, newest: item("a", minutesFromStart: 0))
        _ = await monitor.refresh()
        let first = await monitor.inboxPreview
        XCTAssertEqual(first?.subject, "Отчёт a")
        XCTAssertEqual(first?.link, settings.messageLink(itemId: "a"))
        XCTAssertNil(first?.preview)
        XCTAssertEqual(service.calls(.preview), 0)
        service.respond(unread: 0)
        _ = await monitor.refresh()
        let empty = await monitor.inboxPreview
        XCTAssertNil(empty)
    }

    func testSameSubjectAndDateStillOpenDistinctMessagesWithoutFetchingBodies() async throws {
        func unread(_ id: String) -> InboxItem {
            InboxItem(id: id, sender: "Автор", subject: "Тема", receivedAt: date(minutes: 1))
        }
        service.respond(unread: 2, newest: unread("AAMk+/A="))
        _ = await monitor.refresh()
        let first = await monitor.inboxPreview
        service.respond(unread: 1, newest: unread("AAMk+/B="))
        _ = await monitor.refresh()
        let next = await monitor.inboxPreview
        XCTAssertEqual(first?.link, try XCTUnwrap(settings.messageLink(itemId: "AAMk+/A=")))
        XCTAssertEqual(next?.link, try XCTUnwrap(settings.messageLink(itemId: "AAMk+/B=")))
        XCTAssertNotEqual(first, next)
        XCTAssertEqual(service.calls(.preview), 0)
    }

    func testExchange2010RetainsPreviewWithoutAnInvalidLink() async {
        var legacy = item("a", minutesFromStart: 0)
        legacy.supportsOwaItemId = false
        service.respond(unread: 1, newest: legacy)
        _ = await monitor.refresh()
        let first = await monitor.inboxPreview
        XCTAssertEqual(first?.subject, "Отчёт a")
        XCTAssertNil(first?.link)
        XCTAssertEqual(service.calls(.preview), 0)
    }

    func testPreviewIsNotSharedBetweenAccounts() async throws {
        service.respond(unread: 1, newest: item("a", minutesFromStart: 0))
        _ = await monitor.refresh()
        try saveMailSettings(MailSettings(serverUrl: settings.serverUrl, login: "another"), paths: paths)
        let preview = await monitor.inboxPreview
        XCTAssertNil(preview)
    }

    func testChangingAccountDropsQueuedNotificationAndStopsOldStreamEvenWithoutNewPassword() async throws {
        let stopped = CallCounter()
        service.subscription { "old" }
        service.stream { _ in
            defer { stopped.increment() }
            try await Task.sleep(for: .seconds(60))
        }
        service.respond(unread: 1, newest: item("a", minutesFromStart: 0))
        _ = await monitor.refresh()
        try await waitUntil { self.service.calls(.stream) == 1 }
        service.respond(unread: 2, newest: item("b", minutesFromStart: 1))
        _ = await monitor.refresh()
        try saveMailSettings(MailSettings(serverUrl: settings.serverUrl, login: "another"), paths: paths)
        let pending = await monitor.takeNewMail()
        XCTAssertNil(pending)
        let status = await monitor.refresh()
        XCTAssertEqual(status, .loginRequired)
        try await waitUntil { stopped.value == 1 }
        XCTAssertEqual(service.calls(.stream), 1)
    }

    func testShowsMailThatArrivedAfterLastLookOnce() async {
        service.respond(unread: 1, newest: item("a", minutesFromStart: 0))
        _ = await monitor.refresh()
        service.respond(unread: 2, newest: item("b", minutesFromStart: 1))
        service.preview { "Коллеги, добрый день!" }

        _ = await monitor.refresh()

        let newMail = await monitor.takeNewMail()
        let again = await monitor.takeNewMail()
        XCTAssertEqual(newMail, NewMail(sender: "Иванов Пётр", subject: "Отчёт b", receivedAt: date(minutes: 1),
                                       preview: "Коллеги, добрый день!", link: settings.messageLink(itemId: "b")))
        XCTAssertNil(again)
        let preview = await monitor.inboxPreview
        XCTAssertEqual(preview, newMail)
    }

    func testShowsMailArrivingIntoEmptyInbox() async {
        service.respond(unread: 0)
        _ = await monitor.refresh()
        service.respond(unread: 1, newest: item("b", minutesFromStart: 1))

        _ = await monitor.refresh()

        let newMail = await monitor.takeNewMail()
        XCTAssertEqual(newMail?.subject, "Отчёт b")
    }

    func testShowsFirstMailEvenIfMacClockIsAheadOfMailServer() async {
        service.respond(unread: 0)
        _ = await monitor.refresh()
        // Часы Mac спешат на 2 минуты: письмо пришло «раньше» запуска
        service.respond(unread: 1, newest: item("b", minutesFromStart: -2))

        _ = await monitor.refresh()

        let newMail = await monitor.takeNewMail()
        XCTAssertNotNil(newMail)
    }

    func testReadingNewestMailIsNotNewMail() async {
        service.respond(unread: 2, newest: item("b", minutesFromStart: 1))
        _ = await monitor.refresh()
        service.respond(unread: 1, newest: item("a", minutesFromStart: 0))

        _ = await monitor.refresh()

        let newMail = await monitor.takeNewMail()
        XCTAssertNil(newMail)
    }

    func testShowsNewMailWithoutTextWhenTextIsUnavailable() async {
        service.respond(unread: 1, newest: item("a", minutesFromStart: 0))
        _ = await monitor.refresh()
        service.respond(unread: 2, newest: item("b", minutesFromStart: 1))
        service.preview { throw MailError.network("нет сети") }

        _ = await monitor.refresh()

        let newMail = await monitor.takeNewMail()
        XCTAssertNotNil(newMail)
        XCTAssertNil(newMail?.preview)
        XCTAssertEqual(newMail?.link, settings.messageLink(itemId: "b"))
    }

    func testInboxEventAsksToRereadMail() async throws {
        service.respond(unread: 1)
        service.subscription { "subscription-1" }
        service.stream { onChange in
            await onChange()
            try await Task.sleep(for: .seconds(3600))
        }

        _ = await monitor.refresh()

        let monitor = monitor
        try await waitUntil { await monitor.takeChange() }
    }

    func testRejectedPasswordOnEventStreamBlocksMail() async throws {
        service.respond(unread: 1)
        service.subscription { throw MailError.loginRejected }
        _ = await monitor.refresh()

        let paths = paths!
        try await waitUntil { isMailSetupNeeded(paths: paths) }
        let status = await monitor.refresh()

        XCTAssertEqual(status, .loginRequired)
        XCTAssertEqual(service.calls(.summary), 1)
        XCTAssertEqual(service.calls(.subscribe), 1)
    }

    func testDoesNotOpenEventStreamWithRejectedPassword() async throws {
        service.fail(.loginRejected)

        _ = await monitor.refresh()
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(service.calls(.subscribe), 0)
    }

    private func item(_ id: String, minutesFromStart minutes: Double) -> InboxItem {
        InboxItem(id: id, sender: "Иванов Пётр", subject: "Отчёт \(id)", receivedAt: date(minutes: minutes))
    }

    private func date(minutes: Double) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60)
    }

    private func makeMonitor() -> MailMonitor {
        let clock = clock
        return MailMonitor(paths: paths, passwords: passwords, service: service, now: { clock.now }, log: { _ in })
    }
}

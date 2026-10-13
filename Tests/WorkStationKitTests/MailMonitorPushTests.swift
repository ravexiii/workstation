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

    func testShowsMailThatArrivedAfterLastLookOnce() async {
        service.respond(unread: 1, newest: item("a", minutesFromStart: 0))
        _ = await monitor.refresh()
        service.respond(unread: 2, newest: item("b", minutesFromStart: 1))
        service.preview { "Коллеги, добрый день!" }

        _ = await monitor.refresh()

        let newMail = await monitor.takeNewMail()
        let again = await monitor.takeNewMail()
        XCTAssertEqual(newMail, NewMail(sender: "Иванов Пётр", subject: "Отчёт b", receivedAt: date(minutes: 1), preview: "Коллеги, добрый день!"))
        XCTAssertNil(again)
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

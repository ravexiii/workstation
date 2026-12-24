import XCTest
@testable import WorkStationKit

final class MailMonitorTests: XCTestCase {
    private let settings = MailSettings(serverUrl: URL(string: "https://mail.example/")!, login: "me")
    private let passwords = MemoryTokenStore()
    private let service = FakeMailService()
    private let clock = TestClock()
    private var paths: AppPaths!

    override func setUpWithError() throws {
        paths = AppPaths(home: try temporaryDirectory())
        try passwords.save("secret", account: mailPasswordAccount(settings))
        try saveMailSettings(settings, paths: paths)
    }

    func testShowsNothingWhenMailIsNotSetUp() async throws {
        try removeMailSettings(paths: paths)
        service.respond(unread: 3)

        let status = await makeMonitor().refresh()

        XCTAssertNil(status)
        XCTAssertEqual(service.calls(.summary), 0)
    }

    func testCountsUnreadMail() async {
        service.respond(unread: 3)

        let status = await makeMonitor().refresh()

        XCTAssertEqual(status, .unread(3))
    }

    func testStopsTryingRejectedPasswordSoDomainAccountIsNotLocked() async {
        service.fail(.loginRejected)
        let monitor = makeMonitor()

        let first = await monitor.refresh()
        let second = await monitor.refresh()
        let afterRestart = await makeMonitor().refresh()

        XCTAssertEqual([first, second, afterRestart], [.loginRequired, .loginRequired, .loginRequired])
        XCTAssertEqual(service.calls(.summary), 1)
        XCTAssertEqual(service.calls(.subscribe), 0)
    }

    func testTriesAgainAfterMailSetup() async throws {
        service.fail(.loginRejected)
        let monitor = makeMonitor()
        _ = await monitor.refresh()

        try runMailSetup()
        service.respond(unread: 2)

        let status = await monitor.refresh()
        XCTAssertEqual(status, .unread(2))
    }

    func testStopsTryingRejectedPasswordEvenIfFlagCannotBeSaved() async throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: paths.supportDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: paths.supportDirectory.path) }
        service.fail(.loginRejected)
        let monitor = makeMonitor()

        let first = await monitor.refresh()
        let second = await monitor.refresh()

        XCTAssertFalse(isMailSetupNeeded(paths: paths))
        XCTAssertEqual([first, second], [.loginRequired, .loginRequired])
        XCTAssertEqual(service.calls(.summary), 1)
    }

    func testRejectionOfOldPasswordDoesNotBlockOneSavedDuringRequest() async {
        let paths = paths!
        let settings = settings
        // mail-setup сохраняет новый пароль, пока агент ждёт ответа на старый
        service.respond {
            try saveMailSettings(settings, paths: paths)
            throw MailError.loginRejected
        }
        let monitor = makeMonitor()
        _ = await monitor.refresh()
        service.respond(unread: 5)

        let status = await monitor.refresh()

        XCTAssertFalse(isMailSetupNeeded(paths: paths))
        XCTAssertEqual(status, .unread(5))
    }

    func testDoesNotSendPasswordToServerItWasNotEnteredFor() async throws {
        let moved = MailSettings(serverUrl: URL(string: "https://mail.attacker.example/")!, login: settings.login)
        try saveMailSettings(moved, paths: paths)
        service.respond(unread: 3)

        let status = await makeMonitor().refresh()

        XCTAssertEqual(status, .loginRequired)
        XCTAssertEqual(service.calls(.summary), 0)
    }

    func testDoesNotUsePasswordSavedWithoutServerEvenIfAddressChanged() async throws {
        try passwords.delete(account: mailPasswordAccount(settings))
        try passwords.save("secret", account: settings.login)
        let moved = MailSettings(serverUrl: URL(string: "https://mail.attacker.example/")!, login: settings.login)
        try saveMailSettings(moved, paths: paths)
        service.respond(unread: 3)

        let status = await makeMonitor().refresh()

        XCTAssertEqual(status, .loginRequired)
        XCTAssertEqual(service.calls(.summary), 0)
        XCTAssertNil(try passwords.load(account: mailPasswordAccount(moved)))
    }

    func testReadsKeychainOnceWhileMailSettingsStayTheSame() async throws {
        service.respond(unread: 3)
        let monitor = makeMonitor()

        _ = await monitor.refresh()
        _ = await monitor.refresh()
        XCTAssertEqual(passwords.loadCount, 1)

        try runMailSetup()
        _ = await monitor.refresh()
        XCTAssertEqual(passwords.loadCount, 2, "новый mail.json — пароль читается заново")
    }

    func testAsksForLoginWhenPasswordIsMissing() async throws {
        try passwords.delete(account: mailPasswordAccount(settings))
        service.respond(unread: 3)

        let status = await makeMonitor().refresh()

        XCTAssertEqual(status, .loginRequired)
        XCTAssertEqual(service.calls(.summary), 0)
    }

    func testStopsAskingKeychainThatRefusedPassword() async {
        let keychain = FailingTokenStore(status: errSecAuthFailed)
        service.respond(unread: 3)
        let monitor = makeMonitor(passwords: keychain)

        let first = await monitor.refresh()
        let second = await monitor.refresh()

        XCTAssertEqual([first, second], [.loginRequired, .loginRequired])
        XCTAssertEqual(keychain.loadCount, 1)
        XCTAssertTrue(isMailSetupNeeded(paths: paths))
        XCTAssertEqual(service.calls(.summary), 0)
    }

    func testRetriesLockedKeychainWithoutMailSetup() async {
        service.respond(unread: 3)

        let status = await makeMonitor(passwords: FailingTokenStore(status: errSecInteractionNotAllowed)).refresh()

        XCTAssertEqual(status, .unavailable)
        XCTAssertFalse(isMailSetupNeeded(paths: paths))
        XCTAssertEqual(service.calls(.summary), 0)
    }

    func testStopsAfterSecondUnconfirmedLoginInARow() async {
        service.fail(.loginUnconfirmed("соединение сброшено"))
        let monitor = makeMonitor()

        let first = await monitor.refresh()
        let second = await monitor.refresh()
        let third = await monitor.refresh()

        XCTAssertEqual([first, second, third], [.unavailable, .loginRequired, .loginRequired])
        XCTAssertEqual(service.calls(.summary), 2)
        XCTAssertTrue(isMailSetupNeeded(paths: paths))
    }

    func testUnconfirmedLoginDuringMailSetupDoesNotCountAgainstNewPassword() async {
        let paths = paths!
        let settings = settings
        service.respond {
            try saveMailSettings(settings, paths: paths)
            throw MailError.loginUnconfirmed("соединение сброшено")
        }
        let monitor = makeMonitor()
        _ = await monitor.refresh()
        service.fail(.loginUnconfirmed("соединение сброшено"))

        let status = await monitor.refresh()

        XCTAssertEqual(status, .unavailable)
        XCTAssertFalse(isMailSetupNeeded(paths: paths))
    }

    func testNewLoginStartsUnconfirmedCountAfresh() async throws {
        service.fail(.loginUnconfirmed("соединение сброшено"))
        let monitor = makeMonitor()
        _ = await monitor.refresh()

        try await Task.sleep(for: .milliseconds(20))
        try runMailSetup()
        let status = await monitor.refresh()

        XCTAssertEqual(status, .unavailable)
        XCTAssertFalse(isMailSetupNeeded(paths: paths))
    }

    func testSuccessForgetsEarlierUnconfirmedLogin() async {
        let monitor = makeMonitor()
        service.fail(.loginUnconfirmed("соединение сброшено"))
        _ = await monitor.refresh()
        service.respond(unread: 6)
        _ = await monitor.refresh()
        service.fail(.loginUnconfirmed("соединение сброшено"))

        let third = await monitor.refresh()

        XCTAssertEqual(third, .unread(6))
        XCTAssertFalse(isMailSetupNeeded(paths: paths))
    }

    func testKeepsLastCountThroughShortOutageThenGivesUp() async {
        let monitor = makeMonitor()
        service.respond(unread: 4)
        _ = await monitor.refresh()
        service.fail(.network("нет сети"))

        clock.advance(by: 5 * 60)
        let duringOutage = await monitor.refresh()
        clock.advance(by: 10 * 60)
        let afterOutage = await monitor.refresh()

        XCTAssertEqual(duringOutage, .unread(4))
        XCTAssertEqual(afterOutage, .unavailable)
    }

    private func makeMonitor(passwords: TokenStore? = nil) -> MailMonitor {
        let clock = clock
        return MailMonitor(paths: paths, passwords: passwords ?? self.passwords, service: service, now: { clock.now }, log: { _ in })
    }

    /** Как mail-setup: mail.json переписывается, флаг снимается. */
    private func runMailSetup() throws {
        try saveMailSettings(settings, paths: paths)
        try clearMailSetupNeeded(paths: paths)
    }
}

/** Связка ключей в памяти: тесты не трогают настоящую. */
final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var secrets: [String: String] = [:]
    private var loads = 0

    var loadCount: Int { lock.withLock { loads } }

    func load(account: String) throws -> String? {
        lock.withLock {
            loads += 1
            return secrets[account]
        }
    }
    func contains(account: String) -> Bool { lock.withLock { secrets[account] != nil } }
    func save(_ token: String, account: String, committing: () throws -> Void) throws -> Bool {
        try committing()
        lock.withLock { secrets[account] = token }
        return true
    }
    func delete(account: String) throws { _ = lock.withLock { secrets.removeValue(forKey: account) } }
    func accounts() throws -> [String] { lock.withLock { secrets.keys.sorted() } }
}

/** Связка ключей, которая не отдаёт пароль: «Запретить» в вопросе macOS (errSecAuthFailed) или заблокирована. */
final class FailingTokenStore: TokenStore, @unchecked Sendable {
    private let status: OSStatus
    private let lock = NSLock()
    private var loads = 0

    init(status: OSStatus) {
        self.status = status
    }

    var loadCount: Int { lock.withLock { loads } }

    func load(account: String) throws -> String? {
        lock.withLock { loads += 1 }
        throw TokenStoreError.keychain(status)
    }

    func contains(account: String) -> Bool { true }
    func save(_ token: String, account: String, committing: () throws -> Void) throws -> Bool {
        try committing()
        return true
    }
    func delete(account: String) throws {}
    func accounts() throws -> [String] { throw TokenStoreError.keychain(status) }
}

final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }

    func increment() {
        lock.withLock { count += 1 }
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1_800_000_000)

    var now: Date { lock.withLock { date } }

    func advance(by interval: TimeInterval) {
        lock.withLock { date += interval }
    }
}

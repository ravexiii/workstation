import XCTest
@testable import WorkStationKit

final class JiraLoginTests: XCTestCase {
    private let old = BoardSettings(baseUrl: URL(string: "https://jira.example.com:8443/")!, boardId: 1, quickFilterIds: [])
    private let new = BoardSettings(baseUrl: URL(string: "https://jira.other.com/")!, boardId: 2, quickFilterIds: [])
    private let tokens = MemoryTokenStore()
    private var paths: AppPaths!

    override func setUpWithError() throws {
        paths = AppPaths(home: try temporaryDirectory())
        try saveBoardSettings(old, paths: paths)
        try tokens.save("old", account: tokenAccount(old))
        try tokens.save("older", account: legacyTokenAccount(old))
    }

    func testForgetsTokensOfPreviousServers() throws {
        XCTAssertTrue(try saveJiraLogin(new, token: "new", paths: paths, tokens: tokens))

        XCTAssertEqual(try loadBoardSettings(paths: paths), new)
        XCTAssertEqual(try tokens.accounts(), [tokenAccount(new)])
        XCTAssertEqual(try tokens.load(account: tokenAccount(new)), "new")
    }

    func testKeepsSavedTokenWhenNotEntered() throws {
        let otherBoard = BoardSettings(baseUrl: old.baseUrl, boardId: 5, quickFilterIds: [])

        XCTAssertTrue(try saveJiraLogin(otherBoard, token: nil, paths: paths, tokens: tokens))

        XCTAssertEqual(try tokens.accounts(), [tokenAccount(old)])
        XCTAssertEqual(try tokens.load(account: tokenAccount(old)), "old")
    }

    func testFailedConfigWriteLeavesNoNewToken() throws {
        let items = TestKeychainItems()
        let store = KeychainTokenStore(items: items)
        try store.save("original", account: tokenAccount(old))
        try FileManager.default.removeItem(at: paths.configFile)
        try FileManager.default.createDirectory(at: paths.configFile, withIntermediateDirectories: false)

        XCTAssertThrowsError(try saveJiraLogin(new, token: "fresh", paths: paths, tokens: store))
        XCTAssertEqual(items.values, [tokenAccount(old): "original"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: paths.supportDirectory.path), ["config.json"])

        // Та же учётка при замене токена. Ошибка записи не должна заменить рабочий секрет.
        XCTAssertThrowsError(try saveJiraLogin(old, token: "replacement", paths: paths, tokens: store))
        XCTAssertEqual(items.values, [tokenAccount(old): "original"])
    }

    func testReplacingTokenRetainsPreviousUntilCommit() throws {
        let items = TestKeychainItems()
        let store = KeychainTokenStore(items: items)
        let account = tokenAccount(old)
        try store.save("original", account: account)
        try store.save("fresh", account: account) {
            XCTAssertEqual(Set(items.values.values), ["original", "fresh"])
        }
        XCTAssertEqual(items.values, [account: "fresh"])
        XCTAssertEqual(items.readCount, 0, "Замена не должна читать прежнее значение")
    }

    func testMoveAndAddFailuresPreserveLoginAndBoard() throws {
        for failure in [TestKeychainItems.Failure.move, .insert] {
            let items = TestKeychainItems()
            let store = KeychainTokenStore(items: items)
            try store.save("original", account: tokenAccount(old))
            items.failures = [failure]
            let other = BoardSettings(baseUrl: old.baseUrl, boardId: 8, quickFilterIds: [])
            XCTAssertThrowsError(try saveJiraLogin(other, token: "replacement", paths: paths, tokens: store))
            XCTAssertEqual(items.values, [tokenAccount(old): "original"])
            XCTAssertEqual(try loadBoardSettings(paths: paths), old)
        }
    }

    func testBackupIsReadableAfterFailedRollbackAndCanBeReplaced() throws {
        let items = TestKeychainItems()
        let account = tokenAccount(old)
        let store = KeychainTokenStore(items: items)
        try store.save("original", account: account)
        items.failures = [.insert, .move]
        XCTAssertThrowsError(try store.save("replacement", account: account)) { error in
            XCTAssertEqual(error as? TokenStoreError, .rollbackFailed)
        }
        XCTAssertNil(items.values[account])
        let restarted = KeychainTokenStore(items: items)
        XCTAssertTrue(restarted.contains(account: account))
        XCTAssertEqual(try restarted.load(account: account), "original")
        try restarted.deleteAll(except: account)
        XCTAssertEqual(try restarted.load(account: account), "original")
        try restarted.save("fresh", account: account)
        XCTAssertEqual(items.values, [account: "fresh"])
    }

    func testFailedBackupCleanupIsReportedWithoutRevertingNewLogin() throws {
        let items = TestKeychainItems()
        let store = KeychainTokenStore(items: items)
        try store.save("previous", account: tokenAccount(old))
        items.failures = [.delete]
        XCTAssertFalse(try saveJiraLogin(old, token: "current", paths: paths, tokens: store))
        XCTAssertEqual(try store.load(account: tokenAccount(old)), "current")
        try store.deleteAll()
        XCTAssertTrue(items.values.isEmpty)
    }

    func testCleanupFailureDoesNotLoseBoard() throws {
        let refusing = FailingTokenStore(status: errSecAuthFailed)

        XCTAssertFalse(try saveJiraLogin(new, token: "new", paths: paths, tokens: refusing))

        XCTAssertEqual(try loadBoardSettings(paths: paths), new)
    }
}

/** Операции Security подменены в памяти. Порядок сохранения и отката — рабочий код приложения. */
final class TestKeychainItems: KeychainItems, @unchecked Sendable {
    enum Failure: Error { case move, insert, delete, missing, duplicate }
    private(set) var values: [String: String] = [:]
    private(set) var readCount = 0
    var failures: [Failure] = []

    private func failIfRequested(_ step: Failure) throws {
        if failures.first == step { throw failures.removeFirst() }
    }

    func load(account: String) -> String? {
        readCount += 1
        return values[account]
    }

    func contains(account: String) -> Bool { values[account] != nil }
    func accounts() -> [String] { Array(values.keys) }

    func insert(_ token: String, account: String) throws {
        try failIfRequested(.insert)
        guard values[account] == nil else { throw Failure.duplicate }
        values[account] = token
    }

    func move(from: String, to: String) throws {
        try failIfRequested(.move)
        guard values[to] == nil else { throw Failure.duplicate }
        guard let value = values.removeValue(forKey: from) else { throw Failure.missing }
        values[to] = value
    }

    func delete(account: String) throws {
        try failIfRequested(.delete)
        values.removeValue(forKey: account)
    }
}

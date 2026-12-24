import XCTest
@testable import WorkStationKit

final class SetupTests: XCTestCase {

    func testWorkStationAgentRunsInsideInstalledApp() throws {
        let paths = AppPaths(home: URL(fileURLWithPath: "/Users/me"), product: .workStation)

        let plist = try PropertyListSerialization.propertyList(
            from: launchAgentPlist(label: paths.product.launchAgentLabel, arguments: agentArguments(paths), logFile: paths.logFile), format: nil
        ) as? [String: Any]

        XCTAssertEqual(plist?["Label"] as? String, "local.workstation")
        XCTAssertEqual(plist?["ProgramArguments"] as? [String], ["/Users/me/Applications/WorkStation.app/Contents/MacOS/workstation", "agent"])
        XCTAssertEqual(paths.supportDirectory.path, "/Users/me/Library/Application Support/WorkStation")
        XCTAssertEqual(paths.logFile.path, "/Users/me/Library/Logs/WorkStation.log")
        XCTAssertEqual(plist?["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plist?["Umask"] as? Int, 0o077)
        XCTAssertEqual(plist?["KeepAlive"] as? [String: Bool], ["SuccessfulExit": false])
        XCTAssertEqual(paths.launchAgentFile.path, "/Users/me/Library/LaunchAgents/local.workstation.plist")
    }

    func testLoadedButExitedAgentIsNotRunning() {
        // Так launchctl print описывает агент, который вышел по «Завершить»: загружен, но процесса нет
        let exited = "gui/501/local.workstation = {\n\tactive count = 0\n\tstate = not running\n\n\tjob state = exited\n\tlast exit code = 0\n}"
        let running = "gui/501/local.workstation = {\n\tactive count = 1\n\tstate = running\n\n\tpid = 10938\n\tjob state = running\n}"
        let nestedOnly = "gui/501/local.workstation = {\n\tstate = not running\n\tendpoints = {\n\t\tstate = running\n\t}\n}"

        XCTAssertFalse(isLaunchAgentRunning(printOutput: exited))
        XCTAssertTrue(isLaunchAgentRunning(printOutput: running))
        XCTAssertFalse(isLaunchAgentRunning(printOutput: nestedOnly))
        XCTAssertFalse(isLaunchAgentRunning(printOutput: ""))
    }

    func testSecondInstanceCannotTakeLcd() throws {
        let file = try temporaryDirectory().appendingPathComponent("workstation.lock")
        XCTAssertFalse(RunLock.isHeld(file: file))

        var lock: RunLock? = try RunLock(file: file)
        XCTAssertTrue(RunLock.isHeld(file: file))
        XCTAssertThrowsError(try RunLock(file: file)) { error in
            XCTAssertEqual(error as? RunLockError, .alreadyRunning)
        }

        withExtendedLifetime(lock) {}
        lock = nil
        XCTAssertFalse(RunLock.isHeld(file: file))
    }

    func testHomeFollowsHomeVariableLikeClaudeCode() {
        XCTAssertEqual(AppPaths.defaultHome(environment: ["HOME": "/tmp/home"]).path, "/tmp/home")
        XCTAssertEqual(AppPaths.defaultHome(environment: [:]), FileManager.default.homeDirectoryForCurrentUser)
    }

    func testToggleHidesAndShowsBoard() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        XCTAssertFalse(isBoardHidden(paths: paths))

        XCTAssertTrue(try toggleBoardHidden(paths: paths))
        XCTAssertTrue(isBoardHidden(paths: paths))

        XCTAssertFalse(try toggleBoardHidden(paths: paths))
        XCTAssertFalse(isBoardHidden(paths: paths))
    }

    func testRestrictSupportFilesProtectsExistingLogAndSkipsLinks() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        let fm = FileManager.default
        try fm.createDirectory(at: paths.logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: paths.logFile)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: paths.logFile.path)
        let link = paths.home.appendingPathComponent("target")
        try Data().write(to: link)
        try fm.setAttributes([.posixPermissions: 0o640], ofItemAtPath: link.path)
        try ensurePrivateDirectory(paths.supportDirectory)
        try fm.createSymbolicLink(at: paths.configFile, withDestinationURL: link)
        restrictSupportFiles(paths: paths)
        XCTAssertEqual(try fm.attributesOfItem(atPath: paths.logFile.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try fm.attributesOfItem(atPath: link.path)[.posixPermissions] as? Int, 0o640)
    }

    func testKeychainAccountSeparatesJiraPorts() throws {
        let explicit = try parseBoardUrl("https://jira.example.com:443/boards/1")
        let other = try parseBoardUrl("https://jira.example.com:8443/boards/1")
        XCTAssertEqual(tokenAccount(explicit), "jira.example.com")
        XCTAssertEqual(tokenAccount(other), "jira.example.com:8443")
        XCTAssertEqual(tokenAccount(other.with(deployment: .cloud).with(email: "me@example.com")), "jira.example.com:8443|me@example.com")
    }

    func testKeychainAccountIsJiraHost() {
        let board = BoardSettings(baseUrl: URL(string: "https://jira.example.com/jira/")!, boardId: 1, quickFilterIds: [])

        XCTAssertEqual(tokenAccount(board), "jira.example.com")
    }
}

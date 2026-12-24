import XCTest
@testable import WorkStationKit

final class LogFileTests: XCTestCase {
    private var paths: AppPaths!

    override func setUpWithError() throws {
        paths = AppPaths(home: try temporaryDirectory())
        try FileManager.default.createDirectory(at: paths.logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    func testKeepsLastWholeLinesAndOpenWriterContinues() throws {
        try Data("first\nsecond\nthird\n".utf8).write(to: paths.logFile)
        // Как launchd: файл открыт на дозапись до обрезки
        let descriptor = open(paths.logFile.path, O_WRONLY | O_APPEND)
        let writer = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)

        trimLog(paths: paths, maxBytes: 10, keptBytes: 9)
        try writer.write(contentsOf: Data("fourth\n".utf8))

        XCTAssertEqual(try String(contentsOf: paths.logFile, encoding: .utf8), "third\nfourth\n")
    }

    func testLeavesSmallLog() throws {
        try Data("first\n".utf8).write(to: paths.logFile)

        trimLog(paths: paths, maxBytes: 10, keptBytes: 5)

        XCTAssertEqual(try String(contentsOf: paths.logFile, encoding: .utf8), "first\n")
    }

    func testKeepsWholeLineAtExactTailBoundary() throws {
        try Data("first\nsecond\nthird\n".utf8).write(to: paths.logFile)
        trimLog(paths: paths, maxBytes: 14, keptBytes: 13)
        XCTAssertEqual(try String(contentsOf: paths.logFile, encoding: .utf8), "second\nthird\n")
    }

    func testFirstInstallCreatesPrivateLogAndReleasesLock() throws {
        try clearLog(paths: paths)
        XCTAssertEqual(try Data(contentsOf: paths.logFile), Data())
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: paths.logFile.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertFalse(RunLock.isHeld(file: paths.lockFile))
    }

    func testBusyAgentKeepsLogUntilStopped() throws {
        let old = Data("login\n".utf8)
        try old.write(to: paths.logFile)
        var lock: RunLock? = try RunLock(file: paths.lockFile)
        XCTAssertThrowsError(try clearLog(paths: paths, timeout: .zero)) { error in
            XCTAssertEqual(error as? RunLockError, .alreadyRunning)
        }
        XCTAssertEqual(try Data(contentsOf: paths.logFile), old)
        withExtendedLifetime(lock) {}
        lock = nil
        try clearLog(paths: paths)
        XCTAssertEqual(try Data(contentsOf: paths.logFile), Data())
    }

    func testClearsLogButNotLinkedFile() throws {
        try Data("login\n".utf8).write(to: paths.logFile)
        try clearLog(paths: paths)
        XCTAssertEqual(try Data(contentsOf: paths.logFile), Data())

        let target = paths.home.appendingPathComponent("target")
        try Data("mine".utf8).write(to: target)
        try FileManager.default.removeItem(at: paths.logFile)
        try FileManager.default.createSymbolicLink(at: paths.logFile, withDestinationURL: target)
        XCTAssertThrowsError(try clearLog(paths: paths)) { error in
            XCTAssertEqual(error as? LaunchAgentError, .cannotClearLog)
        }
        XCTAssertEqual(try Data(contentsOf: target), Data("mine".utf8))
    }

    func testClearRejectsHardLink() throws {
        let target = paths.home.appendingPathComponent("target")
        try Data("mine".utf8).write(to: target)
        try FileManager.default.linkItem(at: target, to: paths.logFile)
        XCTAssertThrowsError(try clearLog(paths: paths))
        XCTAssertEqual(try Data(contentsOf: target), Data("mine".utf8))
    }
}

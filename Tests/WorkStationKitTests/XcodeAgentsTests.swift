import XCTest
@testable import WorkStationKit

/** Агенты Xcode берут настройки из своей папки: хуки WorkStation должны оказаться и там. */
final class XcodeAgentsTests: XCTestCase {
    private var paths: AppPaths!

    override func setUpWithError() throws {
        paths = AppPaths(home: try temporaryDirectory())
    }

    func testTouchesOnlyAgentsXcodeAlreadyHas() throws {
        // Xcode есть, но его агентами ещё не пользовались — их папки он заведёт сам
        try FileManager.default.createDirectory(at: paths.xcodeAgentsDirectory, withIntermediateDirectories: true)

        XCTAssertEqual(connectXcodeClaude(paths: paths), .noAgent)
        XCTAssertEqual(connectXcodeCodex(paths: paths), .noAgent)

        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.xcodeClaudeConfigDirectory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.xcodeCodexDirectory.path))
        XCTAssertNil(xcodeAgentsSummary(paths: paths))
        XCTAssertNil(try disconnectXcodeClaude(paths: paths))
    }

    func testAddsClaudeHooksWithoutStatusLineKeepingXcodeSettings() throws {
        try writeXcodeClaudeSettings(#"{"model": "opus", "env": {"X": "1"}}"#)

        XCTAssertEqual(connectXcodeClaude(paths: paths), .connected)

        let settings = try XCTUnwrap(readAgentSettings(paths.xcodeClaudeSettingsFile))
        XCTAssertEqual(settings["model"] as? String, "opus")
        XCTAssertNotNil(settings["env"])
        XCTAssertNil(settings["statusLine"], "терминала у Xcode нет")
        XCTAssertTrue(hasClaudeIntegration(settings, binary: paths.installedBinary))
        XCTAssertTrue(isClaudeIntegrationConnected(paths: paths), "в ~/.claude хуков нет, но Xcode подключён")
        XCTAssertEqual(xcodeAgentsSummary(paths: paths), "Claude подключён")
    }

    func testCodexHooksGoNextToItsXcodeConfig() throws {
        try FileManager.default.createDirectory(at: paths.xcodeCodexDirectory, withIntermediateDirectories: true)

        XCTAssertEqual(connectXcodeCodex(paths: paths), .connected)

        XCTAssertTrue(readAgentSettings(paths.xcodeCodexHooksFile).map { hasCodexIntegration($0, binary: paths.installedBinary) } ?? false)
        XCTAssertTrue(isCodexIntegrationConnected(paths: paths))
        XCTAssertTrue(xcodeCodexTrustCommand(paths: paths).hasPrefix("CODEX_HOME='"))
    }

    func testBrokenXcodeSettingsAreReportedAndLeftAlone() throws {
        try writeXcodeClaudeSettings("{ это не JSON")

        guard case .failed = connectXcodeClaude(paths: paths) else { return XCTFail("сломанный файл — ошибка, а не «подключён»") }
        XCTAssertEqual(try String(contentsOf: paths.xcodeClaudeSettingsFile, encoding: .utf8), "{ это не JSON")
    }

    func testDisconnectRemovesOnlyOwnHooks() throws {
        try writeXcodeClaudeSettings(#"{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "~/bin/notify.sh"}]}]}}"#)
        XCTAssertEqual(connectXcodeClaude(paths: paths), .connected)

        XCTAssertNotNil(try disconnectXcodeClaude(paths: paths))

        let settings = try XCTUnwrap(readAgentSettings(paths.xcodeClaudeSettingsFile))
        XCTAssertFalse(hasClaudeIntegration(settings, binary: paths.installedBinary))
        let stop = (settings["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]]
        XCTAssertEqual(stop?.count, 1, "свой хук человека остался")
        XCTAssertFalse(isClaudeIntegrationConnected(paths: paths))
    }

    private func writeXcodeClaudeSettings(_ text: String) throws {
        try FileManager.default.createDirectory(at: paths.xcodeClaudeConfigDirectory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: paths.xcodeClaudeSettingsFile)
    }
}

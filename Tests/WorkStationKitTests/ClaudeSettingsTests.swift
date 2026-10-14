import XCTest
@testable import WorkStationKit

final class ClaudeSettingsTests: XCTestCase {
    private let binary = URL(fileURLWithPath: "/Users/me/Applications/WorkStation.app/Contents/MacOS/workstation")
    private let path = "'/Users/me/Applications/WorkStation.app/Contents/MacOS/workstation'"
    private var program: String { "[ ! -x \(path) ] || \(path)" }
    private let foreignHook: [String: Any] = ["matcher": "Bash", "hooks": [["type": "command", "command": "~/bin/lint.sh"]]]

    func testAddsHooksAndStatusLineKeepingEverythingElse() {
        let settings: [String: Any] = ["model": "opus", "hooks": ["PostToolUse": [foreignHook]]]

        let change = installingClaudeIntegration(into: settings, binary: binary, replaceStatusLine: false)

        XCTAssertEqual(change.settings["model"] as? String, "opus")
        XCTAssertEqual(commands(change.settings, "PostToolUse"), ["~/bin/lint.sh", "\(program) claude-hook tool-done"])
        XCTAssertEqual(commands(change.settings, "PermissionRequest"), ["\(program) claude-hook permission"])
        XCTAssertEqual(commands(change.settings, "SessionEnd"), ["\(program) claude-hook ended"])
        XCTAssertEqual(matchers(change.settings, "SessionStart"), ["startup|resume|clear"])
        XCTAssertEqual((change.settings["statusLine"] as? [String: Any])?["command"] as? String, "\(program) claude-statusline")
        XCTAssertFalse(change.keptForeignStatusLine)
    }

    func testReinstallReplacesOwnHooksWithoutDuplicates() {
        let once = installingClaudeIntegration(into: [:], binary: binary, replaceStatusLine: false).settings
        let twice = installingClaudeIntegration(into: once, binary: binary, replaceStatusLine: false).settings

        XCTAssertEqual(commands(twice, "UserPromptSubmit"), ["\(program) claude-hook working"])
        XCTAssertEqual(NSDictionary(dictionary: twice), NSDictionary(dictionary: once))
    }

    func testKeepsForeignStatusLineUnlessAskedToReplace() {
        let settings: [String: Any] = ["statusLine": ["type": "command", "command": "ccusage statusline"]]

        let kept = installingClaudeIntegration(into: settings, binary: binary, replaceStatusLine: false)
        let replaced = installingClaudeIntegration(into: settings, binary: binary, replaceStatusLine: true)

        XCTAssertTrue(kept.keptForeignStatusLine)
        XCTAssertEqual((kept.settings["statusLine"] as? [String: Any])?["command"] as? String, "ccusage statusline")
        XCTAssertEqual((replaced.settings["statusLine"] as? [String: Any])?["command"] as? String, "\(program) claude-statusline")
    }

    func testRemovalRestoresOriginalSettings() {
        let settings: [String: Any] = ["model": "opus", "hooks": ["PostToolUse": [foreignHook]]]
        let installed = installingClaudeIntegration(into: settings, binary: binary, replaceStatusLine: false).settings

        XCTAssertTrue(hasClaudeIntegration(installed, binary: binary))
        XCTAssertEqual(NSDictionary(dictionary: removingClaudeIntegration(from: installed, binary: binary)), NSDictionary(dictionary: settings))
        XCTAssertFalse(hasClaudeIntegration(settings, binary: binary))
        XCTAssertEqual(NSDictionary(dictionary: removingClaudeIntegration(from: ["hooks": [:]], binary: binary)), NSDictionary(dictionary: ["hooks": [:]]))
    }

    func testUpdatesFileWithBackupAndOwnerOnlyPermissions() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")
        try Data(#"{"model": "opus"}"#.utf8).write(to: file)

        let backup = try updateAgentSettings(at: file, now: Date(timeIntervalSince1970: 1_800_000_000)) {
            installingClaudeIntegration(into: $0, binary: binary, replaceStatusLine: false).settings
        }
        let unchanged = try updateAgentSettings(at: file) { $0 }

        XCTAssertEqual(backup?.lastPathComponent, "settings.json.bak-workstation-1800000000")
        XCTAssertEqual(try backup.map { try String(contentsOf: $0, encoding: .utf8) }, #"{"model": "opus"}"#)
        XCTAssertNil(unchanged)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        XCTAssertEqual(saved?["model"] as? String, "opus")
        XCTAssertTrue(saved.map { hasClaudeIntegration($0, binary: binary) } == true)
    }

    func testLeavesBrokenSettingsFileAlone() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")
        try Data("{ // comment".utf8).write(to: file)

        XCTAssertThrowsError(try updateAgentSettings(at: file) { $0 }) { error in
            XCTAssertEqual(error as? ClaudeSettingsError, .invalidJson(file.path))
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{ // comment")
    }

    func testKeepsUsersOwnHooksThatOnlyLookSimilar() {
        let ownHook = "~/code/workstation/scripts/claude-hook-lint.sh"
        let settings: [String: Any] = [
            "hooks": ["PostToolUse": [["hooks": [["type": "command", "command": ownHook]]]]],
            "statusLine": ["type": "command", "command": "~/code/workstation/claude-statusline.sh"],
        ]

        XCTAssertFalse(hasClaudeIntegration(settings, binary: binary))
        XCTAssertEqual(NSDictionary(dictionary: removingClaudeIntegration(from: settings, binary: binary)), NSDictionary(dictionary: settings))
    }

    func testCommandIsSilentWhenProgramWasRemoved() throws {
        let missing = URL(fileURLWithPath: "/nonexistent/workstation")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", hookCommandLine(binary: missing, "claude-hook working")]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output

        try process.run()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertTrue(output.fileHandleForReading.readDataToEndOfFile().isEmpty)
    }

    func testEditsFileBehindSymlink() throws {
        let directory = try temporaryDirectory()
        let real = directory.appendingPathComponent("dotfiles-settings.json")
        let link = directory.appendingPathComponent("settings.json")
        try Data("{}".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        try updateAgentSettings(at: link) { $0.merging(["model": "opus"]) { $1 } }

        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), real.path)
        XCTAssertTrue(try String(contentsOf: real, encoding: .utf8).contains("opus"))
    }

    func testQuotesPathForShell() {
        XCTAssertEqual(shellQuoted("/Users/o'neil/App Support/WorkStation"), #"'/Users/o'\''neil/App Support/WorkStation'"#)
    }

    private func groups(_ settings: [String: Any], _ event: String) -> [[String: Any]] {
        ((settings["hooks"] as? [String: Any])?[event] as? [[String: Any]]) ?? []
    }

    func testHooksOnlyForXcodeLeaveStatusLineAlone() {
        let foreign: [String: Any] = ["statusLine": ["type": "command", "command": "ccusage statusline"]]

        let bare = installingClaudeIntegration(into: [:], binary: binary, replaceStatusLine: true, includesStatusLine: false)
        let kept = installingClaudeIntegration(into: foreign, binary: binary, replaceStatusLine: true, includesStatusLine: false)

        XCTAssertNil(bare.settings["statusLine"])
        XCTAssertEqual(commands(bare.settings, "Stop"), ["\(program) claude-hook waiting"])
        XCTAssertEqual((kept.settings["statusLine"] as? [String: Any])?["command"] as? String, "ccusage statusline")
        XCTAssertFalse(kept.keptForeignStatusLine)
    }

    func testAddsCodexHooksKeepingForeignOnesAndDescription() {
        let settings: [String: Any] = ["description": "мои хуки", "hooks": ["PostToolUse": [foreignHook]]]

        let installed = installingCodexIntegration(into: settings, binary: binary)

        XCTAssertEqual(installed["description"] as? String, "мои хуки")
        XCTAssertEqual(commands(installed, "PostToolUse"), ["~/bin/lint.sh", "\(program) codex-hook tool-done"])
        XCTAssertEqual(commands(installed, "Interrupt"), ["\(program) codex-hook interrupted"])
        XCTAssertEqual(matchers(installed, "SessionStart"), ["startup|resume|clear|fork"])
        XCTAssertTrue(commands(installed, "Notification").isEmpty, "Notification у Codex нет")
        // Пока хук ждёт остров, Codex показывает, чего он ждёт
        let permission = groups(installed, "PermissionRequest").flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }
        XCTAssertNotNil(permission.first?["statusMessage"] as? String)
    }

    func testCodexReinstallIsStableAndRemovalLeavesForeignHooks() {
        let settings: [String: Any] = ["hooks": ["PostToolUse": [foreignHook]]]
        let once = installingCodexIntegration(into: settings, binary: binary)
        let twice = installingCodexIntegration(into: once, binary: binary)
        let removed = removingCodexIntegration(from: twice, binary: binary)

        // Доверие Codex привязано к тексту хука и его месту: повторная установка не должна их менять
        XCTAssertEqual(NSDictionary(dictionary: twice), NSDictionary(dictionary: once))
        XCTAssertTrue(hasCodexIntegration(once, binary: binary))
        XCTAssertEqual(NSDictionary(dictionary: removed), NSDictionary(dictionary: settings))
        XCTAssertFalse(hasCodexIntegration(removed, binary: binary))
    }

    func testClaudeAndCodexHooksDoNotRemoveEachOther() {
        let both = installingCodexIntegration(
            into: installingClaudeIntegration(into: [:], binary: binary, replaceStatusLine: false).settings, binary: binary
        )

        XCTAssertTrue(hasCodexIntegration(removingClaudeIntegration(from: both, binary: binary), binary: binary))
        XCTAssertTrue(hasClaudeIntegration(removingCodexIntegration(from: both, binary: binary), binary: binary))
    }

    private func commands(_ settings: [String: Any], _ event: String) -> [String] {
        groups(settings, event).flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }.compactMap { $0["command"] as? String }
    }

    private func matchers(_ settings: [String: Any], _ event: String) -> [String?] {
        groups(settings, event).map { $0["matcher"] as? String }
    }
}

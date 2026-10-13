import XCTest
@testable import WorkStationKit

/** Защита от чужих данных: тексты серверов, окружение дочерних программ, файлы и раскладка большого ввода. */
final class HardeningTests: XCTestCase {
    func testDisplaySafeRemovesControlAndDirectionCharacters() {
        XCTAssertEqual(displaySafe("ok\u{1B}[2J\nnext\tline\u{7}"), "ok[2J next line")
        XCTAssertEqual(displaySafe("report\u{202E}fdp.exe"), "reportfdp.exe")
        XCTAssertEqual(displaySafe("👩‍💻 Привет"), "👩‍💻 Привет", "эмодзи с ZWJ и кириллица — как есть")
        XCTAssertEqual(displaySafe(String(repeating: "a", count: 10), maxLength: 4), "aaaa…")
    }

    func testChildProcessesDoNotInheritSecrets() {
        let environment = ["PATH": "/usr/bin", "HOME": "/Users/me", "JIRA_TOKEN": "t", "ANTHROPIC_AUTH_TOKEN": "t",
                           "DB_PASSWORD": "p", "AWS_SECRET_ACCESS_KEY": "k", "API_KEY": "k", "SSH_AUTH_SOCK": "/tmp/s"]

        XCTAssertEqual(childProcessEnvironment(environment), ["PATH": "/usr/bin", "HOME": "/Users/me", "SSH_AUTH_SOCK": "/tmp/s"])
    }

    func testSettingsAreReadableOnlyByOwner() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        let settings = MailSettings(serverUrl: URL(string: "https://mail.example/")!, login: "me")

        try saveMailSettings(settings, paths: paths)

        XCTAssertEqual(try permissions(paths.supportDirectory), 0o700)
        XCTAssertEqual(try permissions(paths.mailConfigFile), 0o600)
    }

    func testAgentClosesSettingsLeftOpenByOlderVersions() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        try FileManager.default.createDirectory(at: paths.supportDirectory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        try Data("{}".utf8).write(to: paths.configFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: paths.configFile.path)

        restrictSupportFiles(paths: paths)

        XCTAssertEqual(try permissions(paths.supportDirectory), 0o700)
        XCTAssertEqual(try permissions(paths.configFile), 0o600)
    }

    func testKeepsOnlyFewNewestSettingsBackups() throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent("settings.json")
        try Data("{}".utf8).write(to: file)
        for time in [100, 900, 50, 1000] {
            try Data("{}".utf8).write(to: file.appendingPathExtension("bak-workstation-\(time)"))
        }

        let backup = try updateClaudeSettings(at: file, now: Date(timeIntervalSince1970: 2000)) { $0.merging(["a": 1]) { $1 } }

        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains(".bak-") }.sorted()
        XCTAssertEqual(names, ["settings.json.bak-workstation-1000", "settings.json.bak-workstation-2000", "settings.json.bak-workstation-900"])
        XCTAssertEqual(backup?.lastPathComponent, "settings.json.bak-workstation-2000")
    }

    func testCommandLinkDoesNotReplaceAnotherProgramsLink() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        let systemBin = try temporaryDirectory()
        let foreign = systemBin.appendingPathComponent("workstation")
        try FileManager.default.createSymbolicLink(atPath: foreign.path, withDestinationPath: "/opt/other/bin/tool")
        let link = CommandLink(paths: paths, environment: ["PATH": systemBin.path, "SHELL": "/bin/zsh"], systemBin: systemBin)

        XCTAssertEqual(try link.install(), .unavailable)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: foreign.path), "/opt/other/bin/tool")
    }

    func testWrappingHugeUnbrokenTextMeasuresBoundedAmount() {
        var measured = 0
        let lines = wrapText(String(repeating: "x", count: 100_000), maxWidth: 10, maxLines: 2) { text in
            measured += 1
            return CGFloat(text.count)
        }

        XCTAssertEqual(lines.count, 2)
        XCTAssertLessThan(measured, 5_000)
    }

    func testLaysOutHugeBoardOnlyUpToPageLimit() {
        let tasks = (1...10_000).map { JiraTask(key: "T-\($0)", summary: "Task \($0)", type: nil, priority: nil) }
        let board = TaskBoard(sprintName: nil, columns: [TaskColumn(name: "Backlog", tasks: tasks)])

        let pages = TaskBoardRenderer().layOut(board)

        XCTAssertEqual(pages.count, maxLcdPages)
    }

    private func permissions(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }
}

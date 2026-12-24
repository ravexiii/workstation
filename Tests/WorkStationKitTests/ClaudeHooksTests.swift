import XCTest
@testable import WorkStationKit

/** Хуки так, как их вызывает Claude Code: JSON события на входе, файл сессии на выходе. */
final class ClaudeHooksTests: XCTestCase {
    // Настоящее время: хук сравнивает его с временем изменения файлов, когда чистит старые сессии
    private let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    private let bash = #"{"session_id": "s-1", "cwd": "/Users/me/my-app/app", "tool_name": "Bash", "tool_input": {"command": "rm -rf build"}}"#
    private let read = #"{"session_id": "s-1", "tool_name": "Read", "tool_input": {"file_path": "/tmp/a"}}"#
    private var files: ClaudeFiles!

    override func setUpWithError() throws {
        files = ClaudeFiles(claudeDirectory: try temporaryDirectory())
    }

    func testOtherToolsDoNotClearPendingPermission() throws {
        hook(.permission, bash)
        hook(.attention, #"{"session_id": "s-1", "notification_type": "permission_prompt"}"#)
        hook(.toolDone, read)
        XCTAssertEqual(try session()["state"] as? String, "attention")

        hook(.toolDone, bash)
        XCTAssertEqual(try session()["state"] as? String, "working")
        XCTAssertNil(try session()["tool"])
    }

    func testAnsweredQuestionClearsAttentionThoughAnswersChangeToolInput() throws {
        // Ответ на AskUserQuestion Claude Code дописывает во вход инструмента — подпись вызова уже не та
        let question = #"{"session_id": "s-1", "tool_name": "AskUserQuestion", "tool_input": {"questions": [{"question": "Как?"}]}}"#
        let answered = #"{"session_id": "s-1", "tool_name": "AskUserQuestion", "tool_input": {"questions": [{"question": "Как?"}], "answers": {"Как?": "Так"}}}"#
        hook(.working, #"{"session_id": "s-1"}"#)
        hook(.permission, question)
        hook(.attention, #"{"session_id": "s-1", "notification_type": "permission_prompt"}"#)

        hook(.toolDone, answered)

        XCTAssertEqual(try session()["state"] as? String, "working")
    }

    func testMatchesFinishedToolByToolUseIdWhenPresent() throws {
        hook(.working, #"{"session_id": "s-1"}"#)
        hook(.permission, #"{"session_id": "s-1", "tool_name": "Write", "tool_use_id": "toolu_7", "tool_input": {"file_path": "/a", "content": "x"}}"#)
        hook(.attention, #"{"session_id": "s-1", "notification_type": "permission_prompt"}"#)
        hook(.toolDone, #"{"session_id": "s-1", "tool_name": "Write", "tool_use_id": "toolu_8", "tool_input": {"file_path": "/a", "content": "x"}}"#)
        XCTAssertEqual(try session()["state"] as? String, "attention", "тот же вход, но другой вызов")

        hook(.toolDone, #"{"session_id": "s-1", "tool_name": "Write", "tool_use_id": "toolu_7", "tool_input": {"file_path": "/a", "content": "changed"}}"#)
        XCTAssertEqual(try session()["state"] as? String, "working")
    }

    func testRemembersWhatClaudeDoesAndSinceWhenForTheIsland() throws {
        hook(.working, #"{"session_id": "s-1"}"#)
        let started = try session()["since"] as? Int
        hook(.toolDone, #"{"session_id": "s-1", "tool_name": "Edit", "tool_input": {"file_path": "/Users/me/app/CheckoutViewModelTest.kt", "old_string": "a"}}"#)

        XCTAssertNotNil(started)
        XCTAssertEqual(try session()["since"] as? Int, started)
        XCTAssertEqual(try session()["action"] as? String, "Edit · CheckoutViewModelTest.kt")
    }

    func testShowsOnlyBeginningOfCommandWaitingForPermission() throws {
        hook(.working, #"{"session_id": "s-1"}"#)
        hook(.permission, #"{"session_id": "s-1", "tool_name": "Bash", "tool_input": {"command": "./gradlew testDebugUnitTest && curl -H 'Authorization: secret' https://x"}}"#)
        hook(.attention, #"{"session_id": "s-1", "notification_type": "permission_prompt"}"#)

        // Дальше в команде бывают токены и пароли — на экран только программа и простая подкоманда
        XCTAssertEqual(try session()["action"] as? String, "Bash · gradlew testDebugUnitTest")
        XCTAssertNotNil(try session()["since"])
    }

    func testSecretsAtTheStartOfCommandNeverReachTheIsland() throws {
        let commands = [
            "API_KEY=sk-abc npm test": "Bash · npm test",
            "export TOKEN=xxx": "Bash · export",
            "psql postgres://user:pw@host/db": "Bash · psql",
            "mysql -pSecret db": "Bash · mysql",
            "curl -u user:pw https://x": "Bash · curl",
            "user:pw@host": "Bash",
        ]
        for (command, expected) in commands {
            let input = ["session_id": "s-1", "tool_name": "Bash", "tool_input": ["command": command]] as [String: Any]
            hook(.toolDone, String(decoding: try JSONSerialization.data(withJSONObject: input), as: UTF8.self))
            XCTAssertEqual(try session()["action"] as? String, expected, command)
        }
    }

    func testSearchAndDescriptionStayOutOfSession() throws {
        hook(.permission, #"{"session_id":"s-1","tool_name":"Grep","tool_input":{"pattern":"private","description":"private"}}"#)
        XCTAssertEqual(try session()["action"] as? String, "Grep")
        XCTAssertFalse(String(decoding: try JSONSerialization.data(withJSONObject: session()), as: UTF8.self).contains("private"))
    }

    func testOddToolNamesAreNotStored() throws {
        hook(.permission, #"{"session_id": "s-1", "tool_name": {"nested": [1, 2]}, "tool_input": {}}"#)

        XCTAssertNil(try session()["toolName"])
        XCTAssertNil(try session()["action"])
    }

    func testInterruptForgetsTimer() throws {
        hook(.working, #"{"session_id": "s-1"}"#)
        hook(.toolDone, #"{"session_id": "s-1", "tool_name": "Bash", "tool_input": {}, "is_interrupt": true}"#)

        XCTAssertNil(try session()["since"])
    }

    func testMarksFinishedTurnButNotNewSession() throws {
        hook(.waiting, #"{"session_id": "s-1"}"#)
        XCTAssertNil(try session()["finished"])

        hook(.working, #"{"session_id": "s-1"}"#)
        hook(.waiting, #"{"session_id": "s-1"}"#)
        XCTAssertEqual(try session()["finished"] as? Int, Int(now.timeIntervalSince1970))
    }

    func testFinishedTurnForgetsTimerAndAction() throws {
        hook(.working, #"{"session_id": "s-1"}"#)
        hook(.toolDone, read)
        hook(.waiting, #"{"session_id": "s-1"}"#)

        XCTAssertNil(try session()["since"])
        XCTAssertNil(try session()["action"])
    }

    func testPermissionRequestAloneKeepsState() throws {
        hook(.waiting, #"{"session_id": "s-1"}"#)
        hook(.permission, bash)

        XCTAssertEqual(try session()["state"] as? String, "waiting")
        XCTAssertNotNil(try session()["tool"])
    }

    func testMcpQuestionIsNotTiedToToolCall() throws {
        hook(.permission, bash)
        hook(.attention, #"{"session_id": "s-1", "notification_type": "elicitation_dialog"}"#)
        hook(.toolDone, read)

        XCTAssertEqual(try session()["state"] as? String, "working")
    }

    func testInterruptedToolMeansWaiting() throws {
        hook(.working, #"{"session_id": "s-1"}"#)
        hook(.toolDone, #"{"session_id": "s-1", "tool_name": "Bash", "tool_input": {}, "is_interrupt": true}"#)

        XCTAssertEqual(try session()["state"] as? String, "waiting")
    }

    func testPrefersProjectRootAndIsReadByMonitor() throws {
        hook(.working, bash, projectDirectory: "/Users/me/my-app")

        XCTAssertEqual(try session()["cwd"] as? String, "/Users/me/my-app")
        XCTAssertEqual(readSessionRecords(in: files.sessionsDirectory),
                       [SessionRecord(id: "s-1", state: "working", cwd: "/Users/me/my-app", at: now.timeIntervalSince1970, since: now.timeIntervalSince1970)])
    }

    func testSessionEndRemovesSessionAndBrokenInputIsIgnored() throws {
        hook(.working, bash)
        hook(.waiting, #"{"session_id": "#)
        XCTAssertEqual(try session()["state"] as? String, "working")

        hook(.ended, #"{"session_id": "s-1"}"#)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sessionFile.path))
    }

    func testRemovesSessionsLeftOverHalfADayAgo() throws {
        hook(.working, #"{"session_id": "old"}"#)
        let oldFile = files.sessionsDirectory.appendingPathComponent("old.json")
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-13 * 60 * 60)], ofItemAtPath: oldFile.path)

        hook(.working, bash)

        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))
    }

    func testStatusLineKeepsSnapshotPerSessionAndPrintsSummary() throws {
        let json = #"{"session_id": "s-1/../x", "model": {"display_name": "Opus 5.5"}, "context_window": {"used_percentage": 18.6},"#
            + #" "rate_limits": {"five_hour": {"used_percentage": 2}, "seven_day": {"used_percentage": 19.5}}}"#

        let text = recordStatusLine(input: Data(json.utf8), files: files, now: now)

        XCTAssertEqual(text, "Opus 5.5 · контекст 19% · 5ч 2% · 7д 20%")
        let file = files.statusLineDirectory.appendingPathComponent("s-1x.json")
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] ?? [:]
        XCTAssertEqual(Set(saved.keys), ["model", "context_window", "rate_limits"], "на диск — только то, что читает карточка")
        let snapshot = try StatusLineSnapshot.decode(Data(contentsOf: file))
        XCTAssertEqual(snapshot.context?.usedPercent, 19)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
    }

    func testStatusLineSurvivesAbsurdNumbers() throws {
        for value in ["1e300", "-1e300", "1.7976931348623157e308"] {
            let json = #"{"session_id": "s-2", "context_window": {"used_percentage": "# + value + #"},"#
                + #" "rate_limits": {"five_hour": {"used_percentage": "# + value + #", "resets_at": "# + value + #"}}}"#

            _ = recordStatusLine(input: Data(json.utf8), files: files, now: now)
            let snapshots = readStatusLineSnapshots(in: files.statusLineDirectory)

            XCTAssertEqual(snapshots.count, 1, value)
            XCTAssertNil(snapshots.first?.snapshot.fiveHourLimit(now: now), value)
            XCTAssertNotNil(snapshots.first?.snapshot.context, value)
        }
    }

    func testIgnoresSymlinkedAndOversizedClaudeFiles() throws {
        try FileManager.default.createDirectory(at: files.statusLineDirectory, withIntermediateDirectories: true)
        let target = files.claudeDirectory.appendingPathComponent("elsewhere.json")
        try Data(#"{"context_window": {"used_percentage": 5}}"#.utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: files.statusLineDirectory.appendingPathComponent("link.json"), withDestinationURL: target)
        let padding = String(repeating: " ", count: 70 * 1024)
        try Data((#"{"context_window": {"used_percentage": 5}}"# + padding).utf8)
            .write(to: files.statusLineDirectory.appendingPathComponent("big.json"))

        XCTAssertTrue(readStatusLineSnapshots(in: files.statusLineDirectory).isEmpty)
    }

    private var sessionFile: URL { files.sessionsDirectory.appendingPathComponent("s-1.json") }

    private func session() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: sessionFile)) as? [String: Any] ?? [:]
    }

    private func hook(_ event: ClaudeHookEvent, _ input: String, projectDirectory: String? = nil) {
        recordClaudeHook(event, input: Data(input.utf8), files: files, projectDirectory: projectDirectory, now: now)
    }
}

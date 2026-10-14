import XCTest
@testable import WorkStationKit

/** Хуки так, как их вызывает Codex: JSON события на входе, файлы сессии и лимитов на выходе. */
final class CodexHooksTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    // PermissionRequest Codex: к команде добавлена причина; в PostToolUse её уже нет
    private let permission = #"{"session_id": "c-1", "cwd": "/Users/me/app", "tool_name": "Bash", "tool_input": {"command": "./gradlew test", "description": "Запустить тесты"}}"#
    private let finished = #"{"session_id": "c-1", "cwd": "/Users/me/app", "tool_name": "Bash", "tool_use_id": "call_1", "tool_input": {"command": "./gradlew test"}}"#
    private var files: ClaudeFiles!

    override func setUpWithError() throws {
        files = ClaudeFiles(claudeDirectory: try temporaryDirectory())
    }

    func testTurnFromPromptToStopIsRecordedLikeClaudeSessions() throws {
        hook(.working, #"{"session_id": "c-1", "cwd": "/Users/me/app"}"#)
        hook(.toolDone, finished)
        XCTAssertEqual(try session()["state"] as? String, "working")
        XCTAssertEqual(try session()["action"] as? String, "Bash · gradlew test")
        XCTAssertEqual(try session()["cwd"] as? String, "/Users/me/app")

        hook(.waiting, #"{"session_id": "c-1"}"#)

        XCTAssertEqual(try session()["state"] as? String, "waiting")
        XCTAssertNotNil(try session()["finished"])
    }

    func testInterruptMeansWaitingButNotFinished() throws {
        hook(.working, #"{"session_id": "c-1"}"#)

        hook(.interrupted, #"{"session_id": "c-1"}"#)

        XCTAssertEqual(try session()["state"] as? String, "waiting")
        XCTAssertNil(try session()["finished"])
    }

    func testQuestionInTerminalIsClearedByTheSameCommandDespiteDescription() throws {
        hook(.working, #"{"session_id": "c-1"}"#)
        hook(.permission, permission)
        XCTAssertEqual(try session()["state"] as? String, "working", "пока ждёт остров, состояние то же")

        recordCodexPermissionInTerminal(input: Data(permission.utf8), files: files, now: now)
        XCTAssertEqual(try session()["state"] as? String, "attention")
        hook(.toolDone, #"{"session_id": "c-1", "tool_name": "Bash", "tool_input": {"command": "ls"}}"#)
        XCTAssertEqual(try session()["state"] as? String, "attention", "закончился другой вызов")

        hook(.toolDone, finished)
        XCTAssertEqual(try session()["state"] as? String, "working")
    }

    func testPatchShowsFirstFileInsteadOfPatchText() throws {
        let patch = "*** Begin Patch\\n*** Update File: src/CheckoutViewModel.kt\\n@@\\n-a\\n+b\\n*** End Patch"
        hook(.toolDone, #"{"session_id": "c-1", "tool_name": "apply_patch", "tool_input": {"command": ""# + patch + #""}}"#)

        XCTAssertEqual(try session()["action"] as? String, "apply_patch · CheckoutViewModel.kt")
    }

    func testTakesLimitsAndContextFromTranscriptTail() throws {
        let transcript = try writeTranscript([
            #"{"type": "session_meta", "payload": {"id": "c-1"}}"#,
            tokenCount(contextUsed: 205_162, fiveHour: 33, week: 5),
            #"{"type": "event_msg", "payload": {"type": "token_count", "info": null, "rate_limits": null}}"#,
        ])

        hook(.toolDone, #"{"session_id": "c-1", "model": "gpt-5.5", "transcript_path": "\#(transcript.path)", "tool_name": "Bash", "tool_input": {"command": "ls"}}"#)

        let snapshot = try XCTUnwrap(readStatusLineSnapshots(in: files.statusLineDirectory).first)
        XCTAssertEqual(snapshot.sessionId, "c-1")
        XCTAssertEqual(snapshot.snapshot.fiveHourLimit(now: now)?.usedPercent, 33)
        XCTAssertEqual(snapshot.snapshot.weeklyLimit(now: now)?.usedPercent, 5)
        // Как в /status Codex: первые 12 тыс. токенов не считаются
        XCTAssertEqual(snapshot.snapshot.context, ContextUsage(usedPercent: 78, model: "gpt-5.5"))
    }

    func testIgnoresTranscriptOutsideCodexFolder() throws {
        let outside = try temporaryDirectory().appendingPathComponent("rollout.jsonl")
        try Data(tokenCount(contextUsed: 50_000, fiveHour: 10, week: 1).utf8).write(to: outside)

        hook(.toolDone, #"{"session_id": "c-1", "transcript_path": "\#(outside.path)", "tool_name": "Bash", "tool_input": {"command": "ls"}}"#)

        XCTAssertEqual(readStatusLineSnapshots(in: files.statusLineDirectory).count, 0)
    }

    func testReadsTranscriptFromCodexHomeOfXcode() throws {
        // Codex в Xcode пишет транскрипты в свою папку и запускает хук с CODEX_HOME на неё
        let xcodeCodex = try temporaryDirectory()
        let transcript = xcodeCodex.appendingPathComponent("sessions/rollout-c-1.jsonl")
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(tokenCount(contextUsed: 50_000, fiveHour: 44, week: 9).utf8).write(to: transcript)
        let input = #"{"session_id": "c-1", "transcript_path": "\#(transcript.path)", "tool_name": "Bash", "tool_input": {"command": "ls"}}"#

        hook(.toolDone, input)
        XCTAssertEqual(readStatusLineSnapshots(in: files.statusLineDirectory).count, 0, "без CODEX_HOME — чужая папка")

        hook(.toolDone, input, codexHome: xcodeCodex.path)
        XCTAssertEqual(readStatusLineSnapshots(in: files.statusLineDirectory).first?.snapshot.fiveHourLimit(now: now)?.usedPercent, 44)
    }

    func testOnlyFiveHourAndWeeklyWindowsBecomeLimits() {
        let line = #"{"type": "event_msg", "payload": {"type": "token_count", "info": null, "rate_limits": {"primary": {"used_percent": 7, "window_minutes": 60, "resets_at": 1}, "secondary": {"used_percent": 12, "window_minutes": 300, "resets_in_seconds": 600}}}}"#

        let snapshot = codexUsageSnapshot(transcriptTail: Data(line.utf8), model: nil, now: now)
        let limits = snapshot?["rate_limits"] as? [String: [String: Double]]

        XCTAssertEqual(limits?.keys.sorted(), ["five_hour"])
        XCTAssertEqual(limits?["five_hour"]?["used_percentage"], 12)
        XCTAssertEqual(limits?["five_hour"]?["resets_at"], now.timeIntervalSince1970 + 600)
        XCTAssertNil(codexUsageSnapshot(transcriptTail: Data("not json\n{}".utf8), model: "x", now: now))
    }

    func testAbsurdNumbersDoNotBreakTheHook() throws {
        let transcript = try writeTranscript([
            #"{"type": "event_msg", "payload": {"type": "token_count", "info": {"last_token_usage": {"total_tokens": 1e308}, "model_context_window": 1e308}, "rate_limits": {"primary": {"used_percent": 1e999, "window_minutes": 300, "resets_at": 1e308}}}}"#,
        ])

        hook(.toolDone, #"{"session_id": "c-1", "transcript_path": "\#(transcript.path)", "tool_name": "Bash", "tool_input": {"command": "ls"}}"#)

        XCTAssertEqual(try session()["state"] as? String, "working")
    }

    func testMonitorShowsCodexSessionWithItsOwnLimitsOnTheIsland() async throws {
        let claude = try temporaryDirectory()
        let claudeFiles = ClaudeFiles(claudeDirectory: claude)
        recordClaudeHook(.waiting, input: Data(#"{"session_id": "a-1", "cwd": "/p/claude-app"}"#.utf8), files: claudeFiles, projectDirectory: nil, now: now)
        _ = recordStatusLine(input: Data(#"{"session_id": "a-1", "rate_limits": {"five_hour": {"used_percentage": 64, "resets_at": \#(now.timeIntervalSince1970 + 3600)}}}"#.utf8), files: claudeFiles, now: now)
        let transcript = try writeTranscript([tokenCount(contextUsed: 30_000, fiveHour: 21, week: 3)])
        hook(.working, #"{"session_id": "c-1", "cwd": "/p/codex-app", "model": "gpt-5.5", "transcript_path": "\#(transcript.path)"}"#)

        let status = await ClaudeStatusMonitor(
            claudeDirectory: claude, codexDirectory: files.claudeDirectory,
            serviceClient: ClaudeServiceClient(session: .stubbed()), now: { [now] in now }, log: { _ in }
        ).current()

        XCTAssertEqual(status.activity?.focus?.agent, .codex)
        XCTAssertEqual(status.activity?.focus?.place, "Codex · codex-app")
        XCTAssertEqual(status.activity?.focus?.fiveHourLimit?.usedPercent, 21)
        XCTAssertEqual(status.activity?.otherSessions, 1)
        // Карточка Claude — про подписку Claude
        XCTAssertEqual(status.fiveHourLimit?.usedPercent, 64)
    }

    private func hook(_ event: ClaudeHookEvent, _ input: String, codexHome: String? = nil) {
        recordCodexHook(event, input: Data(input.utf8), files: files, codexHome: codexHome, now: now)
    }

    private func session() throws -> [String: Any] {
        let data = try Data(contentsOf: files.sessionsDirectory.appendingPathComponent("c-1.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func writeTranscript(_ lines: [String]) throws -> URL {
        let directory = files.claudeDirectory.appendingPathComponent("sessions/2026/10/14")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("rollout-c-1.jsonl")
        try Data(lines.joined(separator: "\n").utf8).write(to: file)
        return file
    }

    private func tokenCount(contextUsed: Int, fiveHour: Double, week: Double) -> String {
        let resets = Int(now.timeIntervalSince1970) + 3600
        return #"{"type": "event_msg", "payload": {"type": "token_count", "#
            + #""info": {"last_token_usage": {"total_tokens": \#(contextUsed)}, "model_context_window": 258400}, "#
            + #""rate_limits": {"primary": {"used_percent": \#(fiveHour), "window_minutes": 300, "resets_at": \#(resets)}, "#
            + #""secondary": {"used_percent": \#(week), "window_minutes": 10080, "resets_at": \#(resets + 86400)}}}}"#
    }
}

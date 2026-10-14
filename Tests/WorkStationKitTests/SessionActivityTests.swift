import XCTest
@testable import WorkStationKit

final class SessionActivityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testShowsMostUrgentSessionAndCountsTheRest() {
        let summary = summarizeSessions([
            record("working", cwd: "/Users/me/other-app", minutesAgo: 1),
            record("attention", id: "s2", cwd: "/Users/me/my-app", minutesAgo: 5),
            record("waiting", cwd: "/Users/me/loggy", minutesAgo: 2),
        ], now: now)

        XCTAssertEqual(summary?.activity.state, .attention)
        XCTAssertEqual(summary?.activity.project, "my-app")
        XCTAssertEqual(summary?.activity.otherSessions, 2)
        XCTAssertEqual(summary?.sessionId, "s2")
    }

    func testPrefersLatestSessionAmongEquallyUrgent() {
        let summary = summarizeSessions([
            record("waiting", cwd: "/old", minutesAgo: 20),
            record("waiting", cwd: "/new", minutesAgo: 1),
        ], now: now)

        XCTAssertEqual(summary?.activity.project, "new")
    }

    func testDropsSessionsClosedWithoutSessionEnd() {
        XCTAssertNil(summarizeSessions([record("working", minutesAgo: 13 * 60)], now: now))
    }

    func testTurnsLongWorkingIntoWaitingBecauseEscSkipsStopHook() {
        XCTAssertEqual(summarizeSessions([record("working", minutesAgo: 31)], now: now)?.activity.state, .waiting)
        XCTAssertEqual(summarizeSessions([record("working", minutesAgo: 29)], now: now)?.activity.state, .working)
    }

    func testTurnsLongAttentionIntoWaitingBecauseRejectingByEscSkipsHooks() {
        XCTAssertEqual(summarizeSessions([record("attention", minutesAgo: 11)], now: now)?.activity.state, .waiting)
        XCTAssertEqual(summarizeSessions([record("attention", minutesAgo: 9)], now: now)?.activity.state, .attention)
    }

    func testIslandFocusesOnWorkingSessionEvenWhenAnotherWaits() {
        let at = now.timeIntervalSince1970
        let summary = summarizeSessions([
            record("waiting", cwd: "/Users/me/old", minutesAgo: 50),
            SessionRecord(id: "w", state: "working", cwd: "/Users/me/app", at: at - 60, action: "Edit · A.kt", since: at - 102),
        ], now: now)

        // Карточка — о том, что ждёт человека; остров — о том, что происходит
        XCTAssertEqual(summary?.activity.state, .waiting)
        XCTAssertEqual(summary?.activity.focus, ClaudeFocus(
            state: .working, project: "app", action: "Edit · A.kt",
            turnStartedAt: Date(timeIntervalSince1970: at - 102), changedAt: Date(timeIntervalSince1970: at - 60)
        ))
    }

    func testFocusDoesNotJumpBetweenWorkingSessionsOnEveryTool() {
        let at = now.timeIntervalSince1970
        // b только что вызвала инструмент, но её ход начался раньше — в фокусе ход, начатый последним
        let summary = summarizeSessions([
            SessionRecord(id: "a", state: "working", cwd: "/p/a", at: at - 30, since: at - 60),
            SessionRecord(id: "b", state: "working", cwd: "/p/b", at: at - 1, since: at - 600),
        ], now: now)

        XCTAssertEqual(summary?.activity.focus?.project, "a")
    }

    func testImplausibleTurnStartIsDropped() {
        let at = now.timeIntervalSince1970
        let future = summarizeSessions([SessionRecord(id: "a", state: "working", cwd: nil, at: at, since: at + 3600)], now: now)
        let ancient = summarizeSessions([SessionRecord(id: "a", state: "working", cwd: nil, at: at, since: 1)], now: now)

        XCTAssertNil(future?.activity.focus?.turnStartedAt)
        XCTAssertNil(ancient?.activity.focus?.turnStartedAt)
    }

    func testReportsLatestFinishedTurnOfAnySession() {
        let at = now.timeIntervalSince1970
        let summary = summarizeSessions([
            SessionRecord(id: "a", state: "waiting", cwd: nil, at: at - 10, finished: at - 10),
            SessionRecord(id: "b", state: "working", cwd: nil, at: at - 5, since: at - 50),
            SessionRecord(id: "c", state: "waiting", cwd: nil, at: at - 99, finished: at - 99),
        ], now: now)

        XCTAssertEqual(summary?.activity.focus?.state, .working)
        XCTAssertEqual(summary?.activity.lastFinishedAt, Date(timeIntervalSince1970: at - 10))
    }

    func testPermissionRequestTakesIslandFocus() {
        let summary = summarizeSessions([
            record("working", cwd: "/Users/me/app", minutesAgo: 1),
            record("attention", cwd: "/Users/me/other", minutesAgo: 3),
        ], now: now)

        XCTAssertEqual(summary?.activity.focus?.state, .attention)
        XCTAssertEqual(summary?.activity.focus?.project, "other")
    }

    func testIslandShowsActionWithoutControlCharacters() {
        let summary = summarizeSessions([
            SessionRecord(id: "w", state: "working", cwd: nil, at: now.timeIntervalSince1970, action: "Bash · echo\u{1B}[31m\nx", since: nil),
        ], now: now)

        XCTAssertEqual(summary?.activity.focus?.action, "Bash · echo[31m x")
    }

    func testIgnoresUnknownStates() {
        XCTAssertNil(summarizeSessions([record("ended", minutesAgo: 1)], now: now))
    }

    func testReadsSessionFilesSkippingBrokenOnes() throws {
        let directory = try temporaryDirectory()
        try Data(#"{"state": "working", "cwd": "/p", "at": 1800000000, "tool": "42"}"#.utf8).write(to: directory.appendingPathComponent("a.json"))
        try Data(#"{"state": "wor"#.utf8).write(to: directory.appendingPathComponent("b.json"))
        try Data(#"{"state": "waiting", "at": 1800000000}"#.utf8).write(to: directory.appendingPathComponent(".c.tmp"))

        let records = readSessionRecords(in: directory)

        XCTAssertEqual(records, [SessionRecord(id: "a", state: "working", cwd: "/p", at: 1_800_000_000)])
    }

    func testReadsNothingWhenHooksNeverRan() {
        XCTAssertEqual(readSessionRecords(in: URL(fileURLWithPath: "/nonexistent/WorkStation/sessions")), [])
    }

    func testMergesClaudeAndCodexAndRemembersWhoFinished() {
        let at = now.timeIntervalSince1970
        let summary = summarizeSessions([
            SessionRecord(id: "claude", state: "waiting", cwd: "/p/a", at: at - 5, finished: at - 5),
            SessionRecord(id: "codex", state: "attention", cwd: "/p/b", at: at - 30, agent: .codex),
        ], now: now)

        XCTAssertEqual(summary?.activity.agent, .codex)
        XCTAssertEqual(summary?.activity.place, "Codex · b")
        XCTAssertEqual(summary?.activity.focus?.agent, .codex)
        XCTAssertEqual(summary?.focusSessionId, "codex")
        XCTAssertEqual(summary?.activity.lastFinishedAgent, .claude)
        XCTAssertEqual(summary?.activity.otherSessions, 1)
    }

    private func record(_ state: String, id: String = UUID().uuidString, cwd: String? = nil, minutesAgo: Double) -> SessionRecord {
        SessionRecord(id: id, state: state, cwd: cwd, at: now.timeIntervalSince1970 - minutesAgo * 60)
    }
}

func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

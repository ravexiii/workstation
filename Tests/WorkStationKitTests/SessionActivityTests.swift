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

        XCTAssertEqual(summary?.activity, ClaudeActivity(state: .attention, project: "my-app", otherSessions: 2))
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

    private func record(_ state: String, id: String = UUID().uuidString, cwd: String? = nil, minutesAgo: Double) -> SessionRecord {
        SessionRecord(id: id, state: state, cwd: cwd, at: now.timeIntervalSince1970 - minutesAgo * 60)
    }
}

func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

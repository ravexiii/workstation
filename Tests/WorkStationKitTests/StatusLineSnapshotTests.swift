import XCTest
@testable import WorkStationKit

final class StatusLineSnapshotTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testReadsLimitsAndContextFromClaudeCodeJson() throws {
        let snapshot = try StatusLineSnapshot.decode(Data("""
            {"session_id": "s1", "model": {"id": "claude-opus-5-5", "display_name": "Opus 5.5"},
             "context_window": {"used_percentage": 18.6, "context_window_size": 200000},
             "rate_limits": {"five_hour": {"used_percentage": 23.4, "resets_at": 1800003600},
                             "seven_day": {"used_percentage": 41, "resets_at": 1800300000}}}
            """.utf8))

        XCTAssertEqual(snapshot.fiveHourLimit(now: now), UsageLimit(usedPercent: 23, resetsAt: Date(timeIntervalSince1970: 1_800_003_600)))
        XCTAssertEqual(snapshot.weeklyLimit(now: now), UsageLimit(usedPercent: 41, resetsAt: Date(timeIntervalSince1970: 1_800_300_000)))
        XCTAssertEqual(snapshot.context, ContextUsage(usedPercent: 19, model: "Opus 5.5"))
    }

    func testHidesWindowThatHasAlreadyReset() throws {
        let snapshot = try StatusLineSnapshot.decode(Data("""
            {"rate_limits": {"five_hour": {"used_percentage": 97, "resets_at": 1799999999}}}
            """.utf8))

        XCTAssertNil(snapshot.fiveHourLimit(now: now))
    }

    func testHasNoLimitsWithoutSubscription() throws {
        let snapshot = try StatusLineSnapshot.decode(Data(#"{"model": {"display_name": "Sonnet 5.5"}}"#.utf8))

        XCTAssertNil(snapshot.fiveHourLimit(now: now))
        XCTAssertNil(snapshot.weeklyLimit(now: now))
        XCTAssertNil(snapshot.context)
    }

    func testKeepsSnapshotWhenWindowHasNulls() throws {
        let snapshot = try StatusLineSnapshot.decode(Data("""
            {"context_window": {"used_percentage": 40},
             "rate_limits": {"five_hour": {"used_percentage": 12, "resets_at": null},
                             "seven_day": {"used_percentage": null, "resets_at": 1800300000}}}
            """.utf8))

        XCTAssertNil(snapshot.fiveHourLimit(now: now))
        XCTAssertNil(snapshot.weeklyLimit(now: now))
        XCTAssertEqual(snapshot.context?.usedPercent, 40)
    }

    func testReadsSnapshotsOfAllSessionsNewestFirst() throws {
        let directory = try temporaryDirectory()
        try writeSnapshot(#"{"context_window": {"used_percentage": 10}}"#, session: "old", in: directory, modifiedAt: now.addingTimeInterval(-60))
        try writeSnapshot(#"{"context_window": {"used_percentage": 20}}"#, session: "new", in: directory, modifiedAt: now)
        try writeSnapshot(#"{"context_window": "#, session: "broken", in: directory, modifiedAt: now)

        let snapshots = readStatusLineSnapshots(in: directory)

        XCTAssertEqual(snapshots.map(\.sessionId), ["new", "old"])
        XCTAssertEqual(snapshots.map(\.snapshot.context?.usedPercent), [20, 10])
    }
}

/** Пишет снимок statusLine сессии, как `workstation claude-statusline`, с нужным временем изменения. */
func writeSnapshot(_ json: String, session: String, in directory: URL, modifiedAt: Date) throws {
    let file = directory.appendingPathComponent("\(session).json")
    try Data(json.utf8).write(to: file)
    try FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: file.path)
}

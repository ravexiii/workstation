import XCTest
@testable import WorkStationKit

final class ClaudeStatusMonitorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var claudeDirectory: URL!

    override func setUpWithError() throws {
        claudeDirectory = try temporaryDirectory()
        StubUrlProtocol.handler = { _ in (200, summary(claudeCode: "operational")) }
    }

    override func tearDown() {
        StubUrlProtocol.handler = nil
    }

    func testTakesContextFromShownSessionAndLimitsFromNewestSnapshot() async throws {
        try writeSession("a", #"{"state": "attention", "cwd": "/Users/me/my-app", "at": 1799999940}"#)
        try writeSession("b", #"{"state": "working", "cwd": "/Users/me/loggy", "at": 1799999970}"#)
        try writeSnapshot(#"{"context_window": {"used_percentage": 55}, "model": {"display_name": "Opus 5.5"}}"#,
                          session: "a", in: statusLineDirectory(), modifiedAt: now.addingTimeInterval(-120))
        try writeSnapshot(#"""
            {"context_window": {"used_percentage": 10},
             "rate_limits": {"five_hour": {"used_percentage": 30, "resets_at": 1800003600}}}
            """#, session: "b", in: statusLineDirectory(), modifiedAt: now)

        let status = await makeMonitor().current()

        XCTAssertEqual(status.activity?.state, .attention)
        XCTAssertEqual(status.activity?.project, "my-app")
        XCTAssertEqual(status.activity?.otherSessions, 1)
        XCTAssertEqual(status.activity?.focus?.state, .attention)
        XCTAssertEqual(status.context, ContextUsage(usedPercent: 55, model: "Opus 5.5"))
        XCTAssertEqual(status.fiveHourLimit, UsageLimit(usedPercent: 30, resetsAt: Date(timeIntervalSince1970: 1_800_003_600)))
        XCTAssertNil(status.weeklyLimit)
    }

    func testKeepsLimitsButDropsContextWhenNoSessionIsLive() async throws {
        try writeSnapshot(#"""
            {"context_window": {"used_percentage": 10},
             "rate_limits": {"seven_day": {"used_percentage": 41, "resets_at": 1800300000}}}
            """#, session: "closed", in: statusLineDirectory(), modifiedAt: now)

        let status = await makeMonitor().current()

        XCTAssertNil(status.activity)
        XCTAssertNil(status.context)
        XCTAssertEqual(status.weeklyLimit?.usedPercent, 41)
    }

    func testShowsServiceStatusOnceLoaded() async throws {
        let monitor = makeMonitor()

        await monitor.refreshService()

        let service = await monitor.current().service
        XCTAssertEqual(service, ServiceStatus(level: .operational, incident: nil))
    }

    private func makeMonitor() -> ClaudeStatusMonitor {
        let now = now
        return ClaudeStatusMonitor(
            claudeDirectory: claudeDirectory,
            serviceClient: ClaudeServiceClient(session: .stubbed()),
            now: { now },
            log: { _ in }
        )
    }

    private func writeSession(_ id: String, _ json: String) throws {
        let directory = claudeDirectory.appendingPathComponent("WorkStation/sessions")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: directory.appendingPathComponent("\(id).json"))
    }

    private func statusLineDirectory() throws -> URL {
        let directory = claudeDirectory.appendingPathComponent("WorkStation/statusline")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

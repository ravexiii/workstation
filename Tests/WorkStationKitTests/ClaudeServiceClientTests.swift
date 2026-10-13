import XCTest
@testable import WorkStationKit

final class ClaudeServiceClientTests: XCTestCase {
    private let client = ClaudeServiceClient(session: .stubbed())

    override func tearDown() {
        StubUrlProtocol.handler = nil
        super.tearDown()
    }

    func testReportsClaudeCodeComponentNotWholePage() async throws {
        var captured: URLRequest?
        StubUrlProtocol.handler = { request in
            captured = request
            return (200, summary(claudeCode: "operational", incidents: [
                #"{"name": "Elevated errors on platform.claude.com", "components": [{"id": "console", "name": "Claude Console", "status": "degraded_performance"}]}"#,
            ]))
        }

        let status = try await client.loadStatus()

        XCTAssertEqual(captured?.url?.absoluteString, "https://status.claude.com/api/v2/summary.json")
        XCTAssertEqual(status, ServiceStatus(level: .operational, incident: nil))
    }

    func testReportsOutageWithIncidentAffectingClaudeCode() async throws {
        StubUrlProtocol.handler = { _ in
            (200, summary(claudeCode: "partial_outage", incidents: [
                #"{"name": "Console is slow", "components": [{"id": "console", "name": "Claude Console", "status": "degraded_performance"}]}"#,
                #"{"name": "Claude Code login failures", "components": [{"id": "cc", "name": "Claude Code", "status": "partial_outage"}]}"#,
            ]))
        }

        let status = try await client.loadStatus()

        XCTAssertEqual(status, ServiceStatus(level: .partialOutage, incident: "Claude Code login failures"))
    }

    func testMapsComponentStatuses() async throws {
        let expected: [(String, ServiceLevel)] = [
            ("under_maintenance", .maintenance), ("degraded_performance", .degraded), ("major_outage", .majorOutage), ("weird", .degraded),
        ]
        for (raw, level) in expected {
            StubUrlProtocol.handler = { _ in (200, summary(claudeCode: raw)) }

            let status = try await client.loadStatus()

            XCTAssertEqual(status.level, level, raw)
        }
    }

    func testFailsWhenClaudeCodeComponentIsGone() async {
        StubUrlProtocol.handler = { _ in (200, Data(#"{"components": [{"id": "x", "name": "claude.ai", "status": "operational"}]}"#.utf8)) }

        await assertThrows(.componentMissing)
    }

    func testMapsServerErrorToHttpError() async {
        StubUrlProtocol.handler = { _ in (503, Data()) }

        await assertThrows(.http(503))
    }

    func testMapsProxyLoginPageToUnexpectedResponse() async {
        StubUrlProtocol.handler = { _ in (200, Data("<html>proxy login</html>".utf8)) }

        await assertThrows(.unexpectedResponse)
    }

    private func assertThrows(_ expected: ClaudeServiceError, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await client.loadStatus()
            XCTFail("loadStatus должен был упасть", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ClaudeServiceError, expected, file: file, line: line)
        }
    }
}

/** summary.json как у status.claude.com: Claude Code среди других компонентов. */
func summary(claudeCode status: String, incidents: [String] = []) -> Data {
    Data("""
        {"status": {"indicator": "minor"},
         "components": [{"id": "console", "name": "Claude Console", "status": "degraded_performance"},
                        {"id": "cc", "name": "Claude Code", "status": "\(status)"}],
         "incidents": [\(incidents.joined(separator: ", "))]}
        """.utf8)
}

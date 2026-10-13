import XCTest
@testable import WorkStationKit

final class NetTests: XCTestCase {
    override func tearDown() {
        StubUrlProtocol.handler = nil
        super.tearDown()
    }

    func testSameServerMeansHttpsSameHostAndPort() {
        let jira = URL(string: "https://jira.example/rest/x")
        XCTAssertTrue(isSameServer(jira, URL(string: "https://JIRA.example:443/other")))
        XCTAssertFalse(isSameServer(jira, URL(string: "http://jira.example/rest/x")))
        XCTAssertFalse(isSameServer(jira, URL(string: "https://jira.example:8443/rest/x")))
        XCTAssertFalse(isSameServer(jira, URL(string: "https://jira.example.evil/rest/x")))
        XCTAssertFalse(isSameServer(URL(string: "http://jira.example/"), URL(string: "http://jira.example/")))
        XCTAssertFalse(isSameServer(nil, jira))
    }

    func testReadsBodyUpToLimit() async throws {
        StubUrlProtocol.handler = { _ in (200, Data(repeating: 7, count: 1000)) }

        let (bytes, _) = try await URLSession.stubbed().bytes(from: URL(string: "https://jira.example/")!)
        let body = try await readBody(bytes, maxBytes: 1000)

        XCTAssertEqual(body?.count, 1000)
    }

    func testStopsReadingBodyOverLimit() async throws {
        StubUrlProtocol.handler = { _ in (200, Data(repeating: 7, count: 1001)) }

        let (bytes, _) = try await URLSession.stubbed().bytes(from: URL(string: "https://jira.example/")!)
        let body = try await readBody(bytes, maxBytes: 1000)

        XCTAssertNil(body)
    }
}

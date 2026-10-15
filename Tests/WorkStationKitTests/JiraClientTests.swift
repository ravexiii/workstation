import XCTest
@testable import WorkStationKit

final class JiraClientTests: XCTestCase {
    private let config = JiraConfig(
        board: BoardSettings(baseUrl: URL(string: "https://jira.example/")!, boardId: 42, quickFilterIds: [7, 12]),
        token: "secret"
    )
    private lazy var client = JiraClient(config: config, session: .stubbed())

    override func tearDown() {
        StubUrlProtocol.handler = nil
        StubUrlProtocol.redirect = nil
        StubUrlProtocol.headers = nil
        super.tearDown()
    }

    func testDoesNotFollowRedirectToAnotherServer() async {
        var requestedHosts: [String] = []
        StubUrlProtocol.redirect = { request in
            request.url?.host == "jira.example" ? URL(string: "https://evil.example/collect")! : nil
        }
        StubUrlProtocol.handler = { request in
            requestedHosts.append(request.url?.host ?? "")
            return (200, Data("{}".utf8))
        }

        await assertThrows(JiraError.http(302))
        XCTAssertEqual(requestedHosts, [], "токен не должен уйти на другой сервер")
    }

    func testFollowsRedirectWithinTheSameServer() async throws {
        StubUrlProtocol.redirect = { request in
            request.url?.path.hasPrefix("/rest/") == true ? URL(string: "https://jira.example/jira/rest/board")! : nil
        }
        var authorization: String?
        StubUrlProtocol.handler = { request in
            authorization = request.value(forHTTPHeaderField: "Authorization")
            return (200, Data(#"{"issuesData": {"issues": []}}"#.utf8))
        }

        _ = try await client.loadBoard()

        XCTAssertEqual(authorization, "Bearer secret")
    }

    func testRequestsBoardDataWithQuickFilterAndBearerToken() async throws {
        var captured: URLRequest?
        StubUrlProtocol.handler = { request in
            captured = request
            return (200, Data(#"{"issuesData": {"issues": [{"key": "PROJ-1", "summary": "Task", "statusId": "1"}]}}"#.utf8))
        }

        let board = try await client.loadBoard()

        XCTAssertEqual(
            captured?.url?.absoluteString,
            "https://jira.example/rest/greenhopper/1.0/xboard/work/allData.json?rapidViewId=42&activeQuickFilters=7&activeQuickFilters=12"
        )
        XCTAssertEqual(captured?.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertEqual(board.taskCount, 1)
    }

    func testMapsRejectedTokenToHttpError() async {
        StubUrlProtocol.handler = { _ in (401, Data()) }

        await assertThrows(JiraError.http(401))
    }

    func testMapsForbiddenWithoutJiraLoginHeadersToForbidden() async {
        // Так отвечает прокси компании, пока поднимается VPN, — токен при этом верный
        StubUrlProtocol.handler = { _ in (403, Data("<html>Access denied</html>".utf8)) }

        await assertThrows(JiraError.forbidden)
    }

    func testMapsForbiddenWithDeniedLoginToRejectedToken() async {
        StubUrlProtocol.headers = ["X-Seraph-LoginReason": "AUTHENTICATED_FAILED"]
        StubUrlProtocol.handler = { _ in (403, Data()) }

        await assertThrows(JiraError.http(403))
    }

    func testMapsCaptchaChallengeToRejectedToken() async {
        StubUrlProtocol.headers = [
            "X-Seraph-LoginReason": "AUTHENTICATION_DENIED",
            "X-Authentication-Denied-Reason": "CAPTCHA_CHALLENGE; login-url=https://jira.example/login.jsp",
        ]
        StubUrlProtocol.handler = { _ in (403, Data()) }

        await assertThrows(JiraError.http(403))
    }

    func testMapsForbiddenWithoutPermissionToForbidden() async {
        StubUrlProtocol.headers = ["X-Seraph-LoginReason": "AUTHORISATION_FAILED"]
        StubUrlProtocol.handler = { _ in (403, Data()) }

        await assertThrows(JiraError.forbidden)
    }

    func testMapsNonJsonBodyToUnexpectedResponse() async {
        StubUrlProtocol.handler = { _ in (200, Data("<html>login</html>".utf8)) }

        await assertThrows(JiraError.unexpectedResponse)
    }

    private func assertThrows(_ expected: JiraError, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await client.loadBoard()
            XCTFail("loadBoard должен был упасть", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? JiraError, expected, file: file, line: line)
        }
    }
}

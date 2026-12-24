import XCTest
@testable import WorkStationKit

final class JiraCloudClientTests: XCTestCase {
    private let board = BoardSettings(
        baseUrl: URL(string: "https://acme.atlassian.net/")!, boardId: 12, quickFilterIds: [34],
        deployment: .cloud, email: "me@acme.com"
    )
    private let requests = RequestLog()

    override func tearDown() {
        StubUrlProtocol.handler = nil
        super.tearDown()
    }

    func testLoadsKanbanBoardThroughQuickFilterAcrossPages() async throws {
        route(boardType: "kanban")

        let result = try await client().loadBoard()

        XCTAssertEqual(result.columns.map(\.name), ["In Progress", "To Do"])
        XCTAssertEqual(result.columns.first?.tasks, [JiraTask(key: "AC-2", summary: "Second", type: "Bug", priority: "High")])
        XCTAssertEqual(result.columns.last?.tasks.map(\.key), ["AC-1", "AC-3"])
        let issueRequests = requests.all.filter { $0.url?.path == "/rest/software/1.0/board/12/issue" }
        XCTAssertEqual(issueRequests.count, 2, "вторая страница — по nextPageToken")
        XCTAssertEqual(query(issueRequests[0], "jql"), "(assignee = currentUser())", "ORDER BY из быстрого фильтра убран")
        XCTAssertEqual(query(issueRequests[1], "nextPageToken"), "page-2")
        let credentials = Data("me@acme.com:secret".utf8).base64EncodedString()
        XCTAssertTrue(requests.all.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Basic \(credentials)" })
    }

    func testShowsOnlyActiveSprintOfScrumBoard() async throws {
        route(boardType: "scrum", activeSprints: #"[{"id": 7, "name": "Sprint 7", "state": "active"}]"#)

        let result = try await client().loadBoard()

        XCTAssertEqual(result.sprintName, "Sprint 7")
        XCTAssertTrue(requests.all.contains { $0.url?.path == "/rest/software/1.0/board/12/sprint/7/issue" })
        XCTAssertFalse(requests.all.contains { $0.url?.path == "/rest/software/1.0/board/12/issue" })
        XCTAssertEqual(query(requests.all.first { $0.url?.path == "/rest/agile/1.0/board/12/sprint" }, "state"), "active")
    }

    func testScrumBoardWithoutActiveSprintIsEmpty() async throws {
        route(boardType: "scrum", activeSprints: "[]")

        let result = try await client().loadBoard()

        XCTAssertEqual(result.taskCount, 0)
        XCTAssertFalse(requests.all.contains { $0.url?.path.hasSuffix("/issue") == true })
    }

    func testFallsBackToAgileApiWhenSiteHasNoSoftwareApi() async throws {
        route(boardType: "kanban", softwareApi: false)

        let result = try await client().loadBoard()

        XCTAssertEqual(result.taskCount, 3)
        XCTAssertEqual(requests.all.filter { $0.url?.path == "/rest/agile/1.0/board/12/issue" }.compactMap { query($0, "startAt") }, ["0", "2"])
    }

    func testStopsWhenServerKeepsSendingEmptyPages() async throws {
        let requests = requests
        StubUrlProtocol.handler = { request in
            requests.append(request)
            switch request.url?.path ?? "" {
            case "/rest/agile/1.0/board/12": return (200, Data(#"{"type": "kanban"}"#.utf8))
            case "/rest/agile/1.0/board/12/configuration": return (200, Data(#"{"columnConfig": {"columns": []}}"#.utf8))
            case "/rest/agile/1.0/board/12/quickfilter/34": return (200, Data(#"{"jql": "x = 1"}"#.utf8))
            default: return (200, Data(#"{"isLast": false, "nextPageToken": "again", "issues": []}"#.utf8))
            }
        }

        let result = try await client().loadBoard()

        XCTAssertEqual(result.taskCount, 0)
        XCTAssertLessThanOrEqual(requests.all.filter { $0.url?.path.hasSuffix("/issue") == true }.count, 2)
    }

    func testFallsBackOnOtherClientErrorsButNotOnRejectedToken() async throws {
        route(boardType: "kanban", softwareApi: true)
        let requests = requests
        let previous = StubUrlProtocol.handler
        StubUrlProtocol.handler = { request in
            if request.url?.path.hasPrefix("/rest/software/") == true {
                requests.append(request)
                return (410, Data())
            }
            return try previous!(request)
        }

        let result = try await client().loadBoard()

        XCTAssertEqual(result.taskCount, 3)
    }

    func testProxyAuthenticationDoesNotRetryThroughAgileApi() async {
        route(boardType: "kanban")
        let previous = StubUrlProtocol.handler
        StubUrlProtocol.handler = { request in
            if request.url?.path.hasPrefix("/rest/software/") == true {
                return (407, Data("Proxy authentication required".utf8))
            }
            return try previous!(request)
        }

        do {
            _ = try await client().loadBoard()
            XCTFail("Ожидался ответ прокси")
        } catch {
            XCTAssertEqual(error as? JiraError, .http(407))
        }
        XCTAssertFalse(requests.all.contains { $0.url?.path == "/rest/agile/1.0/board/12/issue" })
    }

    func testRejectedTokenIsHttpError() async {
        StubUrlProtocol.handler = { _ in (401, Data()) }

        do {
            _ = try await client().loadBoard()
            XCTFail("должно было упасть")
        } catch {
            XCTAssertEqual(error as? JiraError, .http(401))
        }
    }

    func testMakesClientForDeployment() {
        XCTAssertTrue(makeTaskSource(JiraConfig(board: board, token: "t")) is JiraCloudClient)
        XCTAssertTrue(makeTaskSource(JiraConfig(board: board.with(deployment: .server), token: "t")) is JiraClient)
    }

    private func client() -> JiraCloudClient {
        JiraCloudClient(config: JiraConfig(board: board, token: "secret"), session: .stubbed())
    }

    private func route(boardType: String, activeSprints: String = "[]", softwareApi: Bool = true) {
        let requests = requests
        StubUrlProtocol.handler = { request in
            requests.append(request)
            let path = request.url?.path ?? ""
            let token = query(request, "nextPageToken")
            let startAt = query(request, "startAt")
            let body: String
            switch path {
            case "/rest/agile/1.0/board/12":
                body = #"{"id": 12, "type": "\#(boardType)"}"#
            case "/rest/agile/1.0/board/12/configuration":
                body = #"{"columnConfig": {"columns": [{"name": "To Do", "statuses": [{"id": "1"}]}, {"name": "In Progress", "statuses": [{"id": "3"}]}]}}"#
            case "/rest/agile/1.0/board/12/quickfilter/34":
                body = #"{"id": 34, "jql": "assignee = currentUser() ORDER BY Rank ASC"}"#
            case "/rest/agile/1.0/board/12/sprint":
                body = #"{"isLast": true, "values": \#(activeSprints)}"#
            case _ where path.hasPrefix("/rest/software/") && !softwareApi:
                return (404, Data())
            case "/rest/software/1.0/board/12/issue", "/rest/software/1.0/board/12/sprint/7/issue":
                body = token == nil
                    ? #"{"isLast": false, "nextPageToken": "page-2", "issues": [\#(issue(1, status: "1")), \#(issue(2, status: "3"))]}"#
                    : #"{"isLast": true, "issues": [\#(issue(3, status: "1"))]}"#
            case "/rest/agile/1.0/board/12/issue":
                body = startAt == "0"
                    ? #"{"startAt": 0, "total": 3, "issues": [\#(issue(1, status: "1")), \#(issue(2, status: "3"))]}"#
                    : #"{"startAt": 2, "total": 3, "issues": [\#(issue(3, status: "1"))]}"#
            default:
                return (404, Data())
            }
            return (200, Data(body.utf8))
        }
    }

}

private func issue(_ number: Int, status: String) -> String {
    let names = [1: "First", 2: "Second", 3: "Third"]
    return #"{"key": "AC-\#(number)", "fields": {"summary": "\#(names[number]!)", "status": {"id": "\#(status)"}, "#
        + #""issuetype": {"id": "10\#(number)", "name": "\#(number == 2 ? "Bug" : "Task")"}, "priority": {"id": "2", "name": "High"}}}"#
}

private func query(_ request: URLRequest?, _ name: String) -> String? {
    request?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == name }?.value
}

/** Запросы из нескольких параллельных задач клиента. */
final class RequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []

    func append(_ request: URLRequest) { lock.withLock { requests.append(request) } }
    var all: [URLRequest] { lock.withLock { requests } }
}

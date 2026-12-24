import XCTest
@testable import WorkStationKit

final class JiraConfigTests: XCTestCase {

    func testTaskUrlUsesSelectedKeyAndKeepsJiraContextAndPort() throws {
        let board = try parseBoardUrl("https://example.com:8443/jira/secure/RapidBoard.jspa?rapidView=5&quickFilter=1")
        XCTAssertEqual(board.taskUrl(for: "APP-1287")?.absoluteString, "https://example.com:8443/jira/browse/APP-1287")
        XCTAssertEqual(board.taskUrl(for: "APP-1301")?.absoluteString, "https://example.com:8443/jira/browse/APP-1301")
    }

    func testCloudTaskUrlOpensIssueInsteadOfBoard() throws {
        let board = try parseBoardUrl("https://acme.atlassian.net/jira/software/c/projects/TEAM/boards/12")
        XCTAssertEqual(board.taskUrl(for: "TEAM_2-42")?.absoluteString, "https://acme.atlassian.net/browse/TEAM_2-42")
    }

    func testTaskUrlRejectsUnsafeInput() throws {
        let board = try parseBoardUrl("https://jira.example.com/boards/2")
        for key in ["", "APP", "APP-1\n", "../APP-1", "APP-1?query", "APP-1#fragment", "https://other.example/APP-1"] {
            XCTAssertNil(board.taskUrl(for: key), key)
        }
        for address in ["http://jira.example.com/", "https://me@jira.example.com/", "https://jira.example.com/?x=1"] {
            let invalid = BoardSettings(baseUrl: try XCTUnwrap(URL(string: address)), boardId: 1, quickFilterIds: [])
            XCTAssertNil(invalid.taskUrl(for: "APP-1"))
        }
    }

    func testParsesBoardUrlFromBrowser() throws {
        let board = try parseBoardUrl(" https://jira.example.com/secure/RapidBoard.jspa?rapidView=42&projectKey=PROJ&quickFilter=7\n")

        XCTAssertEqual(board, BoardSettings(baseUrl: URL(string: "https://jira.example.com/")!, boardId: 42, quickFilterIds: [7]))
        XCTAssertEqual(board.summary, "jira.example.com · доска 42 · фильтр 7")
    }

    func testKeepsAllQuickFiltersAndJiraContextPath() throws {
        let board = try parseBoardUrl("https://example.com:8443/jira/secure/RapidBoard.jspa?rapidView=5&quickFilter=1&quickFilter=2")

        XCTAssertEqual(board, BoardSettings(baseUrl: URL(string: "https://example.com:8443/jira/")!, boardId: 5, quickFilterIds: [1, 2]))
    }

    func testBoardWithoutQuickFilterShowsWholeBoard() throws {
        let board = try parseBoardUrl("https://jira.example.com/secure/RapidBoard.jspa?rapidView=42")

        XCTAssertEqual(board.quickFilterIds, [])
        XCTAssertEqual(board.summary, "jira.example.com · доска 42 · без фильтра")
    }

    func testRejectsLinksThatAreNotBoards() {
        for text in ["", "jira.example.com", "https://jira.example.com/browse/PROJ-1", "https://jira.example.com/secure/RapidBoard.jspa?rapidView=abc"] {
            XCTAssertThrowsError(try parseBoardUrl(text), text) { error in
                XCTAssertEqual(error as? JiraConfigError, .invalidBoardUrl(text), text)
            }
        }
    }

    func testRejectsPlainHttp() {
        let text = "http://jira.example.com/secure/RapidBoard.jspa?rapidView=42"

        XCTAssertThrowsError(try parseBoardUrl(text)) { error in
            XCTAssertEqual(error as? JiraConfigError, .insecureBaseUrl(text))
        }
    }

    func testEnvironmentTokenOverridesStored() throws {
        XCTAssertEqual(try resolveToken(stored: "keychain", environment: ["JIRA_TOKEN": " env "]), "env")
        XCTAssertEqual(try resolveToken(stored: "keychain", environment: [:]), "keychain")
    }

    func testFailsWithoutToken() {
        XCTAssertThrowsError(try resolveToken(stored: "  ", environment: ["JIRA_TOKEN": ""])) { error in
            XCTAssertEqual(error as? JiraConfigError, .missingToken)
        }
    }

    func testSavesBoardSettingsWithoutToken() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        let board = BoardSettings(baseUrl: URL(string: "https://jira.example.com/")!, boardId: 42, quickFilterIds: [7])

        XCTAssertThrowsError(try loadBoardSettings(paths: paths)) { error in
            XCTAssertEqual(error as? JiraConfigError, .notConfigured)
        }
        try saveBoardSettings(board, paths: paths)

        XCTAssertEqual(try loadBoardSettings(paths: paths), board)
        XCTAssertEqual(paths.configFile.path, paths.home.path + "/Library/Application Support/WorkStation/config.json")
    }

    func testAcceptsUpperCaseScheme() throws {
        let board = try parseBoardUrl("HTTPS://jira.example.com/secure/RapidBoard.jspa?rapidView=42")

        XCTAssertEqual(board.baseUrl.absoluteString, "https://jira.example.com/")
    }

    func testRefusesHandEditedHttpConfig() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        try FileManager.default.createDirectory(at: paths.supportDirectory, withIntermediateDirectories: true)
        try Data(#"{"baseUrl": "http://jira.example.com/", "boardId": 42}"#.utf8).write(to: paths.configFile)

        XCTAssertThrowsError(try loadBoardSettings(paths: paths)) { error in
            XCTAssertEqual(error as? JiraConfigError, .insecureBaseUrl("http://jira.example.com/"))
        }
    }
}

final class JiraDeploymentTests: XCTestCase {
    func testParsesCloudBoardUrls() throws {
        let board = try parseBoardUrl("https://acme.atlassian.net/jira/software/c/projects/AC/boards/12?quickFilter=34&quickFilter=35")

        XCTAssertEqual(board.deployment, .cloud)
        XCTAssertEqual(board.baseUrl.absoluteString, "https://acme.atlassian.net/")
        XCTAssertEqual(board.boardId, 12)
        XCTAssertEqual(board.quickFilterIds, [34, 35])
        XCTAssertEqual(try parseBoardUrl("https://acme.atlassian.net/jira/software/projects/AC/boards/5").boardId, 5)
    }

    func testServerBoardUrlStaysServer() throws {
        let board = try parseBoardUrl("https://jira.example.com/jira/secure/RapidBoard.jspa?rapidView=42&quickFilter=7")

        XCTAssertEqual(board.deployment, .server)
        XCTAssertEqual(board.baseUrl.absoluteString, "https://jira.example.com/jira/")
    }

    func testOldConfigWithoutDeploymentIsServer() throws {
        let data = Data(#"{"baseUrl":"https://jira.example.com/","boardId":42,"quickFilterIds":[7]}"#.utf8)

        let board = try JSONDecoder().decode(BoardSettings.self, from: data)

        XCTAssertEqual(board.deployment, .server)
        XCTAssertNil(board.email)
        XCTAssertEqual(try JSONDecoder().decode(BoardSettings.self, from: JSONEncoder().encode(board.with(email: "me@x.com"))).email, "me@x.com")
    }

    func testCloudTokenBelongsToAccount() throws {
        let cloud = try parseBoardUrl("https://acme.atlassian.net/jira/software/projects/AC/boards/12").with(email: "me@acme.com")

        XCTAssertEqual(tokenAccount(cloud), "acme.atlassian.net|me@acme.com")
        XCTAssertEqual(tokenAccount(try parseBoardUrl("https://jira.example.com/secure/RapidBoard.jspa?rapidView=1")), "jira.example.com")
    }
}

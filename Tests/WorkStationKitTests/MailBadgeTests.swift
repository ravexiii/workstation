import XCTest
@testable import WorkStationKit

final class MailBadgeTests: XCTestCase {
    private let renderer = TaskBoardRenderer()
    private let board = TaskBoard(sprintName: "Sprint 63", columns: [TaskColumn(name: "In Progress", tasks: (1...12).map {
        JiraTask(key: "PROJ-\($0)", summary: "Длинное описание задачи номер \($0), чтобы страниц стало несколько", type: "Bug", priority: nil)
    })])
    private let updatedAt = Date(timeIntervalSince1970: 1_800_000_000)

    func testShowsCountUpToTwoDigits() {
        XCTAssertEqual(MailBadge.text(.unread(0)), "0")
        XCTAssertEqual(MailBadge.text(.unread(7)), "7")
        XCTAssertEqual(MailBadge.text(.unread(99)), "99")
        XCTAssertEqual(MailBadge.text(.unread(150)), "99+")
        XCTAssertEqual(MailBadge.text(.loginRequired), "вход")
        XCTAssertEqual(MailBadge.text(.unavailable), "—")
    }

    func testBadgeIsOnEveryPage() throws {
        let one = try renderer.renderPages(board, claude: sampleClaudeStatus(), mail: .unread(1), updatedAt: updatedAt)
        let two = try renderer.renderPages(board, claude: sampleClaudeStatus(), mail: .unread(2), updatedAt: updatedAt)
        let again = try renderer.renderPages(board, claude: sampleClaudeStatus(), mail: .unread(2), updatedAt: updatedAt)

        XCTAssertGreaterThan(one.count, 1)
        XCTAssertEqual(two, again)
        zip(one, two).forEach { XCTAssertNotEqual($0, $1, "значок почты есть на каждой странице") }
    }

    func testBadgeSitsInHeaderAndDoesNotTakeRoomFromTasks() throws {
        for status: MailStatus in [.unread(0), .unread(150), .loginRequired, .unavailable] {
            XCTAssertEqual(try renderer.renderPages(board, mail: status, updatedAt: updatedAt).count, renderer.layOut(board).count)
        }
    }
}

import XCTest
@testable import WorkStationKit

final class AgentStatusTests: XCTestCase {
    private let updatedAt = Date(timeIntervalSince1970: 1_800_000_000)

    func testDescribesBoardAndMail() {
        let status = AgentStatus(board: .shown(taskCount: 9, updatedAt: updatedAt), mail: .status(.unread(60)))

        XCTAssertEqual(status.boardLine, "Доска: задач 9, обновлена в \(time(updatedAt))")
        XCTAssertEqual(status.mailLine, "Почта: непрочитанных 60")
        XCTAssertFalse(status.needsAttention)
    }

    func testWindowShowsStatesWithoutPrefix() {
        let status = AgentStatus(board: .tokenRejected, mail: .status(.unread(3)))

        XCTAssertEqual(status.boardText, "Jira не приняла токен")
        XCTAssertEqual(status.mailText, "непрочитанных 3")
    }

    func testSaysWhenBoardIsHidden() {
        var status = AgentStatus(board: .shown(taskCount: 9, updatedAt: updatedAt))
        status.isBoardHidden = true

        XCTAssertEqual(status.boardLine, "Доска: скрыта, на LCD заставка")
    }

    func testAsksForActionWhenLoginIsNeeded() {
        XCTAssertTrue(AgentStatus(mail: .status(.loginRequired)).needsAttention)
        XCTAssertTrue(AgentStatus(board: .tokenRejected).needsAttention)
        XCTAssertEqual(AgentStatus(mail: .status(.loginRequired)).mailLine, "Почта: нужно войти заново")
        XCTAssertEqual(AgentStatus(board: .tokenRejected).boardLine, "Доска: Jira не приняла токен")
    }

    func testDescribesWaitingAndMissingStates() {
        XCTAssertEqual(AgentStatus().boardLine, "Доска: загружается…")
        XCTAssertEqual(AgentStatus().mailLine, "Почта: проверяю…")
        XCTAssertEqual(AgentStatus(mail: .notConnected).mailLine, "Почта: не подключена")
        XCTAssertEqual(AgentStatus(mail: .status(.unavailable)).mailLine, "Почта: нет связи — Mac вне сети компании?")
        XCTAssertEqual(AgentStatus(board: .failed("Нет связи с Jira")).boardLine, "Доска: Нет связи с Jira")
    }

    private func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

import XCTest
@testable import WorkStationKit

final class LcdScreenTests: XCTestCase {
    private let store = LcdContentStore()
    private lazy var screen = LcdScreen(store: store)
    private let board = TaskBoard(sprintName: nil, columns: [TaskColumn(name: "In Progress", tasks: [
        JiraTask(key: "PROJ-1", summary: "Задача", type: nil, priority: nil),
    ])])
    private let now = Date()

    func testLateResultOfPreviousBoardIsDiscarded() async throws {
        let count = try await screen.show(board: board, updatedAt: now) { false }
        XCTAssertEqual(count, 0)
        XCTAssertNil(store.current())
    }

    func testKeepsClaudeUntilBoardArrives() async throws {
        try await screen.show(claude: sampleClaudeStatus(), now: now)
        XCTAssertNil(store.current())

        _ = try await screen.show(board: board, updatedAt: now)

        XCTAssertEqual(store.current(), try expectedContent(claude: sampleClaudeStatus()))
    }

    func testShowsSessionStateChangeAtOnce() async throws {
        _ = try await screen.show(board: board, updatedAt: now)
        try await screen.show(claude: sampleClaudeStatus(state: .working), now: now)

        try await screen.show(claude: sampleClaudeStatus(state: .attention), now: now.addingTimeInterval(1))

        XCTAssertEqual(store.current(), try expectedContent(claude: sampleClaudeStatus(state: .attention)))
    }

    func testThrottlesNumbersToSpareUsbUploads() async throws {
        _ = try await screen.show(board: board, updatedAt: now)
        try await screen.show(claude: sampleClaudeStatus(context: 10), now: now)

        try await screen.show(claude: sampleClaudeStatus(context: 20), now: now.addingTimeInterval(10))
        XCTAssertEqual(store.current(), try expectedContent(claude: sampleClaudeStatus(context: 10)))

        try await screen.show(claude: sampleClaudeStatus(context: 20), now: now.addingTimeInterval(31))
        XCTAssertEqual(store.current(), try expectedContent(claude: sampleClaudeStatus(context: 20)))
    }

    func testRedrawsPagesWhenMailCountChanges() async throws {
        _ = try await screen.show(board: board, updatedAt: now)

        try await screen.show(mail: .unread(3))

        XCTAssertEqual(store.current(), .pages(try TaskBoardRenderer().renderPages(board, mail: .unread(3), updatedAt: now)))
    }

    func testShowsNewMailOverBoardForGivenTime() async throws {
        _ = try await screen.show(board: board, updatedAt: now)
        let mail = NewMail(sender: "Иванов Пётр", subject: "Отчёт", receivedAt: now, preview: nil)

        try await screen.show(newMail: mail, for: 15, now: now)

        XCTAssertEqual(store.overlay(at: now), try NewMailPage().render(mail, status: nil, shownFor: 15, now: now))
        XCTAssertNil(store.overlay(at: now.addingTimeInterval(15)))
    }

    func testShowsErrorOnlyWhenThereIsNoBoardYet() async throws {
        await screen.showErrorIfNoBoard(title: "Jira", text: "Нет сети")
        XCTAssertEqual(store.current(), .error(title: "Jira", text: "Нет сети"))

        _ = try await screen.show(board: board, updatedAt: now)
        await screen.showErrorIfNoBoard(title: "Jira", text: "Нет сети")

        XCTAssertTrue(store.hasBoard)
    }

    private func expectedContent(claude: ClaudeStatus) throws -> LcdContent {
        .pages(try TaskBoardRenderer().renderPages(board, claude: claude, updatedAt: now))
    }
}

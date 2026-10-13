import ImageIO
import XCTest
@testable import WorkStationKit

final class TaskBoardRendererTests: XCTestCase {
    private let renderer = TaskBoardRenderer()

    func testSplitsLongBoardIntoLcdSizedPages() throws {
        let board = TaskBoard(sprintName: "Sprint 63", columns: [TaskColumn(name: "In Progress", tasks: longTasks(30))])

        let pages = try renderer.renderPages(board, updatedAt: Date())

        XCTAssertGreaterThan(pages.count, 1)
        XCTAssertLessThanOrEqual(pages.count, maxLcdPages)
        try pages.forEach { try assertLcdSizedPng($0) }
    }

    func testFitsSmallBoardOnOnePage() throws {
        let board = TaskBoard(sprintName: nil, columns: [TaskColumn(name: "In Progress", tasks: longTasks(3))])

        XCTAssertEqual(try renderer.renderPages(board, updatedAt: Date()).count, 1)
    }

    func testRendersEmptyBoardAsSinglePage() throws {
        let pages = try renderer.renderPages(TaskBoard(sprintName: nil, columns: []), updatedAt: Date())

        XCTAssertEqual(pages.count, 1)
        try assertLcdSizedPng(pages[0])
    }

    func testCapsPagesWhenBoardIsHuge() throws {
        let board = TaskBoard(sprintName: nil, columns: [TaskColumn(name: "Backlog", tasks: longTasks(200))])

        XCTAssertEqual(try renderer.renderPages(board, updatedAt: Date()).count, maxLcdPages)
    }

    func testKeepsEveryTaskInOrderAcrossPages() {
        let board = TaskBoard(sprintName: nil, columns: [
            TaskColumn(name: "In Progress", tasks: longTasks(4)),
            TaskColumn(name: "Backlog", tasks: longTasks(20, from: 5)),
        ])

        let keys = renderer.layOut(board).joined().compactMap { item -> String? in
            if case .task(let task, _) = item.kind { return task.key }
            return nil
        }

        XCTAssertEqual(keys, (1...24).map { "PROJ-\($0)" })
    }

    func testRepeatsColumnHeaderOnContinuationPagesAndNeverEndsPageWithIt() {
        let board = TaskBoard(sprintName: nil, columns: [
            TaskColumn(name: "In Progress", tasks: longTasks(4)),
            TaskColumn(name: "Backlog", tasks: longTasks(20, from: 5)),
        ])

        let pages = renderer.layOut(board)

        XCTAssertGreaterThan(pages.count, 1)
        for page in pages {
            guard case .columnHeader = page.first?.kind else { return XCTFail("страница начинается не с заголовка колонки") }
            XCTAssertTrue(page.last?.isTask ?? false, "заголовок колонки остался внизу страницы без задач")
        }
    }

    func testPutsClaudeCardAtBottomOfEveryPage() throws {
        let board = TaskBoard(sprintName: nil, columns: [
            TaskColumn(name: "In Progress", tasks: longTasks(4)),
            TaskColumn(name: "Backlog", tasks: longTasks(12, from: 5)),
        ])

        let pages = renderer.layOut(board, claude: sampleClaudeStatus())

        XCTAssertGreaterThan(pages.count, 1)
        XCTAssertEqual(pages.joined().filter(\.isTask).count, board.taskCount)
        for page in pages {
            try assertCardAtBottom(page)
            XCTAssertTrue(page.dropLast().last?.isTask ?? false, "заголовок колонки остался над карточкой без задач")
        }
    }

    func testCardTakesRoomFromTasksNotTheOtherWayRound() {
        let board = boardOf(16)

        let withCard = renderer.layOut(board, claude: sampleClaudeStatus())
        let withoutCard = renderer.layOut(board)

        XCTAssertGreaterThanOrEqual(withCard.count, withoutCard.count)
        XCTAssertLessThan(withCard[0].filter(\.isTask).count, withoutCard[0].filter(\.isTask).count)
    }

    func testKeepsCardOnEveryPageOfHugeBoard() throws {
        let board = TaskBoard(sprintName: nil, columns: [TaskColumn(name: "Backlog", tasks: longTasks(200))])

        let pages = renderer.layOut(board, claude: sampleClaudeStatus())

        XCTAssertEqual(pages.count, maxLcdPages)
        try pages.forEach { try assertCardAtBottom($0) }
    }

    func testShowsClaudeCardOnEmptyBoard() throws {
        let pages = renderer.layOut(TaskBoard(sprintName: nil, columns: []), claude: sampleClaudeStatus())

        XCTAssertEqual(pages.count, 1)
        XCTAssertEqual(pages[0].first?.kind, .empty)
        try assertCardAtBottom(pages[0])
    }

    func testRendersSameContentToSameBytesSoUnchangedPagesAreNotReuploaded() throws {
        let board = TaskBoard(sprintName: "Sprint 63", columns: [TaskColumn(name: "In Progress", tasks: longTasks(8))])
        let updatedAt = Date()

        let first = try renderer.renderPages(board, claude: sampleClaudeStatus(), updatedAt: updatedAt)
        let again = try renderer.renderPages(board, claude: sampleClaudeStatus(), updatedAt: updatedAt)
        let changed = try renderer.renderPages(board, claude: sampleClaudeStatus(context: 60), updatedAt: updatedAt)

        XCTAssertGreaterThan(first.count, 1)
        XCTAssertEqual(first, again)
        XCTAssertEqual(changed.count, first.count)
        zip(first, changed).forEach { XCTAssertNotEqual($0, $1, "карточка есть на каждой странице — меняются все") }
        try changed.forEach { try assertLcdSizedPng($0) }
    }

    private func boardOf(_ taskCount: Int) -> TaskBoard {
        TaskBoard(sprintName: nil, columns: [TaskColumn(name: "Backlog", tasks: longTasks(taskCount))])
    }

    /** Карточка — последний элемент страницы, прижата к футеру и не налезает на задачи над ней. */
    private func assertCardAtBottom(_ page: [PageItem], file: StaticString = #filePath, line: UInt = #line) throws {
        let card = try XCTUnwrap(page.last, file: file, line: line)
        guard case .claude = card.kind else { return XCTFail("последний элемент — не карточка Claude", file: file, line: line) }
        if let previous = page.dropLast().last {
            XCTAssertLessThanOrEqual(previous.top + previous.height, card.top, file: file, line: line)
        }
        XCTAssertEqual(card.top + card.height, renderer.contentBottom, accuracy: 0.001, file: file, line: line)
    }

    private func longTasks(_ count: Int, from first: Int = 1) -> [JiraTask] {
        (first..<first + count).map {
            JiraTask(key: "PROJ-\($0)", summary: "Очень длинное описание задачи номер \($0), которое не влезает в одну строку", type: "Bug", priority: "Major")
        }
    }

    private func assertLcdSizedPng(_ png: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil), file: file, line: line)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), file: file, line: line)
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.png", file: file, line: line)
        XCTAssertEqual(image.width, 600, file: file, line: line)
        XCTAssertEqual(image.height, 1024, file: file, line: line)
    }
}

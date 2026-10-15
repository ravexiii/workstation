import XCTest
@testable import WorkStationKit

final class IslandTickerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let board = TaskBoard(sprintName: "Спринт 42", columns: [
        TaskColumn(name: "In Progress", tasks: [
            JiraTask(key: "PAY-1", summary: "Отмена после таймаута", type: nil, priority: nil),
            JiraTask(key: "PAY-2", summary: "Чек при частичной выдаче", type: nil, priority: nil),
        ]),
        TaskColumn(name: "To Do", tasks: [JiraTask(key: "PAY-3", summary: "Логи принтера", type: nil, priority: nil)]),
    ])

    func testShowsFreshMailFirstThenTasksInProgress() {
        let mail = NewMail(sender: "Иванов Пётр", subject: "Отчёт за квартал", receivedAt: now.addingTimeInterval(-60), preview: nil)

        let items = islandTickerItems(board: board, newMail: mail, now: now)

        XCTAssertEqual(items, [
            IslandTickerItem(kind: .mail, title: "Иванов Пётр", detail: "Отчёт за квартал"),
            IslandTickerItem(kind: .task, title: "PAY-1", detail: "Отмена после таймаута"),
            IslandTickerItem(kind: .task, title: "PAY-2", detail: "Чек при частичной выдаче"),
        ])
    }

    func testOldMailIsNoLongerNews() {
        let old = NewMail(sender: "Иванов Пётр", subject: "Отчёт", receivedAt: now.addingTimeInterval(-2 * 60 * 60), preview: nil)

        XCTAssertEqual(islandTickerItems(board: board, newMail: old, now: now).map(\.kind), [.task, .task])
    }

    func testKeepsTheLoopShort() {
        let many = TaskBoard(sprintName: nil, columns: [
            TaskColumn(name: "In Progress", tasks: (1...20).map { JiraTask(key: "PAY-\($0)", summary: "Задача", type: nil, priority: nil) }),
        ])

        XCTAssertEqual(islandTickerItems(board: many, newMail: nil, now: now).count, 5)
    }

    func testNothingToShowWithoutBoardAndMail() {
        XCTAssertEqual(islandTickerItems(board: nil, newMail: nil, now: now), [])
        XCTAssertEqual(islandTickerItems(board: TaskBoard(sprintName: nil, columns: []), newMail: nil, now: now), [])
    }

    func testTurnsOverEverySixSecondsAndWrapsAround() {
        XCTAssertEqual(islandTickerIndex(count: 3, time: 0), 0)
        XCTAssertEqual(islandTickerIndex(count: 3, time: 5.9), 0)
        XCTAssertEqual(islandTickerIndex(count: 3, time: 6), 1)
        XCTAssertEqual(islandTickerIndex(count: 3, time: 18), 0)
        XCTAssertEqual(islandTickerIndex(count: 0, time: 18), 0)
    }
}

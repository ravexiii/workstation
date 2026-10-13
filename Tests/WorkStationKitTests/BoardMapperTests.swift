import XCTest
@testable import WorkStationKit

final class BoardMapperTests: XCTestCase {

    // Тот же ответ, что в BoardDataMapperTest Android-модуля: id то строками, то числами, null в полях
    private let allDataJson = """
        {
          "rapidViewId": 42,
          "columnsData": {
            "rapidViewId": 42,
            "columns": [
              {"id": 1, "name": "To Do", "statusIds": ["1", "10000"]},
              {"id": 2, "name": "In Progress", "statusIds": [3]},
              {"id": 3, "name": "Review", "statusIds": ["10100"]}
            ]
          },
          "issuesData": {
            "issues": [
              {"id": 11, "key": "PROJ-1", "summary": "Started", "statusId": "3", "typeId": "10", "priorityId": "3", "hidden": false, "extraFields": []},
              {"id": 12, "key": "PROJ-2", "summary": "Todo", "statusId": "10000", "typeId": "1", "priorityId": null},
              {"id": 13, "key": "PROJ-3", "summary": "Hidden", "statusId": "1", "hidden": true},
              {"id": 14, "key": "PROJ-4", "summary": null, "statusId": "999", "typeId": "404"}
            ]
          },
          "sprintsData": {
            "sprints": [
              {"id": 2, "name": "Sprint 43", "state": "FUTURE"},
              {"id": 1, "name": "Sprint 42", "state": "ACTIVE"}
            ]
          },
          "entityData": {
            "types": {"1": {"typeName": "Bug"}, "10": {"typeName": "Story", "typeUrl": "https://jira/icon"}},
            "priorities": {"3": {"priorityName": "Major"}}
          }
        }
        """

    func testGroupsVisibleIssuesByBoardColumnsAndDropsEmptyOnes() throws {
        let board = try decodeBoard(allDataJson)

        XCTAssertEqual(board.columns, [
            TaskColumn(name: "In Progress", tasks: [JiraTask(key: "PROJ-1", summary: "Started", type: "Story", priority: "Major")]),
            TaskColumn(name: "To Do", tasks: [JiraTask(key: "PROJ-2", summary: "Todo", type: "Bug", priority: nil)]),
            TaskColumn(name: unmappedColumnName, tasks: [JiraTask(key: "PROJ-4", summary: "", type: nil, priority: nil)]),
        ])
        XCTAssertEqual(board.taskCount, 3)
    }

    func testPutsInProgressFirstAndBacklogLastKeepingBoardOrderOtherwise() throws {
        let board = try decodeBoard("""
            {
              "columnsData": {"columns": [
                {"name": "Backlog", "statusIds": ["1"]},
                {"name": "Analysis", "statusIds": ["2"]},
                {"name": "In Progress (development)", "statusIds": ["3"]},
                {"name": "Review", "statusIds": ["4"]}
              ]},
              "issuesData": {"issues": [
                {"key": "PROJ-1", "statusId": "1"},
                {"key": "PROJ-2", "statusId": "2"},
                {"key": "PROJ-3", "statusId": "3"},
                {"key": "PROJ-4", "statusId": "4"}
              ]}
            }
            """)

        XCTAssertEqual(board.columns.map(\.name), ["In Progress (development)", "Analysis", "Review", "Backlog"])
    }

    func testTakesActiveSprintName() throws {
        XCTAssertEqual(try decodeBoard(allDataJson).sprintName, "Sprint 42")
    }

    func testFallsBackToFirstSprintWhenNoneIsActive() throws {
        let board = try decodeBoard("""
            {"sprintsData": {"sprints": [{"name": "Sprint 43", "state": "FUTURE"}, {"name": "Sprint 44"}]}}
            """)

        XCTAssertEqual(board.sprintName, "Sprint 43")
    }

    func testHandlesKanbanBoardWithoutSprintsAndColumns() throws {
        let board = try decodeBoard(#"{"issuesData": {"issues": []}}"#)

        XCTAssertNil(board.sprintName)
        XCTAssertEqual(board.columns, [])
    }

    private func decodeBoard(_ json: String) throws -> TaskBoard {
        try JSONDecoder().decode(BoardData.self, from: Data(json.utf8)).toTaskBoard()
    }
}

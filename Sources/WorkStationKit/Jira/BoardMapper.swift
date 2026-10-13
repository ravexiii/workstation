let unmappedColumnName = "Прочее"
private let activeSprintState = "ACTIVE"
private let inProgressMarker = "progress"
private let backlogMarker = "backlog"
// Ключ, тип, колонка, спринт — короткие; описание задачи на LCD — две строки, в окне — абзац
private let maxNameLength = 100
private let maxSummaryLength = 1000

extension BoardData {
    /**
     * Раскладывает задачи по колонкам доски в порядке ранга задач. Колонки — в порядке доски, но
     * «In Progress» поднимается наверх, а «Backlog» уходит в конец: на экране сначала то, что в работе.
     * Пустые колонки отбрасываются, задачи со статусом вне колонок уходят в [unmappedColumnName].
     */
    func toTaskBoard() -> TaskBoard {
        let visibleIssues = issues.filter { !$0.hidden }
        let boardColumns = columns.map { column in
            TaskColumn(
                name: displaySafe(column.name, maxLength: maxNameLength),
                tasks: visibleIssues.filter { column.statusIds.contains($0.statusId ?? "") }.map(toTask)
            )
        }
        let mappedStatusIds = Set(columns.flatMap(\.statusIds))
        let unmappedColumn = TaskColumn(
            name: unmappedColumnName,
            tasks: visibleIssues.filter { !mappedStatusIds.contains($0.statusId ?? "") }.map(toTask)
        )

        return TaskBoard(
            sprintName: (sprints.first { $0.state == activeSprintState }?.name ?? sprints.first?.name)
                .map { displaySafe($0, maxLength: maxNameLength) },
            columns: byDisplayPriority((boardColumns + [unmappedColumn]).filter { !$0.tasks.isEmpty })
        )
    }

    private func byDisplayPriority(_ columns: [TaskColumn]) -> [TaskColumn] {
        // Индекс в ключе сортировки сохраняет порядок доски внутри одного приоритета
        columns.enumerated()
            .sorted { (displayRank($0.element), $0.offset) < (displayRank($1.element), $1.offset) }
            .map(\.element)
    }

    private func displayRank(_ column: TaskColumn) -> Int {
        let name = column.name.lowercased()
        if name.contains(inProgressMarker) { return 0 }
        if name.contains(backlogMarker) { return 2 }
        return 1
    }

    private func toTask(_ issue: Issue) -> JiraTask {
        // Всё это пишут люди в Jira — на LCD и в окно без управляющих символов и смены направления
        JiraTask(
            key: displaySafe(issue.key, maxLength: maxNameLength),
            summary: displaySafe(issue.summary, maxLength: maxSummaryLength),
            type: issue.typeId.flatMap { entities.types[$0]?.typeName }.map { displaySafe($0, maxLength: maxNameLength) },
            priority: issue.priorityId.flatMap { entities.priorities[$0]?.priorityName }.map { displaySafe($0, maxLength: maxNameLength) }
        )
    }
}

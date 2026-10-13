public struct TaskBoard: Equatable, Sendable {
    public let sprintName: String?
    public let columns: [TaskColumn]

    public var taskCount: Int { columns.reduce(0) { $0 + $1.tasks.count } }

    public init(sprintName: String?, columns: [TaskColumn]) {
        self.sprintName = sprintName
        self.columns = columns
    }
}

public struct TaskColumn: Equatable, Sendable {
    public let name: String
    public let tasks: [JiraTask]

    public init(name: String, tasks: [JiraTask]) {
        self.name = name
        self.tasks = tasks
    }
}

public struct JiraTask: Equatable, Sendable {
    public let key: String
    public let summary: String
    public let type: String?
    public let priority: String?

    public init(key: String, summary: String, type: String?, priority: String?) {
        self.key = key
        self.summary = summary
        self.type = type
        self.priority = priority
    }
}

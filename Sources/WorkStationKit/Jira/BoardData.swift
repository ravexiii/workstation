/**
 * Ответ /rest/greenhopper/1.0/xboard/work/allData.json — то же, что рисует RapidBoard.
 * Эндпоинт внутренний, поэтому всё, кроме ключа задачи, необязательно: лишнее игнорируем,
 * отсутствующее и null заменяем пустыми значениями, а id бывают и строками, и числами.
 */
struct BoardData: Decodable {
    let columns: [Column]
    let issues: [Issue]
    let sprints: [Sprint]
    let entities: EntityData

    private enum CodingKeys: String, CodingKey { case columnsData, issuesData, sprintsData, entityData }

    /** Доска из другого API (Jira Cloud) — дальше раскладывается тем же toTaskBoard. */
    init(columns: [Column], issues: [Issue], sprints: [Sprint], entities: EntityData) {
        self.columns = columns
        self.issues = issues
        self.sprints = sprints
        self.entities = entities
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        columns = try container.decodeIfPresent(ColumnsData.self, forKey: .columnsData)?.columns ?? []
        issues = try container.decodeIfPresent(IssuesData.self, forKey: .issuesData)?.issues ?? []
        sprints = try container.decodeIfPresent(SprintsData.self, forKey: .sprintsData)?.sprints ?? []
        entities = try container.decodeIfPresent(EntityData.self, forKey: .entityData) ?? EntityData()
    }

    struct Column: Decodable {
        let name: String
        let statusIds: [String]

        private enum CodingKeys: String, CodingKey { case name, statusIds }

        init(name: String, statusIds: [String]) {
            self.name = name
            self.statusIds = statusIds
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
            statusIds = try container.decodeIfPresent([LenientId].self, forKey: .statusIds)?.map(\.value) ?? []
        }
    }

    struct Issue: Decodable {
        let key: String
        let summary: String
        let statusId: String?
        let typeId: String?
        let priorityId: String?
        let hidden: Bool

        private enum CodingKeys: String, CodingKey { case key, summary, statusId, typeId, priorityId, hidden }

        init(key: String, summary: String, statusId: String?, typeId: String?, priorityId: String?) {
            self.key = key
            self.summary = summary
            self.statusId = statusId
            self.typeId = typeId
            self.priorityId = priorityId
            hidden = false
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            key = try container.decode(String.self, forKey: .key)
            summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
            statusId = try container.decodeIfPresent(LenientId.self, forKey: .statusId)?.value
            typeId = try container.decodeIfPresent(LenientId.self, forKey: .typeId)?.value
            priorityId = try container.decodeIfPresent(LenientId.self, forKey: .priorityId)?.value
            hidden = try container.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        }
    }

    struct Sprint: Decodable {
        let name: String?
        let state: String?
    }

    /** Справочники доски: в самой задаче приходят только id типа и приоритета. */
    struct EntityData: Decodable {
        var types: [String: IssueType] = [:]
        var priorities: [String: Priority] = [:]

        private enum CodingKeys: String, CodingKey { case types, priorities }

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            types = try container.decodeIfPresent([String: IssueType].self, forKey: .types) ?? [:]
            priorities = try container.decodeIfPresent([String: Priority].self, forKey: .priorities) ?? [:]
        }
    }

    struct IssueType: Decodable {
        let typeName: String?
    }

    struct Priority: Decodable {
        let priorityName: String?
    }

    private struct ColumnsData: Decodable { let columns: [Column]? }
    private struct IssuesData: Decodable { let issues: [Issue]? }
    private struct SprintsData: Decodable { let sprints: [Sprint]? }
}

/** Id, который Jira отдаёт то строкой, то числом. */
private struct LenientId: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            value = string
        } else {
            value = String(try container.decode(Int.self))
        }
    }
}

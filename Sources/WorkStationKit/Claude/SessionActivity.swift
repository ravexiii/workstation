import Foundation

// Сессию закрыли без SessionEnd (упал терминал) — через полдня её файл уже ничего не значит
let sessionExpiry: TimeInterval = 12 * 60 * 60
// Прерывание по Esc не вызывает хук Stop, и «работает» висело бы вечно
private let workingExpiry: TimeInterval = 30 * 60
// Отказ в разрешении по Esc тоже без хуков; а если разрешения ждут так долго, сессия просто ждёт человека
private let attentionExpiry: TimeInterval = 10 * 60

// Действие на острове — одна строка: длиннее она всё равно обрежется
private let maxActionLength = 80
// Часы хука и агента — одни, но запись файла и чтение разнесены во времени
private let clockSkew: TimeInterval = 60

/** Файл сессии sessions/<id>.json, который пишет хук `workstation claude-hook` или `workstation codex-hook`. */
struct SessionRecord: Equatable {
    let id: String
    /** Из какой папки: у Claude Code и Codex свои. */
    let agent: AgentKind
    let state: String
    let cwd: String?
    let at: TimeInterval
    /** Что Claude делает: «Edit · файл»; nil — неизвестно. */
    let action: String?
    /** Начало нынешнего хода. */
    let since: TimeInterval?
    /** Когда кончился последний ход. */
    let finished: TimeInterval?

    init(
        id: String, state: String, cwd: String?, at: TimeInterval, action: String? = nil, since: TimeInterval? = nil,
        finished: TimeInterval? = nil, agent: AgentKind = .claude
    ) {
        self.id = id
        self.agent = agent
        self.state = state
        self.cwd = cwd
        self.at = at
        self.action = action
        self.since = since
        self.finished = finished
    }
}

/** Содержимое файла сессии: {"state": "...", "cwd": "...", "at": <unix-время>, "action": "...", "since": ...}; id — имя файла. */
private struct SessionFile: Decodable {
    let state: String
    let cwd: String?
    let at: TimeInterval
    let action: String?
    let since: TimeInterval?
    let finished: TimeInterval?
}

/** Сводка сессий и чьи снимки читать: контекст — у показанной сессии, лимиты — у агента сессии на острове. */
struct SessionSummary {
    let activity: ClaudeActivity
    /** Самая срочная сессия — её показывает карточка. */
    let sessionId: String
    /** Сессия острова — ClaudeActivity.focus. */
    let focusSessionId: String
}

/** Самая срочная живая сессия Claude Code или Codex и сессия для острова; nil — живых сессий нет. */
func summarizeSessions(_ records: [SessionRecord], now: Date) -> SessionSummary? {
    let live = records.compactMap { record -> (state: SessionState, record: SessionRecord)? in
        let age = now.timeIntervalSince1970 - record.at
        guard age < sessionExpiry, let state = sessionState(record.state) else { return nil }
        return (expiring(state, age: age), record)
    }
    // При равной срочности — та, что менялась последней
    // Острову — по началу хода, а не по последнему событию: иначе две работающие сессии менялись бы местами
    // на каждом вызове инструмента
    let nowSeconds = now.timeIntervalSince1970
    let turnStart = { (record: SessionRecord) in plausible(record.since, record: record, now: nowSeconds) ?? record.at }
    guard let top = live.max(by: { ($0.state, $0.record.at) < ($1.state, $1.record.at) }),
          let focused = live.max(by: { (islandRank($0.state), turnStart($0.record)) < (islandRank($1.state), turnStart($1.record)) })
    else { return nil }
    let focus = ClaudeFocus(
        state: focused.state,
        project: projectName(focused.record),
        action: focused.record.action.map { displaySafe($0, maxLength: maxActionLength) },
        turnStartedAt: plausible(focused.record.since, record: focused.record, now: nowSeconds).map(Date.init(timeIntervalSince1970:)),
        changedAt: Date(timeIntervalSince1970: focused.record.at),
        agent: focused.record.agent
    )
    let lastFinished = live
        .compactMap { item in plausible(item.record.finished, record: item.record, now: nowSeconds).map { (at: $0, agent: item.record.agent) } }
        .max { $0.at < $1.at }
    let activity = ClaudeActivity(
        state: top.state,
        project: projectName(top.record),
        otherSessions: live.count - 1,
        focus: focus,
        lastFinishedAt: lastFinished.map { Date(timeIntervalSince1970: $0.at) },
        agent: top.record.agent,
        lastFinishedAgent: lastFinished?.agent
    )
    return SessionSummary(activity: activity, sessionId: top.record.id, focusSessionId: focused.record.id)
}

/** Время из файла сессии, если оно правдоподобно: не из будущего и не старше самой сессии. */
private func plausible(_ time: TimeInterval?, record: SessionRecord, now: TimeInterval) -> TimeInterval? {
    guard let time, time.isFinite, time <= now + clockSkew, time >= record.at - sessionExpiry else { return nil }
    return time
}

private func projectName(_ record: SessionRecord) -> String? {
    record.cwd.map { displaySafe(URL(fileURLWithPath: $0).lastPathComponent, maxLength: 100) }
}

/** Для острова: просит разрешения › работает › ждёт ввода. */
private func islandRank(_ state: SessionState) -> Int {
    switch state {
    case .attention: return 2
    case .working: return 1
    case .waiting: return 0
    }
}

/** Читает файлы сессий [agent] из [directory]; битые и недописанные файлы пропускает. */
func readSessionRecords(in directory: URL, agent: AgentKind = .claude) -> [SessionRecord] {
    jsonFiles(in: directory).compactMap { file in
        guard let data = readSmallFile(file.url), let content = try? JSONDecoder().decode(SessionFile.self, from: data),
              content.at.isFinite
        else { return nil }
        return SessionRecord(
            id: file.url.deletingPathExtension().lastPathComponent,
            state: content.state,
            cwd: content.cwd,
            at: content.at,
            action: content.action,
            since: content.since,
            finished: content.finished,
            agent: agent
        )
    }
}

/** Состояние, которое хуки уже не могут подтвердить, становится «ждёт». */
private func expiring(_ state: SessionState, age: TimeInterval) -> SessionState {
    switch state {
    case .working where age >= workingExpiry, .attention where age >= attentionExpiry: return .waiting
    default: return state
    }
}

private func sessionState(_ raw: String) -> SessionState? {
    switch raw {
    case "working": return .working
    case "waiting": return .waiting
    case "attention": return .attention
    default: return nil
    }
}

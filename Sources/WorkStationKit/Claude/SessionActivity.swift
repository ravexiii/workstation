import Foundation

// Сессию закрыли без SessionEnd (упал терминал) — через полдня её файл уже ничего не значит
let sessionExpiry: TimeInterval = 12 * 60 * 60
// Прерывание по Esc не вызывает хук Stop, и «работает» висело бы вечно
private let workingExpiry: TimeInterval = 30 * 60
// Отказ в разрешении по Esc тоже без хуков; а если разрешения ждут так долго, сессия просто ждёт человека
private let attentionExpiry: TimeInterval = 10 * 60

/** Файл сессии sessions/<id>.json, который пишет хук `workstation claude-hook`. */
struct SessionRecord: Equatable {
    let id: String
    let state: String
    let cwd: String?
    let at: TimeInterval
}

/** Содержимое файла сессии: {"state": "...", "cwd": "...", "at": <unix-время>}; id — имя файла. */
private struct SessionFile: Decodable {
    let state: String
    let cwd: String?
    let at: TimeInterval
}

/**
 * Самая срочная живая сессия и её id — по нему берётся контекст из снимка statusLine этой же сессии.
 * nil — живых сессий нет.
 */
func summarizeSessions(_ records: [SessionRecord], now: Date) -> (activity: ClaudeActivity, sessionId: String)? {
    let live = records.compactMap { record -> (state: SessionState, record: SessionRecord)? in
        let age = now.timeIntervalSince1970 - record.at
        guard age < sessionExpiry, let state = sessionState(record.state) else { return nil }
        return (expiring(state, age: age), record)
    }
    // При равной срочности — та, что менялась последней
    guard let top = live.max(by: { ($0.state, $0.record.at) < ($1.state, $1.record.at) }) else { return nil }
    let project = top.record.cwd.map { displaySafe(URL(fileURLWithPath: $0).lastPathComponent, maxLength: 100) }
    return (ClaudeActivity(state: top.state, project: project, otherSessions: live.count - 1), top.record.id)
}

/** Читает файлы сессий из [directory]; битые и недописанные файлы пропускает. */
func readSessionRecords(in directory: URL) -> [SessionRecord] {
    jsonFiles(in: directory).compactMap { file in
        guard let data = readSmallFile(file.url), let content = try? JSONDecoder().decode(SessionFile.self, from: data),
              content.at.isFinite
        else { return nil }
        return SessionRecord(id: file.url.deletingPathExtension().lastPathComponent, state: content.state, cwd: content.cwd, at: content.at)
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

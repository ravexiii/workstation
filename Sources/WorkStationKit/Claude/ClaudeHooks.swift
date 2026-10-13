import CryptoKit
import Foundation

private let sessionsDirectoryName = "sessions"
private let statusLineDirectoryName = "statusline"
// В имя файла идёт session_id из чужого JSON — только безопасные символы
private let sessionIdCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
private let toolKeyLength = 16

/** Где лежат файлы Claude Code и то, что пишут хуки WorkStation. */
public struct ClaudeFiles: Sendable {
    public let claudeDirectory: URL
    private let integrationName: String

    public init(claudeDirectory: URL, integrationName: String = ProductIdentity.current.directoryName) {
        self.claudeDirectory = claudeDirectory
        self.integrationName = integrationName
    }

    var sessionsDirectory: URL { integrationDirectory.appendingPathComponent(sessionsDirectoryName) }
    var statusLineDirectory: URL { integrationDirectory.appendingPathComponent(statusLineDirectoryName) }
    /** Есть папка — хуки или statusLine хоть раз срабатывали: интеграция с Claude Code включена. */
    var isIntegrationUsed: Bool { FileManager.default.fileExists(atPath: integrationDirectory.path) }
    /** Папка с файлами хуков и statusLine. */
    public var integrationDirectory: URL { claudeDirectory.appendingPathComponent(integrationName) }

    /** В файлах — папки проектов и состояние сессий: только владельцу. */
    func preparePrivateDirectory(_ directory: URL) throws {
        try ensurePrivateDirectory(integrationDirectory)
        try ensurePrivateDirectory(directory)
    }
}

/**
 * Событие хука `workstation claude-hook <событие>`:
 * - working — UserPromptSubmit: Claude взялся за работу;
 * - tool-done — PostToolUse и PostToolUseFailure: снова working (прервали по Esc — waiting), но если разрешения ждёт
 *   другой вызов (параллельный или сабагента), «нужно разрешение» остаётся;
 * - permission — PermissionRequest: запоминает, какой вызов спрашивает разрешение; состояние не меняет —
 *   диалог часто закрывают за секунду;
 * - attention — Notification: диалог разрешения висит дольше 6 с или MCP-сервер что-то спрашивает;
 * - waiting — SessionStart и Stop: ждёт человека;
 * - ended — SessionEnd: удаляет сессию.
 */
public enum ClaudeHookEvent: String, CaseIterable, Sendable {
    case working
    case toolDone = "tool-done"
    case permission
    case attention
    case waiting
    case ended
}

/**
 * Запоминает состояние сессии в sessions/<id>.json для карточки Claude. Ошибки глотает:
 * хук не должен мешать работе Claude Code, а карточка переживёт пропущенное событие.
 */
public func recordClaudeHook(_ event: ClaudeHookEvent, input: Data, files: ClaudeFiles, projectDirectory: String?, now: Date = Date()) {
    guard let payload = jsonObject(input), let id = sessionId(payload) else { return }
    let directory = files.sessionsDirectory
    guard (try? files.preparePrivateDirectory(directory)) != nil else { return }
    removeStaleFiles(in: directory, now: now)
    let file = directory.appendingPathComponent("\(id).json")

    if event == .ended {
        try? FileManager.default.removeItem(at: file)
        return
    }
    let previous = readSmallFile(file).flatMap(jsonObject) ?? [:]
    guard let state = sessionState(event, payload: payload, previous: previous, now: now) else { return }
    let cwd = projectDirectory.flatMap(nonBlank) ?? payload["cwd"] as? String
    let record = state.merging(cwd.map { ["cwd": $0] } ?? [:]) { current, _ in current }
    guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
    try? writePrivateFile(data, to: file)
}

/**
 * Сохраняет JSON statusLine в statusline/<id>.json — по файлу на сессию, контекст у каждой свой.
 * @return строка статуса для терминала: «Opus 5.5 · контекст 19% · 5ч 2% · 7д 19%»
 */
public func recordStatusLine(input: Data, files: ClaudeFiles, now: Date = Date()) -> String {
    guard let payload = jsonObject(input) else { return "" }
    if let id = sessionId(payload), (try? files.preparePrivateDirectory(files.statusLineDirectory)) != nil,
       let data = try? JSONSerialization.data(withJSONObject: keptStatusLine(payload), options: [.sortedKeys]) {
        removeStaleFiles(in: files.statusLineDirectory, now: now)
        try? writePrivateFile(data, to: files.statusLineDirectory.appendingPathComponent("\(id).json"))
    }
    return statusLineText(payload)
}

/** Из JSON statusLine — только то, что читает StatusLineSnapshot: пути, cwd и прочее на диск не попадают. */
private func keptStatusLine(_ payload: [String: Any]) -> [String: Any] {
    var kept: [String: Any] = [:]
    if let name = (payload["model"] as? [String: Any])?["display_name"] { kept["model"] = ["display_name": name] }
    if let used = (payload["context_window"] as? [String: Any])?["used_percentage"] { kept["context_window"] = ["used_percentage": used] }
    if let limits = payload["rate_limits"] as? [String: Any] {
        var windows: [String: Any] = [:]
        for key in ["five_hour", "seven_day"] {
            guard let window = limits[key] as? [String: Any] else { continue }
            windows[key] = window.filter { ["used_percentage", "resets_at"].contains($0.key) }
        }
        kept["rate_limits"] = windows
    }
    return kept
}

/** Новое содержимое файла сессии; nil — файл не трогать. */
private func sessionState(_ event: ClaudeHookEvent, payload: [String: Any], previous: [String: Any], now: Date) -> [String: Any]? {
    let at = Int(now.timeIntervalSince1970)
    switch event {
    case .permission:
        return ["state": previous["state"] as? String ?? ClaudeHookEvent.working.rawValue,
                "at": previous["at"] ?? at,
                "tool": toolKey(payload)]
    case .attention:
        // Разрешение ждёт тот же вызов, что запомнил PermissionRequest; вопрос MCP-сервера ни к какому вызову не привязан
        let tool = payload["notification_type"] as? String == "permission_prompt" ? previous["tool"] : nil
        let state: [String: Any] = ["state": event.rawValue, "at": at]
        return state.merging(tool.map { ["tool": $0] } ?? [:]) { $1 }
    case .toolDone:
        if previous["state"] as? String == "attention", let pending = previous["tool"] as? String, pending != toolKey(payload) {
            return nil
        }
        let isInterrupted = payload["is_interrupt"] as? Bool == true
        return ["state": isInterrupted ? ClaudeHookEvent.waiting.rawValue : ClaudeHookEvent.working.rawValue, "at": at]
    case .working, .waiting:
        return ["state": event.rawValue, "at": at]
    case .ended:
        return nil
    }
}

/** У PermissionRequest нет tool_use_id, поэтому вызов узнаётся по инструменту и аргументам. */
private func toolKey(_ payload: [String: Any]) -> String {
    let call: [Any] = [payload["tool_name"] ?? NSNull(), payload["tool_input"] ?? NSNull()]
    let data = (try? JSONSerialization.data(withJSONObject: call, options: [.sortedKeys])) ?? Data()
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(toolKeyLength).description
}

private func statusLineText(_ payload: [String: Any]) -> String {
    let model = (payload["model"] as? [String: Any])?["display_name"] as? String
    let rateLimits = payload["rate_limits"] as? [String: Any]
    let parts: [String?] = [
        model,
        percent((payload["context_window"] as? [String: Any])?["used_percentage"]).map { "контекст \($0)" },
        percent((rateLimits?["five_hour"] as? [String: Any])?["used_percentage"]).map { "5ч \($0)" },
        percent((rateLimits?["seven_day"] as? [String: Any])?["used_percentage"]).map { "7д \($0)" },
    ]
    return parts.compactMap { $0 }.joined(separator: " · ")
}

private func percent(_ value: Any?) -> String? {
    // statusLine не должен падать ни на каком JSON — roundedPercent отсеивает NaN и огромные числа
    guard let number = (value as? NSNumber)?.doubleValue, let percent = roundedPercent(number) else { return nil }
    return "\(percent)%"
}

private func sessionId(_ payload: [String: Any]) -> String? {
    guard let raw = payload["session_id"] as? String else { return nil }
    let id = String(raw.unicodeScalars.filter(sessionIdCharacters.contains))
    return id.isEmpty ? nil : id
}

private func jsonObject(_ data: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

/** Сессии, закрытые без SessionEnd (упал терминал), и брошенные временные файлы — старше [sessionExpiry]. */
private func removeStaleFiles(in directory: URL, now: Date) {
    let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    for file in files {
        guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              now.timeIntervalSince(modified) > sessionExpiry
        else { continue }
        try? FileManager.default.removeItem(at: file)
    }
}

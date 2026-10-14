import CryptoKit
import Foundation

private let sessionsDirectoryName = "sessions"
private let statusLineDirectoryName = "statusline"
// В имя файла идёт session_id из чужого JSON — только безопасные символы
private let sessionIdCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
private let toolKeyLength = 16
// Ответы на эти вопросы Claude Code дописывает во вход инструмента: подпись вызова после ответа уже другая
private let answeredInPlaceTools: Set<String> = ["AskUserQuestion"]
// На остров из команды — только программа и простая подкоманда: в остальном бывают токены, пароли, адреса с логином.
// Огромную команду (heredoc на мегабайт) целиком не разбираем
private let maxCommandScan = 500
private let maxCommandWords = 12
private let plainProgram = #"^[A-Za-z0-9._+-]{1,40}$"#
private let plainSubcommand = #"^[A-Za-z][A-Za-z0-9._-]{0,29}$"#
private let maxTargetLength = 40
private let maxActionLength = 80
private let maxToolNameLength = 100

/**
 * Где лежат файлы агента и то, что пишут хуки WorkStation: [claudeDirectory] — ~/.claude у Claude Code, ~/.codex у Codex;
 * формат файлов сессий и снимков у обоих один.
 */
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
 * - interrupted — Interrupt у Codex: ход прервали — ждёт человека, но это не «закончил»;
 * - ended — SessionEnd: удаляет сессию.
 */
public enum ClaudeHookEvent: String, CaseIterable, Sendable {
    case working
    case toolDone = "tool-done"
    case permission
    case attention
    case waiting
    case interrupted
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

/**
 * Новое содержимое файла сессии; nil — файл не трогать. Пока идёт ход, в файле ещё начало хода (since) и что Claude
 * делает или просит разрешения сделать (action) — их показывает остров у выреза.
 */
private func sessionState(_ event: ClaudeHookEvent, payload: [String: Any], previous: [String: Any], now: Date) -> [String: Any]? {
    let at = Int(now.timeIntervalSince1970)
    let turn = previous.filter { ["since", "action"].contains($0.key) }
    switch event {
    case .permission:
        let pending: [String: Any] = [
            "state": previous["state"] as? String ?? ClaudeHookEvent.working.rawValue,
            "at": previous["at"] ?? at,
            "tool": toolKey(payload),
        ]
        let toolName = (payload["tool_name"] as? String).map { String($0.prefix(maxToolNameLength)) }
        let toolId = (payload["tool_use_id"] as? String).map { String($0.prefix(maxToolNameLength)) }
        return pending.merging(turn) { current, _ in current }
            .merging(fields(["toolName": toolName, "toolId": toolId, "action": toolAction(payload)])) { $1 }
    case .attention:
        // Разрешение ждёт тот же вызов, что запомнил PermissionRequest; вопрос MCP-сервера ни к какому вызову не привязан
        let isPermission = payload["notification_type"] as? String == "permission_prompt"
        let pending = isPermission ? fields(["tool": previous["tool"], "toolName": previous["toolName"], "toolId": previous["toolId"]]) : [:]
        let state: [String: Any] = ["state": event.rawValue, "at": at]
        return state.merging(turn) { $1 }.merging(pending) { $1 }
    case .toolDone:
        if previous["state"] as? String == "attention", previous["tool"] != nil, !isPendingCall(payload, previous: previous) {
            return nil
        }
        if payload["is_interrupt"] as? Bool == true { return ["state": ClaudeHookEvent.waiting.rawValue, "at": at] }
        let working: [String: Any] = ["state": ClaudeHookEvent.working.rawValue, "at": at, "since": previous["since"] ?? at]
        return working.merging(fields(["action": toolAction(payload)])) { $1 }
    case .working:
        // Запрос человека — новый ход: с него идёт таймер на острове
        return ["state": event.rawValue, "at": at, "since": at]
    case .waiting:
        // Stop после работы — ход кончился; SessionStart новой сессии — нет. По «finished» остров узнаёт, что
        // закончила любая из сессий, даже когда другая ещё работает
        let wasBusy = ["working", "attention"].contains(previous["state"] as? String ?? "")
        let waiting: [String: Any] = ["state": event.rawValue, "at": at]
        return wasBusy ? waiting.merging(["finished": at]) { $1 } : waiting
    case .interrupted:
        return ["state": ClaudeHookEvent.waiting.rawValue, "at": at]
    case .ended:
        return nil
    }
}

/**
 * Закончился тот вызов, что ждал разрешения: по tool_use_id, если он есть у обоих; иначе по подписи вызова или
 * (ответ на вопрос меняет вход) по имени инструмента.
 */
private func isPendingCall(_ payload: [String: Any], previous: [String: Any]) -> Bool {
    if let pending = previous["toolId"] as? String, let finished = payload["tool_use_id"] as? String { return pending == finished }
    return previous["tool"] as? String == toolKey(payload) || isAnsweredQuestion(payload, previous: previous)
}

/** Ответили на вопрос, которого ждала сессия, хотя подпись вызова изменилась от дописанных ответов. */
private func isAnsweredQuestion(_ payload: [String: Any], previous: [String: Any]) -> Bool {
    guard let name = payload["tool_name"] as? String, answeredInPlaceTools.contains(name) else { return false }
    return previous["toolName"] as? String == name
}

/** Только заданные значения: nil в словарь не попадает. */
private func fields(_ values: [String: Any?]) -> [String: Any] {
    values.compactMapValues { $0 }
}

/**
 * «gradlew testDebugUnitTest» из «API_KEY=… ./gradlew testDebugUnitTest --tests x && curl …»: переменные окружения
 * пропускаются, от программы — только имя, подкоманда — только простое слово. nil — показывать нечего.
 */
private func commandSummary(_ command: String) -> String? {
    let words = command.prefix(maxCommandScan).split(whereSeparator: \.isWhitespace).prefix(maxCommandWords).map(String.init)
    guard let index = words.firstIndex(where: { !$0.contains("=") }) else { return nil }
    let program = URL(fileURLWithPath: words[index]).lastPathComponent
    guard matches(program, plainProgram) else { return nil }
    let next = words.dropFirst(index + 1).first
    guard let subcommand = next, matches(subcommand, plainSubcommand) else { return program }
    return "\(program) \(subcommand)"
}

private func matches(_ text: String, _ pattern: String) -> Bool {
    text.range(of: pattern, options: .regularExpression) != nil
}

/** «Edit · CheckoutViewModelTest.kt», «Bash · gradlew test»: инструмент и коротко, над чем он. */
func toolAction(_ payload: [String: Any]) -> String? {
    guard let tool = payload["tool_name"] as? String, !tool.isEmpty else { return nil }
    // mcp__server__tool — достаточно имени самого инструмента
    let name = tool.components(separatedBy: "__").last.flatMap { $0.isEmpty ? nil : $0 } ?? tool
    let input = payload["tool_input"] as? [String: Any] ?? [:]
    // У apply_patch Codex в command — сам патч: показываем первый файл, а не начало патча
    let patchFile = tool == applyPatchTool ? (input["command"] as? String).flatMap { applyPatchPaths($0).first } : nil
    let target = patchFile.map { URL(fileURLWithPath: $0).lastPathComponent } ?? actionTarget(input)
    return String((target.map { "\(name) · \($0)" } ?? name).prefix(maxActionLength))
}

private func actionTarget(_ input: [String: Any]) -> String? {
    if let path = (input["file_path"] ?? input["notebook_path"]) as? String, !path.isEmpty {
        return URL(fileURLWithPath: path).lastPathComponent
    }
    if let command = input["command"] as? String { return commandSummary(command) }
    if let host = (input["url"] as? String).flatMap(URL.init(string:))?.host { return host }
    // Поисковый запрос не показываем: в нём бывает что угодно личное
    for key in ["pattern", "description"] {
        if let text = input[key] as? String, !text.isEmpty { return String(text.prefix(maxTargetLength)) }
    }
    return nil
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

func sessionId(_ payload: [String: Any]) -> String? {
    guard let raw = payload["session_id"] as? String else { return nil }
    let id = String(raw.unicodeScalars.filter(sessionIdCharacters.contains))
    return id.isEmpty ? nil : id
}

func jsonObject(_ data: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

/** Сессии, закрытые без SessionEnd (упал терминал), и брошенные временные файлы — старше [sessionExpiry]. */
func removeStaleFiles(in directory: URL, now: Date) {
    let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    for file in files {
        guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              now.timeIntervalSince(modified) > sessionExpiry
        else { continue }
        try? FileManager.default.removeItem(at: file)
    }
}

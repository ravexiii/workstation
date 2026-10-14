import Foundation

// Последний token_count — в хвосте транскрипта; строки с ответами инструментов бывают длинными, но не мегабайтами
private let transcriptTailBytes = 256 * 1024
// Codex сам не считает первые 12 тыс. токенов (системный промпт) — так проценты совпадут с его /status
private let contextBaselineTokens = 12_000.0
private let fiveHourWindowMinutes = 300
private let weekWindowMinutes = 7 * 24 * 60
private let maxModelNameLength = 60

/**
 * Хук `workstation codex-hook <событие>`: события Codex ложатся в те же файлы сессий, что у Claude Code, в папке
 * ~/.codex/<WorkStation>. Заодно из хвоста транскрипта берутся лимиты подписки и контекст — statusLine у Codex нет.
 * [codexHome] — CODEX_HOME, с которым Codex запустил хук: у Codex в Xcode транскрипты лежат в его папке.
 * Ошибки глотает: хук не должен мешать работе Codex.
 */
public func recordCodexHook(
    _ event: ClaudeHookEvent, input: Data, files: ClaudeFiles,
    codexHome: String? = ProcessInfo.processInfo.environment["CODEX_HOME"], now: Date = Date()
) {
    guard let payload = jsonObject(input) else { return }
    let normalized = codexHookPayload(payload)
    guard JSONSerialization.isValidJSONObject(normalized), let data = try? JSONSerialization.data(withJSONObject: normalized) else { return }
    recordClaudeHook(event, input: data, files: files, projectDirectory: nil, now: now)
    guard event != .permission, event != .ended else { return }
    let roots = [files.claudeDirectory] + (codexHome.flatMap(nonBlank).map { [URL(fileURLWithPath: $0, isDirectory: true)] } ?? [])
    recordCodexUsage(payload, files: files, transcriptRoots: roots, now: now)
}

/**
 * Остров не ответил (выключен, агента нет, «В терминале» или минута вышла) — Codex спросит в терминале, и сессия
 * ждёт человека. Notification, как у Claude Code, у Codex нет, поэтому «нужно разрешение» ставит сам хук.
 */
public func recordCodexPermissionInTerminal(input: Data, files: ClaudeFiles, now: Date = Date()) {
    guard let payload = jsonObject(input), let id = payload["session_id"] as? String else { return }
    let notification: [String: Any] = ["session_id": id, "notification_type": "permission_prompt"]
    guard let data = try? JSONSerialization.data(withJSONObject: notification) else { return }
    recordClaudeHook(.attention, input: data, files: files, projectDirectory: nil, now: now)
}

/**
 * Событие Codex в виде, понятном общей записи сессий. В PermissionRequest к команде Bash добавлена причина
 * (description), а в PostToolUse её нет: без неё подписи вызова совпадут, и законченный вызов снимет «нужно разрешение».
 */
func codexHookPayload(_ payload: [String: Any]) -> [String: Any] {
    guard payload["tool_name"] as? String == "Bash", let input = payload["tool_input"] as? [String: Any],
          let command = input["command"]
    else { return payload }
    return payload.merging(["tool_input": ["command": command]]) { $1 }
}

// MARK: - Лимиты и контекст из транскрипта

/** Снимок как у statusLine Claude Code — его читает тот же StatusLineSnapshot. */
private func recordCodexUsage(_ payload: [String: Any], files: ClaudeFiles, transcriptRoots: [URL], now: Date) {
    guard let id = sessionId(payload), let path = payload["transcript_path"] as? String,
          let transcript = codexTranscript(path, roots: transcriptRoots),
          let snapshot = codexUsageSnapshot(transcriptTail: transcript, model: payload["model"] as? String, now: now),
          (try? files.preparePrivateDirectory(files.statusLineDirectory)) != nil,
          // Бесконечность JSONSerialization не пишет, а роняет процесс — хук падать не должен
          JSONSerialization.isValidJSONObject(snapshot),
          let data = try? JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys])
    else { return }
    removeStaleFiles(in: files.statusLineDirectory, now: now)
    try? writePrivateFile(data, to: files.statusLineDirectory.appendingPathComponent("\(id).json"))
}

/** Хвост транскрипта: только .jsonl внутри папки Codex ([roots]), обычный файл, не больше transcriptTailBytes с конца. */
private func codexTranscript(_ path: String, roots: [URL]) -> Data? {
    let file = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
    let isInside = roots.contains { root in
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        return file.path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
    }
    guard file.pathExtension == "jsonl", isInside else { return nil }
    let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
    let offset = max(0, UInt64(info.st_size) - UInt64(min(Int64(transcriptTailBytes), Int64(info.st_size))))
    guard (try? handle.seek(toOffset: offset)) != nil else { return nil }
    return try? handle.read(upToCount: transcriptTailBytes)
}

/**
 * Лимиты и контекст из последних событий token_count транскрипта Codex:
 * {"model": {"display_name"}, "context_window": {"used_percentage"}, "rate_limits": {"five_hour", "seven_day"}}.
 * nil — в хвосте нет ни того, ни другого.
 */
func codexUsageSnapshot(transcriptTail: Data, model: String?, now: Date) -> [String: Any]? {
    // Первая строка хвоста обычно обрезана — она просто не разберётся
    let events = transcriptTail.split(separator: UInt8(ascii: "\n")).reversed().lazy.compactMap { line -> [String: Any]? in
        guard let object = jsonObject(Data(line)), object["type"] as? String == "event_msg",
              let event = object["payload"] as? [String: Any], event["type"] as? String == "token_count"
        else { return nil }
        return event
    }
    let context = events.compactMap { ($0["info"] as? [String: Any]).flatMap(contextPercent) }.first
    let limits = events.compactMap { ($0["rate_limits"] as? [String: Any]).flatMap { rateLimits($0, now: now) } }.first
    guard context != nil || limits != nil else { return nil }
    let name = model.map { String($0.prefix(maxModelNameLength)) }
    return [
        "model": name.map { ["display_name": $0] },
        "context_window": context.map { ["used_percentage": $0] },
        "rate_limits": limits,
    ].compactMapValues { $0 }
}

/** Сколько контекста занято, %: как в /status Codex — без первых contextBaselineTokens. */
private func contextPercent(_ info: [String: Any]) -> Double? {
    guard let window = (info["model_context_window"] as? NSNumber)?.doubleValue, window > contextBaselineTokens,
          let used = ((info["last_token_usage"] as? [String: Any])?["total_tokens"] as? NSNumber)?.doubleValue,
          used.isFinite, window.isFinite
    else { return nil }
    let effective = window - contextBaselineTokens
    return min(max(used - contextBaselineTokens, 0), effective) / effective * 100
}

/** Окна лимитов по длине: 5 часов и неделя; другие окна карточке не нужны. */
private func rateLimits(_ limits: [String: Any], now: Date) -> [String: Any]? {
    var windows: [String: Any] = [:]
    for key in ["primary", "secondary"] {
        guard let window = limits[key] as? [String: Any], let minutes = (window["window_minutes"] as? NSNumber)?.intValue,
              let used = (window["used_percent"] as? NSNumber)?.doubleValue, used.isFinite
        else { continue }
        // Старые версии Codex писали «через сколько секунд», новые — время сброса
        let resetsAt = (window["resets_at"] as? NSNumber)?.doubleValue
            ?? (window["resets_in_seconds"] as? NSNumber).map { now.timeIntervalSince1970 + $0.doubleValue }
        let slot = minutes == fiveHourWindowMinutes ? "five_hour" : (minutes == weekWindowMinutes ? "seven_day" : nil)
        guard let slot, let resetsAt, resetsAt.isFinite else { continue }
        windows[slot] = ["used_percentage": used, "resets_at": resetsAt]
    }
    return windows.isEmpty ? nil : windows
}

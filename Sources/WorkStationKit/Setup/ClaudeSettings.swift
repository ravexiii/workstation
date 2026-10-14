import Foundation

private let hookCommand = "claude-hook"
private let statusLineCommand = "claude-statusline"
private let codexHookCommand = "codex-hook"
// Codex показывает это, пока хук ждёт ответа в острове, — иначе непонятно, почему он замолчал
private let codexApprovalStatus = "Ждёт ответа в острове WorkStation"

public enum ClaudeSettingsError: LocalizedError, Equatable {
    case invalidJson(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJson(let path): return "\(path) — не JSON-объект; не трогаю, поправьте файл руками"
        }
    }
}

/** Хук WorkStation: на какое событие агента, с каким matcher и с каким событием для `claude-hook` или `codex-hook`. */
private struct HookSpec {
    let agentEvent: String
    let matcher: String?
    let hookEvent: ClaudeHookEvent
    /** Что агент покажет, пока хук работает; nil — ничего. */
    var statusMessage: String? = nil
}

private let hookSpecs = [
    // После сжатия контекста SessionStart тоже приходит, а Claude в это время работает
    HookSpec(agentEvent: "SessionStart", matcher: "startup|resume|clear", hookEvent: .waiting),
    HookSpec(agentEvent: "UserPromptSubmit", matcher: nil, hookEvent: .working),
    HookSpec(agentEvent: "PermissionRequest", matcher: "*", hookEvent: .permission),
    HookSpec(agentEvent: "PostToolUse", matcher: "*", hookEvent: .toolDone),
    HookSpec(agentEvent: "PostToolUseFailure", matcher: "*", hookEvent: .toolDone),
    HookSpec(agentEvent: "Notification", matcher: "permission_prompt|elicitation_dialog", hookEvent: .attention),
    HookSpec(agentEvent: "Stop", matcher: nil, hookEvent: .waiting),
    HookSpec(agentEvent: "SessionEnd", matcher: nil, hookEvent: .ended),
]

/**
 * Хуки Codex (~/.codex/hooks.json): Notification у него нет — «нужно разрешение» ставит сам PermissionRequest, когда
 * остров не ответил; прерывание по Esc — отдельное событие Interrupt. PostToolUse у Codex приходит и после ошибки.
 */
private let codexHookSpecs = [
    // compact — сжатие посреди хода, Codex в это время работает
    HookSpec(agentEvent: "SessionStart", matcher: "startup|resume|clear|fork", hookEvent: .waiting),
    HookSpec(agentEvent: "UserPromptSubmit", matcher: nil, hookEvent: .working),
    HookSpec(agentEvent: "PermissionRequest", matcher: "*", hookEvent: .permission, statusMessage: codexApprovalStatus),
    HookSpec(agentEvent: "PostToolUse", matcher: "*", hookEvent: .toolDone),
    HookSpec(agentEvent: "Stop", matcher: nil, hookEvent: .waiting),
    HookSpec(agentEvent: "Interrupt", matcher: nil, hookEvent: .interrupted),
    HookSpec(agentEvent: "SessionEnd", matcher: nil, hookEvent: .ended),
]

/** Что получилось после правки настроек Claude Code. */
public struct ClaudeSettingsChange {
    public let settings: [String: Any]
    /** statusLine уже настроен под что-то своё — оставили его, лимитов и контекста на карточке не будет. */
    public let keptForeignStatusLine: Bool
}

/**
 * Добавляет хуки и statusLine WorkStation в настройки Claude Code, остальное не трогает.
 * Свои прежние хуки заменяются, так что повторный запуск ничего не дублирует.
 * [includesStatusLine] = false — только хуки: Claude в Xcode statusLine не показывает.
 */
public func installingClaudeIntegration(
    into settings: [String: Any], binary: URL, replaceStatusLine: Bool, includesStatusLine: Bool = true
) -> ClaudeSettingsChange {
    let cleaned = removingClaudeIntegration(from: settings, binary: binary)
    let hooks = addingHooks(hookSpecs, command: hookCommand, to: cleaned["hooks"] as? [String: Any] ?? [:], binary: binary)
    let keepsForeignStatusLine = includesStatusLine && cleaned["statusLine"] != nil && !replaceStatusLine
    let statusLine: [String: Any] = keepsForeignStatusLine || !includesStatusLine ? [:]
        : ["statusLine": ["type": "command", "command": hookCommandLine(binary: binary, statusLineCommand)]]
    return ClaudeSettingsChange(
        settings: cleaned.merging(["hooks": hooks]) { $1 }.merging(statusLine) { $1 },
        keptForeignStatusLine: keepsForeignStatusLine
    )
}

/** Убирает хуки и statusLine WorkStation; пустые после этого группы и события тоже. */
public func removingClaudeIntegration(from settings: [String: Any], binary: URL) -> [String: Any] {
    let isOwn = { (command: Any?) in isOwnCommand(command, binary: binary, commands: [hookCommand, statusLineCommand]) }
    let isOwnStatusLine = isOwn((settings["statusLine"] as? [String: Any])?["command"])
    let withoutStatusLine = isOwnStatusLine ? settings.filter { $0.key != "statusLine" } : settings
    return removingHooks(from: withoutStatusLine, where: isOwn)
}

public func hasClaudeIntegration(_ settings: [String: Any], binary: URL) -> Bool {
    NSDictionary(dictionary: removingClaudeIntegration(from: settings, binary: binary)) != NSDictionary(dictionary: settings)
}

/**
 * Добавляет хуки WorkStation в ~/.codex/hooks.json, остальное не трогает; свои прежние заменяются. Codex запустит их,
 * только когда человек доверит им в /hooks: доверие привязано к тексту хука, поэтому он не меняется от установки к установке.
 */
public func installingCodexIntegration(into settings: [String: Any], binary: URL) -> [String: Any] {
    let cleaned = removingCodexIntegration(from: settings, binary: binary)
    let hooks = addingHooks(codexHookSpecs, command: codexHookCommand, to: cleaned["hooks"] as? [String: Any] ?? [:], binary: binary)
    return cleaned.merging(["hooks": hooks]) { $1 }
}

public func removingCodexIntegration(from settings: [String: Any], binary: URL) -> [String: Any] {
    removingHooks(from: settings) { isOwnCommand($0, binary: binary, commands: [codexHookCommand]) }
}

public func hasCodexIntegration(_ settings: [String: Any], binary: URL) -> Bool {
    NSDictionary(dictionary: removingCodexIntegration(from: settings, binary: binary)) != NSDictionary(dictionary: settings)
}

/** [hooks] с группой на каждое событие [specs]: команда `<binary> <command> <событие>`. */
private func addingHooks(_ specs: [HookSpec], command: String, to hooks: [String: Any], binary: URL) -> [String: Any] {
    specs.reduce(hooks) { hooks, spec in
        let handler: [String: Any] = ["type": "command", "command": hookCommandLine(binary: binary, "\(command) \(spec.hookEvent.rawValue)")]
            .merging(spec.statusMessage.map { ["statusMessage": $0] } ?? [:]) { $1 }
        let group: [String: Any] = ["hooks": [handler]].merging(spec.matcher.map { ["matcher": $0] } ?? [:]) { $1 }
        return hooks.merging([spec.agentEvent: (hooks[spec.agentEvent] as? [Any] ?? []) + [group]]) { $1 }
    }
}

/** Настройки без хуков, подходящих под [isOwn]; пустые после этого группы и события тоже. */
private func removingHooks(from settings: [String: Any], where isOwn: (Any?) -> Bool) -> [String: Any] {
    guard let hooks = settings["hooks"] as? [String: Any] else { return settings }
    let keptHooks = hooks.compactMapValues { value -> Any? in
        guard let groups = value as? [Any] else { return value }
        let kept = groups.compactMap { removingCommands(from: $0, where: isOwn) }
        return kept.isEmpty && !groups.isEmpty ? nil : kept
    }
    return keptHooks.isEmpty && !hooks.isEmpty
        ? settings.filter { $0.key != "hooks" }
        : settings.merging(["hooks": keptHooks]) { $1 }
}

/** JSON-объект настроек агента из [file]; нет файла или там не объект — nil. */
public func readAgentSettings(_ file: URL) -> [String: Any]? {
    (try? Data(contentsOf: file)).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
}

// В бэкапах — копии всех настроек Claude Code, иногда с ключами: хранить больше нескольких незачем
private let keptBackups = 3

/** Свои старые бэкапы рядом с [file] — кроме [keeping] и ещё нескольких самых свежих. */
private func pruneBackups(of file: URL, keeping current: URL) {
    let directory = file.deletingLastPathComponent()
    let prefix = "\(file.lastPathComponent).\(ProductIdentity.current.settingsBackupPrefix)"
    let backups = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.lastPathComponent != current.lastPathComponent }
        // Только свои: «settings.json.bak-workstation-<секунды Unix>»; время сравниваем числом, а не строкой
        .compactMap { url -> (url: URL, time: Int)? in
            guard url.lastPathComponent.hasPrefix(prefix), let time = Int(url.lastPathComponent.dropFirst(prefix.count)) else { return nil }
            return (url, time)
        }
        .sorted { $0.time > $1.time }
    for old in backups.dropFirst(keptBackups - 1) {
        try? FileManager.default.removeItem(at: old.url)
    }
}

/**
 * Правит JSON-настройки агента (~/.claude/settings.json, ~/.codex/hooks.json): читает, отдаёт [transform], пишет
 * атомарно с правами 600 и с бэкапом рядом.
 * Файл, который есть, но не читается, не трогает — иначе затёр бы чужие настройки пустыми.
 * Если settings.json — ссылка (dotfiles), правится файл, на который она указывает.
 * @return бэкап; nil — файла не было или ничего не поменялось
 */
@discardableResult
public func updateAgentSettings(at file: URL, now: Date = Date(), _ transform: ([String: Any]) -> [String: Any]) throws -> URL? {
    let target = file.resolvingSymlinksInPath()
    let original = FileManager.default.fileExists(atPath: target.path) ? try Data(contentsOf: target) : nil
    let settings: [String: Any]
    if let original {
        guard let object = (try? JSONSerialization.jsonObject(with: original)) as? [String: Any] else {
            throw ClaudeSettingsError.invalidJson(file.path)
        }
        settings = object
    } else {
        settings = [:]
    }
    let updated = transform(settings)
    guard NSDictionary(dictionary: updated) != NSDictionary(dictionary: settings) else { return nil }

    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    let backup = try original.map { data -> URL in
        let backup = file.appendingPathExtension("\(ProductIdentity.current.settingsBackupPrefix)\(Int(now.timeIntervalSince1970))")
        try writePrivateFile(data, to: backup)
        return backup
    }
    let data = try JSONSerialization.data(withJSONObject: updated, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    try data.write(to: target, options: .atomic)
    // В настройках бывают ключи API и токены — файл только для владельца, как его создаёт Claude Code
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    backup.map { pruneBackups(of: file, keeping: $0) }
    return backup
}

/**
 * Команда для settings.json. Если установленной копии уже нет (папку удалили руками), команда тихо ничего
 * не делает — иначе Claude Code показывал бы ошибку хука на каждом событии.
 */
func hookCommandLine(binary: URL, _ arguments: String) -> String {
    let program = shellQuoted(binary.path)
    return "[ ! -x \(program) ] || \(program) \(arguments)"
}

/** Группа хуков без команд, подходящих под [isRemoved]; nil — в группе ничего не осталось. */
private func removingCommands(from group: Any, where isRemoved: (Any?) -> Bool) -> Any? {
    guard let group = group as? [String: Any], let entries = group["hooks"] as? [Any] else { return group }
    let kept = entries.filter { !isRemoved(($0 as? [String: Any])?["command"]) }
    if kept.count == entries.count { return group }
    return kept.isEmpty ? nil : group.merging(["hooks": kept]) { $1 }
}

/**
 * Команда именно этой установки. Сверяем с точным путём, а не с именем программы в строке: свой хук человека
 * из папки с похожим именем трогать нельзя.
 */
private func isOwnCommand(_ command: Any?, binary: URL, commands: [String]) -> Bool {
    guard let command = command as? String else { return false }
    let program = shellQuoted(binary.path)
    // «claude-hook » с пробелом: у хуков всегда есть событие, statusLine — без аргументов
    let ownCommands = commands.map { $0 == statusLineCommand ? "\(program) \($0)" : "\(program) \($0) " }
    return ownCommands.contains(where: command.contains)
}

/** Путь для команды в settings.json: Claude Code отдаёт её shell, а в «Application Support» есть пробел. */
public func shellQuoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

import Foundation

/**
 * Команды, после которых не отыграть назад, — с причиной по-человечески. Не защита от злого умысла (её даёт сам
 * Claude Code и человек), а повод не нажать «Разрешить» по привычке: такое разрешают удержанием кнопки.
 */
private let riskyCommands: [(pattern: String, reason: String)] = [
    (#"\brm\b(\s+-\w+)*\s+-\w*[rR]|\brm\b.*--recursive"#, "удаляет рекурсивно"),
    (#"\bsudo\b"#, "от имени администратора"),
    (#"\bgit\s+push\b.*(--force|\s-f\b|\s\+\S)"#, "перезаписывает историю на сервере"),
    (#"\bgit\s+(reset\s+--hard|clean\s+-\w*f|branch\s+-D|checkout\s+--\s)"#, "выбрасывает несохранённые изменения"),
    (#"\b(curl|wget)\b[^|]*\|\s*(sudo\s+)?(sh|bash|zsh|python3?)\b"#, "выполняет скачанный скрипт"),
    (#"\bchmod\s+(-R\s+)?0?777\b"#, "открывает доступ всем"),
    (#"\b(drop|truncate)\s+(table|database|schema)\b"#, "удаляет данные в базе"),
    (#"\b(mkfs|diskutil\s+erase)|\bdd\s+.*\bof=|>\s*/dev/(r?disk|sd)"#, "пишет прямо на диск"),
    (#"\b(shutdown|reboot|halt)\b"#, "выключает компьютер"),
]
// Секреты и настройки — сравниваются без учёта регистра: файловая система Mac его не различает
private let secretFolders: Set<String> = [".ssh", ".aws", ".gnupg", ".kube", ".docker", "keychains"]
private let secretFiles: Set<String> = ["id_rsa", "id_ed25519", "credentials", ".netrc", ".npmrc", ".pgpass"]
private let fileTools: Set<String> = ["Read", "Edit", "MultiEdit", "Write", "NotebookEdit"]
private let writingTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit"]

/** Почему вызов опасен; nil — обычный. */
func approvalRisk(tool: String, input: [String: Any], projectDirectory: String?) -> String? {
    if tool == "Bash" {
        if input["dangerouslyDisableSandbox"] as? Bool == true { return "без песочницы" }
        guard let command = input["command"] as? String else { return nil }
        return riskyCommands.first { command.range(of: $0.pattern, options: [.regularExpression, .caseInsensitive]) != nil }?.reason
    }
    guard fileTools.contains(tool), let raw = (input["file_path"] ?? input["notebook_path"]) as? String else { return nil }
    let base = projectDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) }
    // Ссылки раскрываются: ссылка в проекте на ~/.ssh — всё равно ~/.ssh
    let file = URL(fileURLWithPath: raw, relativeTo: base).standardizedFileURL.resolvingSymlinksInPath()
    let components = file.pathComponents.map { $0.lowercased() }
    let name = file.lastPathComponent.lowercased()
    // Правкой своих настроек агент мог бы разрешить себе больше — такое всегда на виду
    if components.contains(".claude") && name.hasPrefix("settings") { return "настройки разрешений Claude Code" }
    if components.contains(where: secretFolders.contains) || secretFiles.contains(name) || name == ".env" || name.hasPrefix(".env.") {
        return "секреты или ключи"
    }
    if components.dropFirst().first == "etc" || Array(components.dropFirst().prefix(2)) == ["private", "etc"] {
        return "системные настройки"
    }
    if writingTools.contains(tool), let base {
        let root = base.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
        let path = file.path.lowercased()
        if !(path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")) { return "файл вне проекта" }
    }
    return nil
}

import Foundation

/**
 * Сколько хук ждёт ответа в острове. Пока ждёт, Claude Code не показывает вопрос в терминале, поэтому недолго; потом —
 * молча отдаёт вопрос терминалу. Таймаут хука в Claude Code — 10 минут, с запасом.
 */
public let islandApprovalWait: TimeInterval = 60
/** Сколько строк вызова помещается на карточке: разрешить из острова можно, только если видно всё. */
public let approvalVisibleLines = 8
/** Знаков моноширинного шрифта в строке карточки; длиннее — явный перенос, никаких многоточий. */
let approvalLineWidth = 56
// Сколько текста вообще держим: дальше всё равно не разрешить, только запретить или в терминал
private let maxDetailLength = 4000
private let maxToolLength = 60
// Правило «Всегда» должно поместиться в одну строку карточки целиком
private let maxRuleLength = 64
// Вопрос с вариантами и утверждение плана остров не покажет — их сразу в терминал, не задерживая
private let terminalOnlyTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]
// Поля Bash, которые не меняют того, что выполнится (песочница — отдельно, это риск)
private let plainBashKeys: Set<String> = ["command", "description", "timeout", "run_in_background", "dangerouslyDisableSandbox"]
private let replacementKeys: Set<String> = ["old_string", "new_string", "replace_all"]
private let editKeys: [String: Set<String>] = [
    "Edit": replacementKeys.union(["file_path"]),
    "MultiEdit": ["file_path", "edits"],
    "Write": ["file_path", "content"],
]
private let ruleDestinations = [
    "localSettings": "в локальные настройки проекта",
    "projectSettings": "в настройки проекта",
    "userSettings": "в ваши настройки",
    "session": "до конца сессии",
]
private let deniedMessage = "Запрещено в WorkStation"

/** Ответ из острова; terminal — «ответить в терминале»: хук промолчит, и Claude Code спросит сам. */
public enum ApprovalDecision: String, Codable, Sendable {
    case allow
    /** Разрешить и больше не спрашивать — правилом, которое предложил сам Claude Code. */
    case always
    case deny
    case terminal
}

/** Что Claude Code или Codex просит сделать — то, что видит человек в острове, когда решает. */
public struct ApprovalRequest: Codable, Equatable, Identifiable, Sendable {
    /** Свой у каждого вызова хука: ответ уходит именно ему. */
    public let id: String
    /** Кто спрашивает; nil — Claude Code: так пишут хуки до поддержки Codex. */
    public let agent: AgentKind?
    public let tool: String
    /** Команда целиком; у правок файла — путь и сама правка строками «− / +»; у остального — весь вход. */
    public let detail: String
    /** На карточке видно всё, что сделает вызов, без скрытых символов: только тогда остров может разрешить. */
    public let isComplete: Bool
    /// Полный текст доступен по страницам. Старые хуки не передают этот признак.
    public let canPage: Bool?
    public let project: String?
    /** Правило, которое добавит «Всегда», и куда; nil — «Всегда» не предлагаем. */
    public let alwaysRule: String?
    /** Почему это опасно: тогда «Разрешить» — только удержанием, а «Всегда» не предлагается. */
    public let risk: String?
    /** Размер правки файла: «+12 −3». */
    public let change: String?
    /** Для совместимости со старыми хуками. Не записываем в журнал. */
    public let summary: String?

    public init(
        id: String, tool: String, detail: String, isComplete: Bool, project: String?,
        alwaysRule: String? = nil, risk: String? = nil, change: String? = nil, summary: String? = nil, agent: AgentKind? = nil, canPage: Bool? = nil
    ) {
        self.id = id
        self.agent = agent
        self.tool = tool
        self.detail = detail
        self.isComplete = isComplete
        self.canPage = canPage
        self.project = project
        self.alwaysRule = alwaysRule
        self.risk = risk
        self.change = change
        self.summary = summary
    }

    public var canAlwaysAllow: Bool { agentKind == .claude && alwaysRule != nil && risk == nil && isComplete }

    /** Проверяется и при отправке ответа, и в хуке по исходному запросу. */
    public func accepts(_ decision: ApprovalDecision) -> Bool {
        switch decision {
        case .allow: return isComplete || canPage == true
        case .always: return canAlwaysAllow
        case .deny, .terminal: return true
        }
    }

    public var agentKind: AgentKind { agent ?? .claude }

    /**
     * Запрос, каким его можно показать: агент не верит хуку на слово — тексты чистятся заново, а «видно всё»
     * проверяется ещё раз по тому, что окажется на карточке.
     */
    public func rechecked() -> ApprovalRequest {
        let visible = approvalVisibleText(detail)
        let fits = approvalDetailLines(visible.text).count <= approvalVisibleLines
        let rule = alwaysRule.flatMap { approvalVisibleText($0).isExact ? displaySafe($0, maxLength: maxRuleLength * 2) : nil }
        return ApprovalRequest(
            id: String(id.prefix(64)),
            tool: displaySafe(tool, maxLength: maxToolLength),
            detail: String(visible.text.prefix(maxDetailLength)),
            isComplete: isComplete && visible.isExact && fits && !hasLookalikeHost(detail),
            project: project.map { displaySafe($0, maxLength: 100) },
            alwaysRule: rule,
            risk: risk.map { displaySafe($0, maxLength: 60) },
            change: change.map { displaySafe($0, maxLength: 20) },
            agent: agent,
            canPage: canPage == true && !fits && visible.isExact && visible.text.count <= maxDetailLength && !hasLookalikeHost(detail) ? true : nil
        )
    }
}

/** Строка карточки; isContinuation — продолжение длинной строки после явного переноса. */
public struct ApprovalLine: Equatable, Sendable {
    public let text: String
    public let isContinuation: Bool
}

/** Строки карточки ровно такими, какими их увидят: длинные режутся на части по approvalLineWidth знаков. */
public func approvalDetailLines(_ detail: String) -> [ApprovalLine] {
    detail.split(separator: "\n", omittingEmptySubsequences: false).flatMap { line -> [ApprovalLine] in
        let characters = Array(line)
        guard !characters.isEmpty else { return [ApprovalLine(text: "", isContinuation: false)] }
        return stride(from: 0, to: characters.count, by: approvalLineWidth).map { start in
            ApprovalLine(text: String(characters[start..<min(start + approvalLineWidth, characters.count)]), isContinuation: start > 0)
        }
    }
}

/**
 * Запрос для острова из JSON хука PermissionRequest Claude Code или Codex; nil — спрашивать в острове нечего или нельзя
 * (вопрос с вариантами, утверждение плана, непонятный вызов).
 */
public func approvalRequest(
    payload: [String: Any], id: String, projectDirectory: String?, agent: AgentKind = .claude
) -> ApprovalRequest? {
    guard let rawTool = payload["tool_name"] as? String, !rawTool.isEmpty, !terminalOnlyTools.contains(rawTool),
          let input = payload["tool_input"] as? [String: Any] else { return nil }
    let cwd = projectDirectory ?? payload["cwd"] as? String
    let shown = approvalDetail(tool: rawTool, input: input, projectDirectory: cwd)
    let visible = approvalVisibleText(shown.text)
    let fits = approvalDetailLines(visible.text).count <= approvalVisibleLines
    return ApprovalRequest(
        id: id,
        tool: displaySafe(rawTool, maxLength: maxToolLength),
        detail: String(visible.text.prefix(maxDetailLength)),
        isComplete: shown.isWhole && visible.isExact && fits && !hasLookalikeHost(shown.text),
        project: cwd.map { displaySafe(URL(fileURLWithPath: $0).lastPathComponent, maxLength: 100) },
        alwaysRule: agent == .claude ? alwaysRule(payload["permission_suggestions"]) : nil,
        risk: approvalRisk(tool: rawTool, input: input, projectDirectory: cwd),
        change: changeSize(tool: rawTool, input: input),
        agent: agent,
        canPage: !fits && shown.isWhole && visible.isExact && visible.text.count <= maxDetailLength && !hasLookalikeHost(shown.text) ? true : nil
    )
}

/**
 * Ответ хука для Claude Code или Codex (stdout); nil — промолчать, и агент спросит в терминале. Codex правил
 * в ответе не принимает (с ними отказывает), поэтому «Всегда» для него — просто «разрешить».
 */
public func approvalHookOutput(_ decision: ApprovalDecision, payload: [String: Any], agent: AgentKind = .claude) -> Data? {
    let body: [String: Any]
    switch decision {
    case .terminal:
        return nil
    case .allow:
        body = ["behavior": "allow"]
    case .always where agent == .codex:
        body = ["behavior": "allow"]
    case .always:
        // Правила — ровно те, что показаны на карточке; кроме простых правил «Всегда» ничего не передаёт
        let suggestions = payload["permission_suggestions"]
        let isPlain = alwaysRule(suggestions) != nil
        body = isPlain ? ["behavior": "allow", "updatedPermissions": suggestions ?? []] : ["behavior": "allow"]
    case .deny:
        body = ["behavior": "deny", "message": deniedMessage]
    }
    let output: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": body]]
    guard JSONSerialization.isValidJSONObject(output) else { return nil }
    return try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys])
}

/**
 * Хук PermissionRequest: спрашивает остров и возвращает ответ для Claude Code. nil — промолчать: остров выключен,
 * агента нет, на такой запрос остров не отвечает, человек не ответил за [timeout] или выбрал «в терминале».
 */
public func answerPermissionFromIsland(
    input: Data, projectDirectory: String?, socket: URL, timeout: TimeInterval, requestId: String = UUID().uuidString,
    agent: AgentKind = .claude
) -> Data? {
    guard let payload = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
          let request = approvalRequest(payload: payload, id: requestId, projectDirectory: projectDirectory, agent: agent),
          let decision = askForApproval(request, socket: socket, timeout: timeout),
          request.accepts(decision)
    else { return nil }
    return approvalHookOutput(decision, payload: payload, agent: agent)
}

// MARK: - Что показать

/** Текст вызова и показан ли он весь (isWhole = false — у вызова есть поля, которых на карточке нет). */
private func approvalDetail(tool: String, input: [String: Any], projectDirectory: String?) -> (text: String, isWhole: Bool) {
    // Причину (description) пишет сама модель — на карточку она не идёт: разрешают то, что выполнится
    if tool == "Bash" {
        guard let command = input["command"] as? String, !command.isEmpty else { return ("", false) }
        return (command, input.keys.allSatisfy(plainBashKeys.contains))
    }
    if tool == applyPatchTool {
        guard let patch = input["command"] as? String else { return ("", false) }
        let shown = applyPatchDetail(patch) { shownPath($0, projectDirectory: projectDirectory) }
        return (shown.text, shown.isWhole && input.keys.allSatisfy { $0 == "command" })
    }
    if let keys = editKeys[tool] {
        guard let path = input["file_path"] as? String, !path.isEmpty else { return ("", false) }
        let file = shownPath(path, projectDirectory: projectDirectory)
        guard let changes = editLines(tool: tool, input: input) else { return (file, false) }
        let lines = [file] + changes
        return (lines.joined(separator: "\n"), input.keys.allSatisfy(keys.contains))
    }
    // Остальное — весь вход как есть: что видно, то и выполнится
    guard JSONSerialization.isValidJSONObject(input),
          let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])
    else { return ("", false) }
    return (String(decoding: data, as: UTF8.self), true)
}

private func editLines(tool: String, input: [String: Any]) -> [String]? {
    func marked(_ text: String, _ mark: String) -> [String] {
        guard !text.isEmpty else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { "\(mark) \($0)" }
    }
    func replacement(_ edit: [String: Any]) -> [String]? {
        guard let old = edit["old_string"] as? String, let new = edit["new_string"] as? String,
              edit["replace_all"] == nil || edit["replace_all"] is Bool else { return nil }
        let replacesAll = edit["replace_all"] as? Bool == true ? ["(заменить все вхождения)"] : []
        return replacesAll + marked(old, "−") + marked(new, "+")
    }
    switch tool {
    case "Edit":
        return replacement(input)
    case "MultiEdit":
        guard let edits = input["edits"] as? [[String: Any]], !edits.isEmpty else { return nil }
        var lines: [String] = []
        for edit in edits {
            guard edit.keys.allSatisfy(replacementKeys.contains), let change = replacement(edit) else { return nil }
            lines += change
        }
        return lines
    default:
        guard let content = input["content"] as? String else { return nil }
        return content.isEmpty ? ["(записать пустой файл)"] : marked(content, "+")
    }
}

/** Путь внутри проекта — от его корня, иначе целиком. */
private func shownPath(_ path: String, projectDirectory: String?) -> String {
    guard let project = projectDirectory else { return path }
    let root = URL(fileURLWithPath: project, isDirectory: true).standardizedFileURL.path
    let file = URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: root, isDirectory: true)).standardizedFileURL.path
    let prefix = root.hasSuffix("/") ? root : root + "/"
    return file.hasPrefix(prefix) ? String(file.dropFirst(prefix.count)) : file
}

/**
 * Текст для карточки и показан ли он один в один: невидимые символы (нулевой ширины, теги Unicode, мягкий перенос,
 * смена направления, разделители строк, селекторы начертания, «пустые» буквы) убираются — и тогда разрешить нельзя.
 */
func approvalVisibleText(_ text: String) -> (text: String, isExact: Bool) {
    var scalars = String.UnicodeScalarView()
    var isExact = true
    for scalar in text.unicodeScalars {
        if scalar == "\n" {
            scalars.append(scalar)
        } else if scalar == "\t" {
            scalars.append(contentsOf: "    ".unicodeScalars)
        } else if isHidden(scalar) {
            isExact = false
        } else {
            scalars.append(scalar)
        }
    }
    return (String(scalars), isExact)
}

private func isHidden(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned:
        return true
    default:
        // Селекторы начертания и «пустые» хангыльские буквы выглядят как ничего
        return (0xFE00...0xFE0F).contains(scalar.value) || (0xE0100...0xE01EF).contains(scalar.value)
            || [0x115F, 0x1160, 0x3164, 0xFFA0].contains(scalar.value)
    }
}

/** В адресе сайта не-латинские буквы: «exаmple.com» с кириллической «а» — не тот сайт, что кажется. */
func hasLookalikeHost(_ text: String) -> Bool {
    guard let expression = try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9+.-]*://([^/\s:'"?#@]+@)?([^/\s:'"?#]+)"#) else { return false }
    let range = NSRange(text.startIndex..., in: text)
    return expression.matches(in: text, range: range).contains { match in
        guard let hostRange = Range(match.range(at: 2), in: text) else { return false }
        return text[hostRange].unicodeScalars.contains { !$0.isASCII }
    }
}

// MARK: - «Всегда» и размер правки

/**
 * Правило «больше не спрашивать» по-человечески: «Bash(npm test:*) — в локальные настройки проекта». Только если
 * все предложения — простые правила разрешения, помещаются в строку и понятно, куда пишутся; иначе nil.
 */
private func alwaysRule(_ suggestions: Any?) -> String? {
    guard let list = suggestions as? [Any], !list.isEmpty else { return nil }
    var rules: [String] = []
    var destinations: Set<String> = []
    for suggestion in list {
        if let text = suggestion as? String {
            rules.append(text)
            continue
        }
        guard let object = suggestion as? [String: Any], object["type"] as? String == "addRules",
              (object["behavior"] as? String ?? "allow") == "allow",
              let entries = object["rules"] as? [[String: Any]], !entries.isEmpty
        else { return nil }
        for entry in entries {
            guard let tool = entry["toolName"] as? String else { return nil }
            rules.append((entry["ruleContent"] as? String).map { "\(tool)(\($0))" } ?? tool)
        }
        if let destination = object["destination"] as? String { destinations.insert(destination) }
    }
    let text = rules.joined(separator: ", ")
    guard text.count <= maxRuleLength, approvalVisibleText(text).isExact, destinations.count <= 1 else { return nil }
    guard let destination = destinations.first else { return text }
    return ruleDestinations[destination].map { "\(text) — \($0)" }
}

/** «+12 −3» для правок файлов: сколько строк станет и сколько уйдёт. */
private func changeSize(tool: String, input: [String: Any]) -> String? {
    func lines(_ value: Any?) -> Int {
        guard let text = value as? String, !text.isEmpty else { return 0 }
        return text.split(separator: "\n", omittingEmptySubsequences: false).count
    }
    switch tool {
    case "Edit":
        return "+\(lines(input["new_string"])) −\(lines(input["old_string"]))"
    case "MultiEdit":
        let edits = input["edits"] as? [[String: Any]] ?? []
        return "+\(edits.map { lines($0["new_string"]) }.reduce(0, +)) −\(edits.map { lines($0["old_string"]) }.reduce(0, +))"
    case "Write":
        return "+\(lines(input["content"]))"
    case applyPatchTool:
        return (input["command"] as? String).flatMap(applyPatchChangeSize)
    default:
        return nil
    }
}

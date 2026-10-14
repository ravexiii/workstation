import Foundation
import WorkStationKit

// В PostToolUse приходит и ответ инструмента — прочитанный файл бывает большим; больше — событие пропускаем
private let maxHookInputBytes = 32 * 1024 * 1024
// JSON statusLine — пара килобайт
private let maxStatusLineInputBytes = 1024 * 1024

/** Подключение карточки Claude Code и сами хуки, которые Claude Code вызывает. */
enum ClaudeCommands {
    /**
     * Хуки — в ~/.claude и в настройки Claude в Xcode (в ~/.claude он не смотрит). Каждое место — само по себе:
     * не вышло в одном — второе всё равно подключается, а ошибка — в конце.
     */
    static func setup(arguments: [String], paths: AppPaths) throws {
        if arguments.contains("--remove") {
            try remove(paths: paths)
            return
        }
        guard FileManager.default.isExecutableFile(atPath: paths.installedBinary.path) else {
            throw LifecycleError.notInApp
        }
        let hasTerminalClaude = FileManager.default.fileExists(atPath: paths.claudeFiles.claudeDirectory.path)
        guard hasTerminalClaude || hasXcodeClaude(paths: paths) else {
            print("Claude Code не найден (нет \(paths.display(paths.claudeFiles.claudeDirectory)) и нет Claude в Xcode) — установите его и запустите workstation claude-setup снова.")
            return
        }
        var failure: Error?
        if hasTerminalClaude {
            do { try connectTerminal(arguments: arguments, paths: paths) } catch { failure = error }
        }
        switch connectXcodeClaude(paths: paths) {
        case .connected: print("Claude в Xcode: хуки в \(paths.display(paths.xcodeClaudeSettingsFile)) — их подхватят новые разговоры в Xcode.")
        case .failed(let message): print("Claude в Xcode не подключён: \(message)")
        case .noAgent: break
        }
        if let failure { throw failure }
    }

    private static func remove(paths: AppPaths) throws {
        var failure: Error?
        var backups: [URL] = []
        let steps: [() throws -> URL?] = [
            { try updateAgentSettings(at: paths.claudeSettingsFile) { removingClaudeIntegration(from: $0, binary: paths.installedBinary) } },
            { try disconnectXcodeClaude(paths: paths) },
        ]
        for step in steps {
            do { try step().map { backups.append($0) } } catch { failure = failure ?? error }
        }
        if !backups.isEmpty {
            print("Хуки WorkStation убраны из настроек Claude Code.")
        } else if failure == nil {
            print("Хуков WorkStation в настройках Claude Code нет.")
        }
        backups.forEach { print("Бэкап прежних настроек: \(paths.display($0))") }
        if let failure { throw failure }
    }

    private static func connectTerminal(arguments: [String], paths: AppPaths) throws {
        var keptForeignStatusLine = false
        let backup = try updateAgentSettings(at: paths.claudeSettingsFile) { settings in
            let change = installingClaudeIntegration(
                into: settings,
                binary: paths.installedBinary,
                replaceStatusLine: arguments.contains("--replace-statusline")
            )
            keptForeignStatusLine = change.keptForeignStatusLine
            return change.settings
        }
        print("""
            Готово: карточка Claude Code подключена — открытые сессии Claude Code подхватят хуки сами.
            На карточке: что делает Claude, лимиты 5 ч / неделя (только при входе через подписку claude.ai),
            контекст и статус Claude Code со status.claude.com — внизу каждой страницы.
            """)
        if keptForeignStatusLine {
            print("""
                У вас уже настроен свой statusLine — оставил его. Без statusLine WorkStation на карточке не будет лимитов
                и контекста; заменить: workstation claude-setup --replace-statusline
                """)
        }
        backup.map { print("Бэкап прежних настроек: \(paths.display($0))") }
    }

    /**
     * Хук Claude Code: не падает и ничего не печатает (у UserPromptSubmit stdout попал бы в контекст модели) — кроме
     * PermissionRequest, на который отвечает человек в острове: тогда печатает решение для Claude Code.
     */
    static func hook(event: String?, paths: AppPaths) {
        guard let event = event.flatMap(ClaudeHookEvent.init(rawValue:)),
              let input = readStandardInput(maxBytes: maxHookInputBytes)
        else { return }
        let projectDirectory = ProcessInfo.processInfo.environment["CLAUDE_PROJECT_DIR"]
        recordClaudeHook(event, input: input, files: paths.claudeFiles, projectDirectory: projectDirectory)
        guard event == .permission,
              let answer = answerPermissionFromIsland(
                input: input, projectDirectory: projectDirectory, socket: paths.approvalSocketFile, timeout: islandApprovalWait
              )
        else { return }
        // Claude Code мог уже закрыть канал — тогда просто ничего
        try? FileHandle.standardOutput.write(contentsOf: answer)
    }

    /** statusLine Claude Code: запоминает лимиты и контекст сессии и печатает короткую строку статуса. */
    static func statusLine(paths: AppPaths) {
        guard let input = readStandardInput(maxBytes: maxStatusLineInputBytes) else { return }
        print(recordStatusLine(input: input, files: paths.claudeFiles))
    }
}

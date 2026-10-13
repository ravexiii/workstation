import Foundation
import WorkStationKit

// В PostToolUse приходит и ответ инструмента — прочитанный файл бывает большим; больше — событие пропускаем
private let maxHookInputBytes = 32 * 1024 * 1024
// JSON statusLine — пара килобайт
private let maxStatusLineInputBytes = 1024 * 1024

/** Подключение карточки Claude Code и сами хуки, которые Claude Code вызывает. */
enum ClaudeCommands {
    static func setup(arguments: [String], paths: AppPaths) throws {
        if arguments.contains("--remove") {
            let backup = try updateClaudeSettings(at: paths.claudeSettingsFile) {
                removingClaudeIntegration(from: $0, binary: paths.installedBinary)
            }
            print(backup == nil ? "Хуков WorkStation в настройках Claude Code нет." : "Хуки WorkStation убраны из \(paths.display(paths.claudeSettingsFile)).")
            backup.map { print("Бэкап прежних настроек: \(paths.display($0))") }
            return
        }
        guard FileManager.default.isExecutableFile(atPath: paths.installedBinary.path) else {
            throw LifecycleError.notInApp
        }
        guard FileManager.default.fileExists(atPath: paths.claudeFiles.claudeDirectory.path) else {
            print("Claude Code не найден (нет \(paths.display(paths.claudeFiles.claudeDirectory))) — установите его и запустите workstation claude-setup снова.")
            return
        }
        var keptForeignStatusLine = false
        let backup = try updateClaudeSettings(at: paths.claudeSettingsFile) { settings in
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

    /** Хук Claude Code: ничего не печатает (у UserPromptSubmit stdout попал бы в контекст модели) и не падает. */
    static func hook(event: String?, paths: AppPaths) {
        guard let event = event.flatMap(ClaudeHookEvent.init(rawValue:)),
              let input = readStandardInput(maxBytes: maxHookInputBytes)
        else { return }
        let projectDirectory = ProcessInfo.processInfo.environment["CLAUDE_PROJECT_DIR"]
        recordClaudeHook(event, input: input, files: paths.claudeFiles, projectDirectory: projectDirectory)
    }

    /** statusLine Claude Code: запоминает лимиты и контекст сессии и печатает короткую строку статуса. */
    static func statusLine(paths: AppPaths) {
        guard let input = readStandardInput(maxBytes: maxStatusLineInputBytes) else { return }
        print(recordStatusLine(input: input, files: paths.claudeFiles))
    }
}

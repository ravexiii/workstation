import Foundation
import WorkStationKit

// В PostToolUse приходит и вывод команды — бывает большим; больше — событие пропускаем
private let maxHookInputBytes = 32 * 1024 * 1024

/** Подключение Codex и хук, который Codex вызывает. */
enum CodexCommands {
    static func setup(arguments: [String], paths: AppPaths) throws {
        if arguments.contains("--remove") {
            let backup = try updateAgentSettings(at: paths.codexHooksFile) {
                removingCodexIntegration(from: $0, binary: paths.installedBinary)
            }
            print(backup == nil ? "Хуков WorkStation в настройках Codex нет." : "Хуки WorkStation убраны из \(paths.display(paths.codexHooksFile)).")
            backup.map { print("Бэкап прежних настроек: \(paths.display($0))") }
            return
        }
        guard FileManager.default.isExecutableFile(atPath: paths.installedBinary.path) else {
            throw LifecycleError.notInApp
        }
        guard FileManager.default.fileExists(atPath: paths.codexFiles.claudeDirectory.path) else {
            print("Codex не найден (нет \(paths.display(paths.codexFiles.claudeDirectory))) — установите его и запустите workstation codex-setup снова.")
            return
        }
        let backup = try updateAgentSettings(at: paths.codexHooksFile) {
            installingCodexIntegration(into: $0, binary: paths.installedBinary)
        }
        print("""
            Готово: хуки WorkStation добавлены в \(paths.display(paths.codexHooksFile)).
            Codex запускает новые хуки только после проверки: откройте Codex, наберите /hooks и доверьте хукам
            WorkStation. Дальше остров показывает, что делает Codex, его лимиты и запросы разрешений.
            """)
        backup.map { print("Бэкап прежних настроек: \(paths.display($0))") }
    }

    /**
     * Хук Codex: не падает и ничего не печатает (у UserPromptSubmit stdout попал бы в контекст модели) — кроме
     * PermissionRequest, на который отвечает человек в острове: тогда печатает решение для Codex.
     */
    static func hook(event: String?, paths: AppPaths) {
        guard let event = event.flatMap(ClaudeHookEvent.init(rawValue:)),
              let input = readStandardInput(maxBytes: maxHookInputBytes)
        else { return }
        recordCodexHook(event, input: input, files: paths.codexFiles)
        guard event == .permission else { return }
        guard let answer = answerPermissionFromIsland(
            input: input, projectDirectory: nil, socket: paths.approvalSocketFile, timeout: islandApprovalWait, agent: .codex
        ) else {
            // Вопрос уходит в терминал — сессия ждёт человека
            recordCodexPermissionInTerminal(input: input, files: paths.codexFiles)
            return
        }
        // Codex мог уже закрыть канал — тогда просто ничего
        try? FileHandle.standardOutput.write(contentsOf: answer)
    }
}

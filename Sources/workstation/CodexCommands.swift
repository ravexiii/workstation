import Foundation
import WorkStationKit

// В PostToolUse приходит и вывод команды — бывает большим; больше — событие пропускаем
private let maxHookInputBytes = 32 * 1024 * 1024

/** Подключение Codex и хук, который Codex вызывает. */
enum CodexCommands {
    /**
     * Хуки — в ~/.codex и в hooks.json Codex в Xcode (в ~/.codex он не смотрит). Каждое место — само по себе:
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
        let hasTerminalCodex = FileManager.default.fileExists(atPath: paths.codexFiles.claudeDirectory.path)
        guard hasTerminalCodex || hasXcodeCodex(paths: paths) else {
            print("Codex не найден (нет \(paths.display(paths.codexFiles.claudeDirectory)) и нет Codex в Xcode) — установите его и запустите workstation codex-setup снова.")
            return
        }
        var failure: Error?
        if hasTerminalCodex {
            do { try connectTerminal(paths: paths) } catch { failure = error }
        }
        switch connectXcodeCodex(paths: paths) {
        case .connected:
            // Своего /hooks у Xcode нет — доверяют в терминальном Codex с той же папкой
            print("""
                Codex в Xcode: хуки в \(paths.display(paths.xcodeCodexHooksFile)). Доверить им — один раз в Терминале:
                \(xcodeCodexTrustCommand(paths: paths)), затем /hooks.
                """)
        case .failed(let message): print("Codex в Xcode не подключён: \(message)")
        case .noAgent: break
        }
        if let failure { throw failure }
    }

    private static func remove(paths: AppPaths) throws {
        var failure: Error?
        var backups: [URL] = []
        let steps: [() throws -> URL?] = [
            { try updateAgentSettings(at: paths.codexHooksFile) { removingCodexIntegration(from: $0, binary: paths.installedBinary) } },
            { try disconnectXcodeCodex(paths: paths) },
        ]
        for step in steps {
            do { try step().map { backups.append($0) } } catch { failure = failure ?? error }
        }
        if !backups.isEmpty {
            print("Хуки WorkStation убраны из настроек Codex.")
        } else if failure == nil {
            print("Хуков WorkStation в настройках Codex нет.")
        }
        backups.forEach { print("Бэкап прежних настроек: \(paths.display($0))") }
        if let failure { throw failure }
    }

    private static func connectTerminal(paths: AppPaths) throws {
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

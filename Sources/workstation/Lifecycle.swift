import Foundation
import WorkStationKit

private let statusLogLines = 5
private let statusLogTailBytes: UInt64 = 4096
// Старый uninstall — секунды; дольше — что-то зависло, дальше уберём сами
private let legacyUninstallTimeout: TimeInterval = 60
private let processPollInterval: TimeInterval = 0.2

enum LifecycleError: LocalizedError {
    case notInApp
    case partlyUninstalled([String])

    var errorDescription: String? {
        switch self {
        case .notInApp:
            return "Установка — из приложения: откройте \(ProductIdentity.current.appName) двойным щелчком"
        case .partlyUninstalled(let problems):
            return "Удалено не всё: " + problems.joined(separator: "; ")
        }
    }
}

/** Итог установки — для окна установщика. */
struct InstallOutcome {
    let migration: MigrationReport?
    let removedLegacy: Bool
}

/**
 * Установка, обновление, перенос прежней версии и удаление. Всё в домашней папке, без sudo. Секреты сохраняет сам процесс
 * приложения — владельцем записи в связке ключей становится та же программа, что потом их читает.
 */
enum Lifecycle {
    /**
     * Ставит приложение в ~/Applications, переносит прежнюю установку (настройки, секреты; потом её собственный
     * uninstall убирает её агент, ярлык, хуки и записи связки ключей), ставит агент автозапуска и открывает окно.
     */
    static func install(paths: AppPaths, log: (String) -> Void) throws -> InstallOutcome {
        guard let app = AppInstaller.runningApp else { throw LifecycleError.notInApp }
        log("Копирую приложение в ~/Applications…")
        try AppInstaller(paths: paths).install(from: app)

        var migration: MigrationReport?
        var removedLegacy = false
        if let legacy = findLegacyInstall(home: paths.home) {
            log("Переношу настройки \(legacy.product.displayName) — macOS может спросить доступ к связке ключей, разрешите…")
            let report = migrateSettings(from: legacy, to: paths, secrets: .keychain())
            migration = report
            if report.isSettingsComplete {
                log("Убираю \(legacy.product.displayName)…")
                removedLegacy = removeLegacy(legacy, log: log)
                if report.hadClaudeHooks { connectClaude(paths: paths) }
            } else {
                // Настройки не перенеслись — его файлы оставляем, чтобы ничего не потерять; выключаем только его
                // автозапуск, иначе две программы делили бы один LCD
                log("Настройки \(legacy.product.displayName) перенеслись не все — его файлы оставляю")
                LaunchAgent(paths: legacy).uninstall()
            }
        } else {
            resaveSecrets(paths: paths)
            connectXcodeAgents(paths: paths, log: log)
        }

        log("Включаю автозапуск…")
        try LaunchAgent(paths: paths).install()
        try? requestAppWindow(paths: paths)
        LaunchAgent(paths: paths).start()
        return InstallOutcome(migration: migration, removedLegacy: removedLegacy)
    }

    /**
     * Обновление: новая версия — другая подпись, и записи связки ключей, сохранённые прежней, она прочитает только
     * с вопросом macOS. Пересохраняем их здесь один раз — дальше агент читает без вопросов.
     */
    private static func resaveSecrets(paths: AppPaths) {
        if let board = try? loadBoardSettings(paths: paths), let token = try? KeychainTokenStore().load(account: tokenAccount(board)) {
            try? KeychainTokenStore().save(token, account: tokenAccount(board))
        }
        if let mail = (try? loadMailSettings(paths: paths)) ?? nil, !isMailSetupNeeded(paths: paths) {
            let account = mailPasswordAccount(mail)
            if let password = try? KeychainTokenStore.mailPasswords.load(account: account) {
                try? KeychainTokenStore.mailPasswords.save(password, account: account)
            }
        }
    }

    /**
     * Хуки, уже подключённые для терминала, — ещё и агентам Xcode: до 2.2.1 туда не ставились, и остров не видел
     * Claude и Codex, запущенных в Xcode. Не вышло — не беда для установки, только запись в журнал.
     */
    private static func connectXcodeAgents(paths: AppPaths, log: (String) -> Void) {
        let binary = paths.installedBinary
        let hasClaude = readAgentSettings(paths.claudeSettingsFile).map { hasClaudeIntegration($0, binary: binary) } ?? false
        let hasCodex = readAgentSettings(paths.codexHooksFile).map { hasCodexIntegration($0, binary: binary) } ?? false
        if hasClaude, case .failed(let message) = connectXcodeClaude(paths: paths) { log("Claude в Xcode не подключён: \(message)") }
        if hasCodex, case .failed(let message) = connectXcodeCodex(paths: paths) { log("Codex в Xcode не подключён: \(message)") }
    }

    /**
     * Прежнюю установку убирает её же программа: записи связки ключей принадлежат ей, и она удаляет их без вопросов.
     * Не вышло — убираем сами всё, кроме этих записей (их можно удалить в «Связке ключей»).
     * @return убрана ли прежняя установка её же uninstall
     */
    private static func removeLegacy(_ legacy: AppPaths, log: (String) -> Void) -> Bool {
        if FileManager.default.isExecutableFile(atPath: legacy.installedBinary.path),
           run(legacy.installedBinary, arguments: ["uninstall"], timeout: legacyUninstallTimeout) == 0 {
            return true
        }
        log("\(legacy.product.displayName) не удалился сам — убираю его файлы")
        LaunchAgent(paths: legacy).uninstall()
        CommandLink(paths: legacy).uninstall()
        try? FileManager.default.removeItem(at: legacy.installedApp)
        _ = try? updateAgentSettings(at: legacy.claudeSettingsFile) { removingClaudeIntegration(from: $0, binary: legacy.installedBinary) }
        for item in [legacy.supportDirectory, legacy.claudeFiles.integrationDirectory, legacy.logFile] {
            try? FileManager.default.removeItem(at: item)
        }
        return false
    }

    /** Хуки Claude Code с путём к этой программе; свой statusLine человека остаётся. */
    @discardableResult
    static func connectClaude(paths: AppPaths, replaceStatusLine: Bool = false) -> ClaudeSettingsChange? {
        var change: ClaudeSettingsChange?
        _ = try? updateAgentSettings(at: paths.claudeSettingsFile) { settings in
            let result = installingClaudeIntegration(into: settings, binary: paths.installedBinary, replaceStatusLine: replaceStatusLine)
            change = result
            return result.settings
        }
        if case .failed(let message) = connectXcodeClaude(paths: paths) { log("Claude в Xcode не подключён: \(message)") }
        return change
    }

    /**
     * Удаляет всё, что получится, даже если какой-то шаг сорвался, и в конце говорит, что осталось. Агент
     * останавливается последним: из окна удаляет сам агент, и остановка завершает его процесс.
     */
    static func uninstall(paths: AppPaths) throws {
        var problems: [String] = []
        do {
            try updateAgentSettings(at: paths.claudeSettingsFile) { removingClaudeIntegration(from: $0, binary: paths.installedBinary) }
        } catch {
            problems.append("хуки Claude Code: \(error.localizedDescription)")
        }
        do {
            try updateAgentSettings(at: paths.codexHooksFile) { removingCodexIntegration(from: $0, binary: paths.installedBinary) }
        } catch {
            problems.append("хуки Codex: \(error.localizedDescription)")
        }
        do {
            try disconnectXcodeClaude(paths: paths)
        } catch {
            problems.append("хуки Claude в Xcode: \(error.localizedDescription)")
        }
        do {
            try disconnectXcodeCodex(paths: paths)
        } catch {
            problems.append("хуки Codex в Xcode: \(error.localizedDescription)")
        }
        if let board = try? loadBoardSettings(paths: paths) {
            do {
                try KeychainTokenStore().delete(account: tokenAccount(board))
            } catch {
                problems.append("токен: \(error.localizedDescription)")
            }
        }
        if let mail = (try? loadMailSettings(paths: paths)) ?? nil {
            do {
                try KeychainTokenStore.mailPasswords.delete(account: mailPasswordAccount(mail))
            } catch {
                problems.append("пароль почты: \(error.localizedDescription)")
            }
        }
        let items = [paths.supportDirectory, paths.claudeFiles.integrationDirectory, paths.codexFiles.integrationDirectory, paths.logFile, paths.installedApp]
        for item in items
            where FileManager.default.fileExists(atPath: item.path) {
            do {
                try FileManager.default.removeItem(at: item)
            } catch {
                problems.append("\(paths.display(item)): \(error.localizedDescription)")
            }
        }
        guard problems.isEmpty else {
            LaunchAgent(paths: paths).uninstall()
            throw LifecycleError.partlyUninstalled(problems)
        }
        LaunchAgent(paths: paths).uninstall()
    }

    /** Команда Терминала и Launchpad: окно показывает агент, а если он выключен — сначала запускается он. */
    static func openWindow(paths: AppPaths) throws {
        try requestAppWindow(paths: paths)
        LaunchAgent(paths: paths).start()
    }

    static func toggle(paths: AppPaths) throws {
        let isHidden = try toggleBoardHidden(paths: paths)
        print(isHidden ? "Доска скрыта — на LCD заставка." : "Доска снова на LCD.")
    }

    static func status(paths: AppPaths) {
        let board = try? loadBoardSettings(paths: paths)
        let mail = (try? loadMailSettings(paths: paths)) ?? nil
        let settings = readAgentSettings(paths.claudeSettingsFile)
        let codexHooks = readAgentSettings(paths.codexHooksFile)
        let profile = loadCompanyProfile(paths: paths)
        print("""
            \(paths.product.displayName) \(appVersion)
              Приложение:  \(FileManager.default.fileExists(atPath: paths.installedApp.path) ? paths.display(paths.installedApp) : "не установлено")
              Автозапуск:  \(LaunchAgent(paths: paths).isRunning ? "работает" : "не запущен")
              Профиль:     \(profile.name ?? "по умолчанию")
              Доска:       \(board?.summary ?? "не настроена")
              Токен:       \(board.map { KeychainTokenStore().contains(account: tokenAccount($0)) ? "в связке ключей" : "нет" } ?? "—")
              Почта:       \(mail.map { $0.summary + (isMailSetupNeeded(paths: paths) ? " — нужно войти заново" : "") } ?? "не подключена")
              На LCD:      \(isBoardHidden(paths: paths) ? "заставка, доска скрыта" : "доска")
              Claude Code: \(settings.map { hasClaudeIntegration($0, binary: paths.installedBinary) } == true ? "подключён" : "не подключён")
              Codex:       \(codexHooks.map { hasCodexIntegration($0, binary: paths.installedBinary) } == true ? "подключён" : "не подключён")
              В Xcode:     \(xcodeAgentsSummary(paths: paths) ?? "агентов нет")
            """)
        let tail = logTail(paths.logFile)
        guard !tail.isEmpty else { return }
        print("Лог \(paths.display(paths.logFile)):")
        tail.forEach { print("  \($0)") }
    }

    private static func logTail(_ file: URL) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > statusLogTailBytes ? size - statusLogTailBytes : 0)
        let text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        // Лог мог дописать кто угодно — в Терминал без escape-кодов
        return Array(text.split(separator: "\n").suffix(statusLogLines).map { displaySafe(String($0)) })
    }

    /** Код выхода; nil — не запустилась или не уложилась в [timeout] (тогда остановлена). */
    private static func run(_ program: URL, arguments: [String], timeout: TimeInterval) -> Int32? {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.environment = childProcessEnvironment()
        // Старый uninstall ничего не спрашивает; stdin закрыт — если вдруг спросит, сразу получит конец ввода
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: processPollInterval)
        }
        guard !process.isRunning else {
            process.terminate()
            return nil
        }
        return process.terminationStatus
    }
}

extension AppPaths {
    /** ~/Library/Logs/WorkStation.log вместо полного пути — короче и понятнее в подсказках. */
    func display(_ url: URL) -> String {
        url.path.hasPrefix(home.path + "/") ? "~" + url.path.dropFirst(home.path.count) : url.path
    }
}

func nonBlankText(_ text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}

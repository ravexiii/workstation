import Foundation

/** Команда «показать окно» — её зовут Launchpad (через агент) и Терминал. */
public let openWindowCommand = "open"
// Просьба открыть окно, которую агент не забрал за минуту (не запустился), — уже не актуальна: иначе окно
// выскочило бы само при следующем входе в систему
private let windowRequestLifetime: TimeInterval = 60

/** Где программа хранит себя, настройки и лог. Без прав администратора — всё в домашней папке. */
public struct AppPaths: Sendable {
    public let home: URL
    /** Чьи пути: текущей программы или старой установки, которую нужно найти и убрать. */
    public let product: ProductIdentity

    public init(home: URL = defaultHome(), product: ProductIdentity = .current) {
        self.home = home
        self.product = product
    }

    /**
     * $HOME, как у Claude Code (Node берёт его же), — иначе хуки и программа смотрели бы в разные папки;
     * homeDirectoryForCurrentUser переменную HOME не учитывает.
     */
    public static func defaultHome(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        environment["HOME"].flatMap(nonBlank).map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    public var supportDirectory: URL { home.appendingPathComponent("Library/Application Support/\(product.directoryName)") }
    /** Приложение в ~/Applications: WorkStation целиком или (у прежней версии) ярлык-скрипт. */
    public var installedApp: URL { home.appendingPathComponent("Applications/\(product.appName)") }
    /**
     * Программа, которую запускают агент автозапуска и хуки Claude: внутри установленного приложения — или,
     * у прежней версии, копия в Application Support.
     */
    public var installedBinary: URL {
        product.installsAsApp
            ? installedApp.appendingPathComponent("Contents/MacOS/\(product.commandName)")
            : supportDirectory.appendingPathComponent(product.commandName)
    }
    public var configFile: URL { supportDirectory.appendingPathComponent("config.json") }
    public var lockFile: URL { supportDirectory.appendingPathComponent("\(product.commandName).lock") }
    /** Есть файл — доска скрыта (`workstation toggle`); файл, а не память процесса, чтобы пережить перезапуск. */
    public var hiddenFlagFile: URL { supportDirectory.appendingPathComponent("hidden") }
    /** Есть файл — приложение или `workstation open` попросили агента показать окно. */
    public var showWindowFlagFile: URL { supportDirectory.appendingPathComponent("show-window") }
    public var mailConfigFile: URL { supportDirectory.appendingPathComponent("mail.json") }
    public var mailSetupNeededFile: URL { supportDirectory.appendingPathComponent("mail-setup-needed") }
    /** Профиль компании: адреса по умолчанию, цвет, тексты. */
    public var profileFile: URL { supportDirectory.appendingPathComponent("profile.json") }
    /** Остров у выреза: показывать ли и на каком экране. */
    public var islandSettingsFile: URL { supportDirectory.appendingPathComponent("island.json") }
    /** Через него хуки Claude Code и Codex спрашивают разрешение в острове; есть, пока агент работает. */
    public var approvalSocketFile: URL { supportDirectory.appendingPathComponent("approvals.sock") }
    public var launchAgentFile: URL { home.appendingPathComponent("Library/LaunchAgents/\(product.launchAgentLabel).plist") }
    public var logFile: URL { home.appendingPathComponent("Library/Logs/\(product.directoryName).log") }
    public var claudeFiles: ClaudeFiles {
        ClaudeFiles(claudeDirectory: home.appendingPathComponent(".claude"), integrationName: product.directoryName)
    }
    public var claudeSettingsFile: URL { home.appendingPathComponent(".claude/settings.json") }
    /** Файлы хуков Codex — в ~/.codex/<WorkStation>, в том же формате, что у Claude Code. */
    public var codexFiles: ClaudeFiles {
        ClaudeFiles(claudeDirectory: home.appendingPathComponent(".codex"), integrationName: product.directoryName)
    }
    public var codexHooksFile: URL { home.appendingPathComponent(".codex/hooks.json") }
    /**
     * Настройки агентов Xcode: Claude и Codex, запущенные в Xcode, берут их только отсюда (Xcode подставляет
     * CLAUDE_CONFIG_DIR и CODEX_HOME), а ~/.claude и ~/.codex не видят. Папки создаёт сам Xcode.
     */
    public var xcodeAgentsDirectory: URL { home.appendingPathComponent("Library/Developer/Xcode/CodingAssistant") }
    public var xcodeClaudeConfigDirectory: URL { xcodeAgentsDirectory.appendingPathComponent("ClaudeAgentConfig") }
    public var xcodeClaudeSettingsFile: URL { xcodeClaudeConfigDirectory.appendingPathComponent("settings.json") }
    public var xcodeCodexDirectory: URL { xcodeAgentsDirectory.appendingPathComponent("codex") }
    public var xcodeCodexHooksFile: URL { xcodeCodexDirectory.appendingPathComponent("hooks.json") }
}

/** Читает config.json; нет файла — доска ещё не выбрана. */
public func loadBoardSettings(paths: AppPaths) throws -> BoardSettings {
    guard let data = try? Data(contentsOf: paths.configFile) else { throw JiraConfigError.notConfigured }
    return try JSONDecoder().decode(BoardSettings.self, from: data)
}

public func saveBoardSettings(_ settings: BoardSettings, paths: AppPaths) throws {
    try writeSettings(settings, to: paths.configFile, paths: paths)
}

/** Настройки — читаемый JSON: коллега может заглянуть в него и поправить руками. Читать его может только владелец. */
func writeSettings<Settings: Encodable>(_ settings: Settings, to file: URL, paths: AppPaths) throws {
    try ensurePrivateDirectory(paths.supportDirectory)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    // Файл становится активным только после выставления прав. Иначе ошибка chmod
    // могла бы вернуть старый токен к уже заменённому config.json.
    let temporary = file.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
    defer { try? FileManager.default.removeItem(at: temporary) }
    try writePrivateFile(encoder.encode(settings), to: temporary)
    guard rename(temporary.path, file.path) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

/**
 * Установки до 1.7 создали папку и настройки читаемыми всем пользователям Mac (адрес почты, логин, доска) —
 * агент при запуске закрывает их.
 */
public func restrictSupportFiles(paths: AppPaths) {
    let agentDirectories = [paths.claudeFiles, paths.codexFiles].flatMap { files in
        [files.integrationDirectory, files.sessionsDirectory, files.statusLineDirectory]
    }
    let directories = [paths.supportDirectory] + agentDirectories
    for directory in directories {
        restrictPermissions(directory, type: S_IFDIR, mode: 0o700)
    }
    for file in [paths.configFile, paths.mailConfigFile, paths.logFile] {
        restrictPermissions(file, type: S_IFREG, mode: 0o600)
    }
}

private func restrictPermissions(_ url: URL, type: mode_t, mode: mode_t) {
    withOwnItem(url, type: type, flags: O_RDONLY) { descriptor, _ in
        _ = fchmod(descriptor, mode)
    }
}

// Проверяем и меняем один и тот же объект. Не следуем по ссылкам и не трогаем чужие файлы.
func withOwnItem(_ url: URL, type: mode_t, flags: Int32, _ action: (Int32, stat) -> Void) {
    let descriptor = open(url.path, flags | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { return }
    defer { close(descriptor) }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == type, info.st_uid == geteuid(),
          type == S_IFDIR || info.st_nlink == 1 else { return }
    action(descriptor, info)
}

public func isBoardHidden(paths: AppPaths) -> Bool {
    FileManager.default.fileExists(atPath: paths.hiddenFlagFile.path)
}

/** Просьба к агенту показать окно — файлом-флагом, как toggle: агент проверяет его раз в секунду. */
public func requestAppWindow(paths: AppPaths) throws {
    try ensurePrivateDirectory(paths.supportDirectory)
    try Data().write(to: paths.showWindowFlagFile)
}

/** @return просили ли показать окно только что; просьба снимается в любом случае */
public func takeAppWindowRequest(paths: AppPaths, now: Date = Date()) -> Bool {
    let flag = paths.showWindowFlagFile
    guard let requestedAt = (try? FileManager.default.attributesOfItem(atPath: flag.path))?[.modificationDate] as? Date,
          (try? FileManager.default.removeItem(at: flag)) != nil else { return false }
    return now.timeIntervalSince(requestedAt) < windowRequestLifetime
}

/** Скрывает доску, если она на экране, и наоборот. @return скрыта ли она теперь */
@discardableResult
public func toggleBoardHidden(paths: AppPaths) throws -> Bool {
    if isBoardHidden(paths: paths) {
        try FileManager.default.removeItem(at: paths.hiddenFlagFile)
        return false
    }
    try ensurePrivateDirectory(paths.supportDirectory)
    try Data().write(to: paths.hiddenFlagFile)
    return true
}

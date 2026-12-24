import Foundation

/** Что перенеслось из прежней установки — для итогового сообщения и лога. */
public struct MigrationReport: Equatable, Sendable {
    public var movedBoard = false
    public var movedMail = false
    public var movedToken = false
    public var movedPassword = false
    /** Были ли подключены хуки Claude Code прежней установки — их нужно поставить заново. */
    public var hadClaudeHooks = false
    /** Что не получилось — человеку стоит знать, но перенос продолжается. */
    public var problems: [String] = []
    /**
     * Доска и почта перенеслись (или в новой уже были свои) — прежнюю установку можно убирать. Секреты сюда
     * не входят: токен и пароль можно ввести заново, а адрес доски и почты потерять нельзя.
     */
    public var isSettingsComplete = true

    public init() {}
}

/** Установка прежней версии в этой домашней папке; nil — её нет. */
public func findLegacyInstall(home: URL, product: ProductIdentity = .legacy) -> AppPaths? {
    let legacy = AppPaths(home: home, product: product)
    let fileManager = FileManager.default
    let exists = fileManager.fileExists(atPath: legacy.supportDirectory.path) || fileManager.fileExists(atPath: legacy.launchAgentFile.path)
    return exists ? legacy : nil
}

/** Связка ключей прежней установки и новой: токен Jira и пароль почты. */
public struct SecretStores: Sendable {
    public let legacyJira: TokenStore
    public let legacyMail: TokenStore
    public let jira: TokenStore
    public let mail: TokenStore

    public init(legacyJira: TokenStore, legacyMail: TokenStore, jira: TokenStore, mail: TokenStore) {
        self.legacyJira = legacyJira
        self.legacyMail = legacyMail
        self.jira = jira
        self.mail = mail
    }

    public static func keychain(legacy: ProductIdentity = .legacy, current: ProductIdentity = .current) -> SecretStores {
        SecretStores(
            legacyJira: KeychainTokenStore(service: legacy.jiraKeychainService, label: "токен Jira"),
            legacyMail: KeychainTokenStore(service: legacy.mailKeychainService, label: "пароль почты"),
            jira: KeychainTokenStore(service: current.jiraKeychainService, label: "токен Jira"),
            mail: KeychainTokenStore(service: current.mailKeychainService, label: "пароль почты")
        )
    }
}

/**
 * Переносит настройки прежней установки в новую: доску, почту, скрытую доску, профиль компании (если его не было —
 * собирается из адресов) и секреты. Уже настроенное в новой не трогает. Секреты читаются из записей прежней
 * установки — macOS спросит разрешение; отказ — не ошибка переноса: токен и пароль введут заново в окне.
 * Прежнюю установку не удаляет — это делает её собственный uninstall.
 */
public func migrateSettings(from legacy: AppPaths, to paths: AppPaths, secrets: SecretStores) -> MigrationReport {
    var report = MigrationReport()
    let board: BoardSettings?
    do {
        board = try loadBoardSettings(paths: legacy)
    } catch JiraConfigError.notConfigured {
        board = nil
    } catch {
        board = nil
        report.isSettingsComplete = false
        report.problems.append("доска: \(legacy.configFile.lastPathComponent) не читается — \(error.localizedDescription)")
    }
    let mail: MailSettings?
    do {
        mail = try loadMailSettings(paths: legacy)
    } catch {
        mail = nil
        report.isSettingsComplete = false
        report.problems.append("почта: \(legacy.mailConfigFile.lastPathComponent) не читается — \(error.localizedDescription)")
    }

    if let board, (try? loadBoardSettings(paths: paths)) == nil {
        do {
            try saveBoardSettings(board, paths: paths)
            report.movedBoard = true
        } catch {
            report.isSettingsComplete = false
            report.problems.append("доска: \(error.localizedDescription)")
        }
    }
    if let mail, ((try? loadMailSettings(paths: paths)) ?? nil) == nil {
        do {
            try saveMailSettings(mail, paths: paths)
            if isMailSetupNeeded(paths: legacy) { try markMailSetupNeeded(paths: paths) }
            report.movedMail = true
        } catch {
            report.isSettingsComplete = false
            report.problems.append("почта: \(error.localizedDescription)")
        }
    }
    if isBoardHidden(paths: legacy), !isBoardHidden(paths: paths) {
        try? toggleBoardHidden(paths: paths)
    }
    if !FileManager.default.fileExists(atPath: paths.profileFile.path) {
        let existing = readSmallFile(legacy.profileFile).flatMap { try? parseCompanyProfile($0) }
        try? saveCompanyProfile(existing ?? profileFromSettings(board: board, mail: mail, base: .neutral), paths: paths)
    }

    if let board, report.movedBoard {
        // Прежняя версия не различала порты: токен для jira.example.com:8443 лежит под jira.example.com
        let account = tokenAccount(board)
        let legacyAccount = secrets.legacyJira.contains(account: account) ? account : legacyTokenAccount(board)
        report.movedToken = moveSecret(account: legacyAccount, from: secrets.legacyJira, to: secrets.jira, as: account, what: "токен Jira", report: &report)
    }
    if let mail, report.movedMail, !isMailSetupNeeded(paths: legacy) {
        // 1.7 хранила пароль под «сервер|логин», раньше — под логином
        let account = mailPasswordAccount(mail)
        let legacyAccount = secrets.legacyMail.contains(account: account) ? account : legacyMailPasswordAccount(mail)
        report.movedPassword = moveSecret(account: legacyAccount, from: secrets.legacyMail, to: secrets.mail, as: account, what: "пароль почты", report: &report)
        if !report.movedPassword { try? markMailSetupNeeded(paths: paths) }
    }

    let claudeSettings = (try? Data(contentsOf: legacy.claudeSettingsFile))
        .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    report.hadClaudeHooks = claudeSettings.map { hasClaudeIntegration($0, binary: legacy.installedBinary) } ?? false
    return report
}

private func moveSecret(
    account: String,
    from source: TokenStore,
    to target: TokenStore,
    as targetAccount: String? = nil,
    what: String,
    report: inout MigrationReport
) -> Bool {
    do {
        guard let secret = try source.load(account: account) else { return false }
        try target.save(secret, account: targetAccount ?? account)
        return true
    } catch {
        report.problems.append("\(what): \(error.localizedDescription) — введите заново в окне")
        return false
    }
}

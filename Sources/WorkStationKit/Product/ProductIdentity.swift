import Foundation

/**
 * Как программа называется на Mac: папки, агент автозапуска, записи связки ключей, команда Терминала, приложение.
 * Всё в одном месте — смена имени не оставит хвостов, а перенос найдёт прежнюю установку по её имени.
 */
public struct ProductIdentity: Equatable, Sendable {
    /** Имя для людей — в окне, меню, Launchpad. */
    public let displayName: String
    /** Команда Терминала и имя исполняемого файла. */
    public let commandName: String
    /** Папка в Application Support, имя лога и папка в ~/.claude. */
    public let directoryName: String
    public let launchAgentLabel: String
    /** Записи связки ключей: токен Jira и пароль почты. */
    public let jiraKeychainService: String
    public let mailKeychainService: String
    /**
     * true — ставится как приложение в ~/Applications (агент запускает исполняемый файл внутри него);
     * false — как у прежней версии: копия программы в Application Support и ярлык-скрипт в ~/Applications.
     */
    public let installsAsApp: Bool

    public static let workStation = ProductIdentity(
        displayName: "WorkStation",
        commandName: "workstation",
        directoryName: "WorkStation",
        launchAgentLabel: "local.workstation",
        jiraKeychainService: "workstation.jira",
        mailKeychainService: "workstation.mail",
        installsAsApp: true
    )

    /** Прежняя версия программы (до 2.0) — её установку WorkStation находит, переносит и убирает. */
    public static let previous = ProductIdentity(
        displayName: "jira-lcd",
        commandName: "jira-lcd",
        directoryName: "jira-lcd",
        launchAgentLabel: "local.jira-lcd",
        jiraKeychainService: "jira-lcd",
        mailKeychainService: "jira-lcd-mail",
        installsAsApp: false
    )

    /** То, как программа называется сейчас. */
    public static let current = developmentOverride("WORKSTATION_TEST_PRODUCT") ?? workStation
    /** Прежняя установка, которую переносит установщик. */
    public static let legacy = developmentOverride("WORKSTATION_TEST_LEGACY") ?? previous

    /** Приложение в ~/Applications: у WorkStation — сама программа, у прежней версии — ярлык-скрипт. */
    public var appName: String { "\(displayName).app" }
    public var appIdentifier: String { installsAsApp ? launchAgentLabel : "\(launchAgentLabel).app" }
    /** Расширение бэкапа ~/.claude/settings.json: «settings.json.bak-workstation-<секунды Unix>». */
    public var settingsBackupPrefix: String { "bak-\(commandName)-" }

    /**
     * Только в отладочной сборке: другое имя для проверки установки и переноса на настоящем Mac — без агента
     * local.workstation, без записей связки ключей человека. В релизе переменная не действует.
     */
    private static func developmentOverride(_ variable: String) -> ProductIdentity? {
        #if DEBUG
        guard let name = ProcessInfo.processInfo.environment[variable], !name.isEmpty,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" })
        else { return nil }
        return ProductIdentity(
            displayName: name,
            commandName: name,
            directoryName: name,
            launchAgentLabel: "local.\(name)",
            jiraKeychainService: "\(name).jira",
            mailKeychainService: "\(name).mail",
            installsAsApp: variable == "WORKSTATION_TEST_PRODUCT"
        )
        #else
        return nil
        #endif
    }
}

import Foundation
import WorkStationKit

enum ProfileCommandError: LocalizedError {
    case usage
    case declined
    case fileExists(String)

    var errorDescription: String? {
        switch self {
        case .usage: return "profile show | profile import <файл> | profile export <файл> | profile reset"
        case .declined: return "Профиль не импортирован"
        case .fileExists(let path): return "\(path) уже есть — выберите другое имя"
        }
    }
}

/**
 * Профиль компании из Терминала. Импорт показывает серверы, которым профиль предлагает доверять, и ждёт «да»:
 * пароль домена будет уходить на указанный сервер почты.
 */
enum ProfileCommands {
    static func run(arguments: [String], paths: AppPaths) throws {
        switch (arguments.first, arguments.count) {
        case ("show", 1), (nil, 0):
            print(String(decoding: try encodeCompanyProfile(loadCompanyProfile(paths: paths)), as: UTF8.self))
        case ("import", 2):
            try importProfile(from: URL(fileURLWithPath: arguments[1]), paths: paths)
        case ("export", 2):
            try exportProfile(to: URL(fileURLWithPath: arguments[1]), paths: paths)
        case ("reset", 1):
            try removeCompanyProfile(paths: paths)
            print("Профиль компании убран — настройки по умолчанию.")
        default:
            throw ProfileCommandError.usage
        }
    }

    private static func importProfile(from file: URL, paths: AppPaths) throws {
        let profile = try parseCompanyProfile(readProfileFile(file))
        print("Профиль «\(profile.name ?? file.deletingPathExtension().lastPathComponent)»:")
        if let jira = profile.jiraServerName { print("  Jira:  \(jira) — подсказка для ссылки на доску") }
        if let mail = profile.mailServerName {
            print("  Почта: \(mail) — на этот сервер будет уходить вход с паролем учётки (NTLM), когда вы подключите почту")
        }
        if let domain = profile.mail.loginDomain { print("  Домен учёток: \(domain)") }
        print("  Не считать письма: \(describe(profile.mail.exclude))")
        guard ask("Импортировать? [y/N] ")?.lowercased() == "y" else { throw ProfileCommandError.declined }
        try saveCompanyProfile(profile, paths: paths)
        print("Готово. Уже подключённые доска и почта не меняются.")
    }

    /** Для коллег из той же компании: адреса и домен — без логина, доски и секретов. */
    private static func exportProfile(to file: URL, paths: AppPaths) throws {
        guard !FileManager.default.fileExists(atPath: file.path) else { throw ProfileCommandError.fileExists(file.path) }
        let profile = profileFromSettings(
            board: try? loadBoardSettings(paths: paths),
            mail: (try? loadMailSettings(paths: paths)) ?? nil,
            base: loadCompanyProfile(paths: paths)
        )
        try encodeCompanyProfile(profile).write(to: file, options: .withoutOverwriting)
        print("Профиль сохранён: \(file.path). В нём нет логина, номера доски и секретов.")
    }

    private static func describe(_ rules: MailFilterRules) -> String {
        let parts = rules.subjectPrefixes.map { "тема «\($0)…»" } + rules.senderNameContains.map { "отправитель «…\($0)…»" }
        return parts.isEmpty ? "все письма считаются" : parts.joined(separator: ", ")
    }
}

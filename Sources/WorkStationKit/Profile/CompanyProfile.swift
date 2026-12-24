import Foundation

private let profileFormat = "workstation.profile"
private let profileVersion = 1
// Профиль — сотни байт; больше — не профиль
private let maxProfileBytes = 64 * 1024
private let maxNameLength = 40
private let maxTextLength = 200
private let maxRuleLength = 64
private let maxRules = 20
private let loginDomainCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
private let maxLoginDomainLength = 64

/** Какие письма не считать: письма трекера задач приходят пачками и счётчик почты делали бы бесполезным. */
public struct MailFilterRules: Codable, Equatable, Sendable {
    /** Тема начинается с этого (без учёта регистра): «[JIRA] PROJ-1 …». */
    public let subjectPrefixes: [String]
    /** Имя отправителя содержит это: «Иван Петров (Jira)». */
    public let senderNameContains: [String]

    public init(subjectPrefixes: [String], senderNameContains: [String]) {
        self.subjectPrefixes = subjectPrefixes
        self.senderNameContains = senderNameContains
    }

    /** Так письма подписывает сама Jira — правило годится для любой компании. */
    public static let jiraNotifications = MailFilterRules(subjectPrefixes: ["[JIRA]"], senderNameContains: ["(Jira)"])
}

/**
 * Профиль компании: значения по умолчанию для настройки, цвет и тексты. Всё, что отличает одну компанию от другой, —
 * здесь, а не в коде. Профиль только подсказывает: уже подключённые серверы он не меняет, и секретов в нём нет.
 */
public struct CompanyProfile: Equatable, Sendable {
    public struct Jira: Equatable, Sendable {
        /** Адрес Jira компании — подсказка при настройке доски. */
        public let baseUrl: URL?
    }

    public struct Mail: Equatable, Sendable {
        /** Сервер Exchange (тот же, что у OWA). */
        public let serverUrl: URL?
        /** Домен учёток Windows: логин «CORP\\ivanov». */
        public let loginDomain: String?
        public let exclude: MailFilterRules
    }

    public struct Texts: Equatable, Sendable {
        /** Где почта доступна: «офисная сеть или VPN». */
        public let networkHint: String
        /** Подсказка в поле пароля. */
        public let passwordHint: String
        /** Заголовок доски на LCD. */
        public let boardTitle: String
    }

    public let name: String?
    public let accentColor: Rgb?
    public let jira: Jira
    public let mail: Mail
    public let texts: Texts

    public init(name: String?, accentColor: Rgb?, jira: Jira, mail: Mail, texts: Texts) {
        self.name = name
        self.accentColor = accentColor
        self.jira = jira
        self.mail = mail
        self.texts = texts
    }

    /** Без профиля: ни одного адреса, цвет Material, письма Jira не считаются. */
    public static let neutral = CompanyProfile(
        name: nil,
        accentColor: nil,
        jira: Jira(baseUrl: nil),
        mail: Mail(serverUrl: nil, loginDomain: nil, exclude: .jiraNotifications),
        texts: Texts(networkHint: "сеть компании или VPN", passwordHint: "пароль от учётной записи компании", boardTitle: "Мои задачи")
    )

    /** Серверы, которым профиль предлагает доверять, — их показываем перед импортом. */
    public var hosts: [String] {
        [jira.baseUrl, mail.serverUrl].compactMap { $0.flatMap(serverName) }
    }

    /** Сервер почты так, как на него уйдёт пароль: хост и, если есть, порт. */
    public var mailServerName: String? { mail.serverUrl.flatMap(serverName) }
    public var jiraServerName: String? { jira.baseUrl.flatMap(serverName) }
}

public enum ProfileError: LocalizedError, Equatable {
    case tooLarge
    case notProfile
    case unsupportedVersion(Int)
    case invalid(field: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .tooLarge: return "Файл слишком большой для профиля компании"
        case .notProfile: return "Это не профиль компании WorkStation"
        case .unsupportedVersion(let version): return "Профиль версии \(version) — нужна новая версия программы"
        case .invalid(let field, let reason): return "Профиль: \(field) — \(reason)"
        }
    }
}

/** JSON профиля как он лежит в файле; всё необязательное — проверяет и достраивает parseCompanyProfile. */
private struct ProfileFile: Codable {
    struct Jira: Codable {
        var baseUrl: String?
    }

    struct Mail: Codable {
        var serverUrl: String?
        var loginDomain: String?
        var exclude: MailFilterRules?
    }

    struct Texts: Codable {
        var networkHint: String?
        var passwordHint: String?
        var boardTitle: String?
    }

    var format: String
    var version: Int
    var name: String?
    var accentColor: String?
    var jira: Jira?
    var mail: Mail?
    var texts: Texts?
}

/** Проверяет профиль из файла: только https-адреса без логинов и параметров, короткие тексты без управляющих символов. */
public func parseCompanyProfile(_ data: Data) throws -> CompanyProfile {
    guard data.count <= maxProfileBytes else { throw ProfileError.tooLarge }
    guard let file = try? JSONDecoder().decode(ProfileFile.self, from: data), file.format == profileFormat else {
        throw ProfileError.notProfile
    }
    guard file.version <= profileVersion else { throw ProfileError.unsupportedVersion(file.version) }
    let neutral = CompanyProfile.neutral
    let rules = try file.mail?.exclude.map(validRules) ?? neutral.mail.exclude
    return CompanyProfile(
        name: try file.name.map { try validText($0, field: "name", maxLength: maxNameLength) },
        accentColor: try file.accentColor.map { color in
            guard let rgb = Rgb(hexString: color) else { throw ProfileError.invalid(field: "accentColor", reason: "нужен цвет вида #F14635") }
            return rgb
        },
        jira: .init(baseUrl: try file.jira?.baseUrl.map { try serverUrl($0, field: "jira.baseUrl") }),
        mail: .init(
            serverUrl: try file.mail?.serverUrl.map { try serverUrl($0, field: "mail.serverUrl") },
            loginDomain: try file.mail?.loginDomain.map(validLoginDomain),
            exclude: rules
        ),
        texts: .init(
            networkHint: try text(file.texts?.networkHint, field: "texts.networkHint", default: neutral.texts.networkHint),
            passwordHint: try text(file.texts?.passwordHint, field: "texts.passwordHint", default: neutral.texts.passwordHint),
            boardTitle: try text(file.texts?.boardTitle, field: "texts.boardTitle", default: neutral.texts.boardTitle)
        )
    )
}

/** Профиль в файл — тот же формат, что читает parseCompanyProfile. Секретов, логина и номера доски в нём нет. */
public func encodeCompanyProfile(_ profile: CompanyProfile) throws -> Data {
    let file = ProfileFile(
        format: profileFormat,
        version: profileVersion,
        name: profile.name,
        accentColor: profile.accentColor?.hexString,
        jira: try profile.jira.baseUrl.map {
            ProfileFile.Jira(baseUrl: try serverUrl($0.absoluteString, field: "jira.baseUrl").absoluteString)
        },
        mail: ProfileFile.Mail(
            serverUrl: try profile.mail.serverUrl.map { try serverUrl($0.absoluteString, field: "mail.serverUrl").absoluteString },
            loginDomain: profile.mail.loginDomain,
            exclude: profile.mail.exclude
        ),
        texts: ProfileFile.Texts(
            networkHint: profile.texts.networkHint,
            passwordHint: profile.texts.passwordHint,
            boardTitle: profile.texts.boardTitle
        )
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(file)
}

/** Адрес сервера: только https, без логина, пароля, параметров и пути — схема, хост и порт. */
private func serverUrl(_ text: String, field: String) throws -> URL {
    guard let components = URLComponents(string: text.trimmingCharacters(in: .whitespaces)),
          components.scheme?.lowercased() == "https", let host = components.host, !host.isEmpty
    else { throw ProfileError.invalid(field: field, reason: "нужен адрес https://…") }
    guard components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else {
        throw ProfileError.invalid(field: field, reason: "в адресе не должно быть логина, пароля и параметров")
    }
    var normalized = URLComponents()
    normalized.scheme = "https"
    normalized.host = host.lowercased()
    normalized.port = components.port
    normalized.path = "/"
    guard let url = normalized.url else { throw ProfileError.invalid(field: field, reason: "нужен адрес https://…") }
    return url
}

private func validLoginDomain(_ domain: String) throws -> String {
    guard !domain.isEmpty, domain.count <= maxLoginDomainLength,
          domain.unicodeScalars.allSatisfy(loginDomainCharacters.contains)
    else { throw ProfileError.invalid(field: "mail.loginDomain", reason: "только латиница, цифры, точка, дефис") }
    return domain
}

private func validRules(_ rules: MailFilterRules) throws -> MailFilterRules {
    guard rules.subjectPrefixes.count <= maxRules, rules.senderNameContains.count <= maxRules else {
        throw ProfileError.invalid(field: "mail.exclude", reason: "не больше \(maxRules) правил")
    }
    return MailFilterRules(
        subjectPrefixes: try rules.subjectPrefixes.map { try validText($0, field: "mail.exclude", maxLength: maxRuleLength) },
        senderNameContains: try rules.senderNameContains.map { try validText($0, field: "mail.exclude", maxLength: maxRuleLength) }
    )
}

private func text(_ value: String?, field: String, default fallback: String) throws -> String {
    try value.map { try validText($0, field: field, maxLength: maxTextLength) } ?? fallback
}

/** Непустой, не длиннее [maxLength], без управляющих символов и смены направления — то, что видно, то и есть. */
private func validText(_ value: String, field: String, maxLength: Int) throws -> String {
    let trimmed = value.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty, trimmed.count <= maxLength else {
        throw ProfileError.invalid(field: field, reason: "от 1 до \(maxLength) символов")
    }
    guard displaySafe(trimmed, maxLength: maxLength) == trimmed else {
        throw ProfileError.invalid(field: field, reason: "служебные символы недопустимы")
    }
    return trimmed
}

private func serverName(_ url: URL) -> String? {
    url.host.map { host in url.port.map { "\(host):\($0)" } ?? host }
}

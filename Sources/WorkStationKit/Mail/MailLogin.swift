import Foundation

/**
 * Запись пароля в связке ключей — для пары «сервер + логин». Пароль домена уходит только серверу, для которого его
 * ввели: сменился адрес в mail.json (руками или чужой программой) — пароля для нового адреса нет, нужен вход заново.
 */
public func mailPasswordAccount(_ settings: MailSettings) -> String {
    let url = settings.ewsUrl
    let port = url.port.map { ":\($0)" } ?? ""
    return "\(url.host?.lowercased() ?? "")\(port)|\(settings.login)"
}

/** До 1.7 пароль лежал под одним логином, без сервера. */
public func legacyMailPasswordAccount(_ settings: MailSettings) -> String {
    settings.login
}

/** До записи mail.json сохраняем прежний пароль. После успешного входа убираем блокировку. */
@discardableResult
public func saveMailLogin(
    _ settings: MailSettings,
    password: String,
    previous: MailSettings?,
    paths: AppPaths,
    passwords: TokenStore = KeychainTokenStore.mailPasswords
) throws -> Bool {
    let cleanedUp = try passwords.save(password, account: mailPasswordAccount(settings)) {
        try saveMailSettings(settings, paths: paths)
    }
    try clearMailSetupNeeded(paths: paths)
    var obsolete = Set([legacyMailPasswordAccount(settings)])
    if let previous {
        obsolete.insert(mailPasswordAccount(previous))
        obsolete.insert(legacyMailPasswordAccount(previous))
    }
    obsolete.remove(mailPasswordAccount(settings))
    var allRemoved = cleanedUp
    for account in obsolete {
        do { try passwords.delete(account: account) } catch { allRemoved = false }
    }
    return allRemoved
}

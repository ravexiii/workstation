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

/**
 * Сохраняет проверенный вход в почту. Сначала пароль ([savePassword]), потом mail.json и снятие флага: агент
 * не должен увидеть новый логин без пароля. Пароль прежнего логина удаляется. Не сохранился пароль — не меняется ничего.
 */
public func saveMailLogin(
    _ settings: MailSettings,
    previous: MailSettings?,
    paths: AppPaths,
    passwords: TokenStore = KeychainTokenStore.mailPasswords,
    savePassword: () throws -> Void
) throws {
    try savePassword()
    try saveMailSettings(settings, paths: paths)
    try clearMailSetupNeeded(paths: paths)
    try? passwords.delete(account: legacyMailPasswordAccount(settings))
    if let previous, mailPasswordAccount(previous) != mailPasswordAccount(settings) {
        try? passwords.delete(account: mailPasswordAccount(previous))
        try? passwords.delete(account: legacyMailPasswordAccount(previous))
    }
}

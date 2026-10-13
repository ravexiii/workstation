import Foundation

// Как и в parseCompanyProfile: профиль — сотни байт
private let maxProfileFileBytes = 64 * 1024

/** Профиль компании, который выбрал человек; нет файла или он испорчен — нейтральный. */
public func loadCompanyProfile(paths: AppPaths) -> CompanyProfile {
    guard let data = readSmallFile(paths.profileFile), let profile = try? parseCompanyProfile(data) else { return .neutral }
    return profile
}

/** Сохраняет проверенный профиль — в том же формате, что и файл для коллег. */
public func saveCompanyProfile(_ profile: CompanyProfile, paths: AppPaths) throws {
    try ensurePrivateDirectory(paths.supportDirectory)
    try writePrivateFile(encodeCompanyProfile(profile), to: paths.profileFile)
}

/** Нейтральный профиль — без файла. */
public func removeCompanyProfile(paths: AppPaths) throws {
    guard FileManager.default.fileExists(atPath: paths.profileFile.path) else { return }
    try FileManager.default.removeItem(at: paths.profileFile)
}

/**
 * Профиль из уже работающих настроек: адрес почты, домен из логина «DOMAIN\\login», адрес Jira. Так коллега из той же
 * компании получит всё, кроме своих логина, доски и секретов.
 */
public func profileFromSettings(board: BoardSettings?, mail: MailSettings?, base: CompanyProfile) -> CompanyProfile {
    let domain = mail.flatMap { settings -> String? in
        guard let separator = settings.login.firstIndex(of: "\\") else { return nil }
        return String(settings.login[..<separator])
    }
    return CompanyProfile(
        name: base.name,
        accentColor: base.accentColor,
        jira: .init(baseUrl: board?.baseUrl ?? base.jira.baseUrl),
        mail: .init(serverUrl: mail?.serverUrl ?? base.mail.serverUrl, loginDomain: domain ?? base.mail.loginDomain, exclude: base.mail.exclude),
        texts: base.texts
    )
}

/** Файл профиля, который выбрал человек: не больше, чем бывает профиль, — огромный файл не читается целиком. */
public func readProfileFile(_ file: URL) throws -> Data {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    guard let data = try handle.read(upToCount: maxProfileFileBytes + 1), data.count <= maxProfileFileBytes else {
        throw ProfileError.tooLarge
    }
    return data
}

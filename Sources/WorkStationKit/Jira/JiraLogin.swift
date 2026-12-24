import Foundation

/**
 * Сохраняет проверенную доску: сначала токен ([token] nil — сохранённый остаётся), потом config.json. Не сохранился
 * токен — не меняется ничего. Доска одна, поэтому токены прежних серверов и учёток удаляются.
 * @return удалены ли прежние токены; нет — доска всё равно сохранена
 */
public func saveJiraLogin(_ settings: BoardSettings, token: String?, paths: AppPaths, tokens: TokenStore = KeychainTokenStore()) throws -> Bool {
    let account = tokenAccount(settings)
    let removedPrevious: Bool
    if let token {
        removedPrevious = try tokens.save(token, account: account) {
            try saveBoardSettings(settings, paths: paths)
        }
    } else {
        removedPrevious = true
        try saveBoardSettings(settings, paths: paths)
    }
    do {
        try tokens.deleteAll(except: account)
        return removedPrevious
    } catch {
        return false
    }
}

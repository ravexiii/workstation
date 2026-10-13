import Foundation
import Security


public enum TokenStoreError: LocalizedError, Equatable {
    case keychain(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .keychain(let status):
            let message = SecCopyErrorMessageString(status, nil).map { $0 as String } ?? "код \(status)"
            return "Связка ключей: \(message)"
        }
    }
}

/** Где лежит секрет: токен Jira ([account] — адрес Jira) или пароль почты ([account] — логин). */
public protocol TokenStore: Sendable {
    func load(account: String) throws -> String?
    func contains(account: String) -> Bool
    func save(_ token: String, account: String) throws
    func delete(account: String) throws
}

/**
 * Токен в связке ключей «Вход», а не в файле рядом с программой. Доступ к записи macOS даёт программе,
 * которая её создала, поэтому сохранять токен должна установленная программа — та, что потом его читает.
 */
public struct KeychainTokenStore: TokenStore {
    /** Пароль почты — отдельной записью: у почты своя учётка, и удаляется он отдельно от токена Jira. */
    public static let mailPasswords = KeychainTokenStore(service: ProductIdentity.current.mailKeychainService, label: "пароль почты")

    private let service: String
    private let label: String

    public init() {
        self.init(service: ProductIdentity.current.jiraKeychainService, label: "токен Jira")
    }

    public init(service: String, label: String) {
        self.service = service
        self.label = label
    }

    public func load(account: String) throws -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw TokenStoreError.keychain(status) }
        return (result as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    /** Без чтения самого токена — macOS не спросит разрешения. */
    public func contains(account: String) -> Bool {
        var query = baseQuery(account)
        query[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    public func save(_ token: String, account: String) throws {
        // Заменяем целиком, а не обновляем: так владельцем записи становится текущая копия программы
        try delete(account: account)
        var query = baseQuery(account)
        query[kSecValueData as String] = Data(token.utf8)
        query[kSecAttrLabel as String] = "\(ProductIdentity.current.displayName): \(label) \(account)"
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw TokenStoreError.keychain(status) }
    }

    public func delete(account: String) throws {
        let status = SecItemDelete(baseQuery(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TokenStoreError.keychain(status) }
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/**
 * Запись токена — по адресу Jira без пути: jira.example.com. В облаке API-токен принадлежит учётке, поэтому там —
 * «адрес|почта»: сменили почту в настройках — нужен токен этой учётки.
 */
public func tokenAccount(_ board: BoardSettings) -> String {
    let host = board.baseUrl.host ?? board.baseUrl.absoluteString
    switch board.deployment {
    case .server: return host
    case .cloud: return "\(host)|\(board.email ?? "")"
    }
}

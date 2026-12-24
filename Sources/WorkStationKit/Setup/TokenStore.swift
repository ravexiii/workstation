import Foundation
import Security

public enum TokenStoreError: LocalizedError, Equatable {
    case keychain(OSStatus)
    case rollbackFailed

    public var errorDescription: String? {
        switch self {
        case .rollbackFailed:
            return "Не удалось отменить изменение в связке ключей. Проверьте сохранённую учётку перед повторным входом."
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
    /** false — запись уже сохранена, но прежний секрет не удалось удалить. */
    @discardableResult
    func save(_ token: String, account: String, committing: () throws -> Void) throws -> Bool
    func delete(account: String) throws
    /** Под какими [account] есть секреты — без чтения самих секретов. */
    func accounts() throws -> [String]
}

extension TokenStore {
    public func save(_ token: String, account: String) throws {
        try save(token, account: account, committing: {})
    }

    /** Удаляет всё, кроме [kept]. Отказ на одной записи не мешает остальным; первая ошибка — в конце. */
    public func deleteAll(except kept: String? = nil) throws {
        var failure: Error?
        for account in try accounts() where account != kept {
            do {
                try delete(account: account)
            } catch {
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
    }
}

/**
 * Токен в связке ключей «Вход», а не в файле рядом с программой. Доступ к записи macOS даёт программе,
 * которая её создала, поэтому сохранять токен должна установленная программа — та, что потом его читает.
 */
public struct KeychainTokenStore: TokenStore {
    /** Пароль почты — отдельной записью: у почты своя учётка, и удаляется он отдельно от токена Jira. */
    public static let mailPasswords = KeychainTokenStore(service: ProductIdentity.current.mailKeychainService, label: "пароль почты")

    // Имя рабочего ключа начинается с хоста. Отдельное пространство для прежних записей.
    private static let backupPrefix = "|previous|"
    private let items: KeychainItems

    public init() {
        self.init(service: ProductIdentity.current.jiraKeychainService, label: "токен Jira")
    }

    public init(service: String, label: String) {
        self.init(items: SystemKeychainItems(service: service, label: label))
    }

    init(items: KeychainItems) {
        self.items = items
    }

    public func load(account: String) throws -> String? {
        // Процесс мог завершиться между перемещением прежней записи и созданием новой.
        try items.load(account: account) ?? items.load(account: Self.backupPrefix + account)
    }

    public func contains(account: String) -> Bool {
        (try? items.contains(account: account) || items.contains(account: Self.backupPrefix + account)) == true
    }

    /** Новая запись принадлежит текущей сборке. Старую сохраняем вместе с её правами до записи настроек. */
    @discardableResult
    public func save(_ token: String, account: String, committing: () throws -> Void) throws -> Bool {
        let previous = Self.backupPrefix + account
        let hasCurrent = try items.contains(account: account)
        let hasBackup = try items.contains(account: previous)
        if hasCurrent {
            // После прерванной очистки активна основная запись.
            if hasBackup { try items.delete(account: previous) }
            try items.move(from: account, to: previous)
        }
        var inserted = false
        do {
            try items.insert(token, account: account)
            inserted = true
            try committing()
        } catch {
            do {
                if inserted { try items.delete(account: account) }
                if hasCurrent || hasBackup { try items.move(from: previous, to: account) }
            } catch {
                // load() найдёт резервную запись, даже если вернуть имя не позволила связка ключей.
                throw TokenStoreError.rollbackFailed
            }
            throw error
        }
        if hasCurrent || hasBackup {
            do { try items.delete(account: previous) } catch { return false }
        }
        return true
    }

    public func delete(account: String) throws {
        try items.delete(account: Self.backupPrefix + account)
        try items.delete(account: account)
    }

    public func accounts() throws -> [String] {
        let prefix = Self.backupPrefix
        return Array(Set(try items.accounts().map { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : $0 }))
    }
}

/** Операции с отдельными записями. В тестах их выполняет хранилище в памяти. */
protocol KeychainItems: Sendable {
    func load(account: String) throws -> String?
    func contains(account: String) throws -> Bool
    func insert(_ token: String, account: String) throws
    func move(from: String, to: String) throws
    func delete(account: String) throws
    func accounts() throws -> [String]
}

private struct SystemKeychainItems: KeychainItems {
    let service: String
    let label: String

    func load(account: String) throws -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw TokenStoreError.keychain(status) }
        return (result as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    /** Отказ в доступе нельзя принимать за отсутствие записи. */
    func contains(account: String) throws -> Bool {
        var query = baseQuery(account)
        query[kSecReturnAttributes as String] = true
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        try check(status)
        return true
    }

    func insert(_ token: String, account: String) throws {
        var query = baseQuery(account)
        query[kSecValueData as String] = Data(token.utf8)
        query[kSecAttrLabel as String] = "\(ProductIdentity.current.displayName): \(label) \(account)"
        try check(SecItemAdd(query as CFDictionary, nil))
    }

    func move(from: String, to: String) throws {
        try check(SecItemUpdate(baseQuery(from) as CFDictionary, [kSecAttrAccount as String: to] as CFDictionary))
    }

    /** SecItemDelete не удаляет запись, которую создала другая сборка, — например, до обновления. */
    func delete(account: String) throws {
        var query = baseQuery(account)
        query[kSecReturnRef as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return }
        try check(status)
        guard let result, CFGetTypeID(result) == SecKeychainItemGetTypeID() else { throw TokenStoreError.keychain(errSecInvalidItemRef) }
        try check(SecKeychainItemDelete(result as! SecKeychainItem))
    }

    func accounts() throws -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try check(status)
        guard let rows = result as? [[String: Any]] else { throw TokenStoreError.keychain(errSecDecode) }
        return try rows.map { row in
            guard let account = row[kSecAttrAccount as String] as? String else { throw TokenStoreError.keychain(errSecDecode) }
            return account
        }
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw TokenStoreError.keychain(status) }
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
    // Для обычного HTTPS сохраняем прежний ключ. Отдельный порт — отдельный сервис.
    let server = board.serverName
    switch board.deployment {
    case .server: return server
    case .cloud: return "\(server)|\(board.email ?? "")"
    }
}

/** До 2.3.3 порт в имя записи не входил. */
public func legacyTokenAccount(_ board: BoardSettings) -> String {
    let host = board.baseUrl.host ?? board.baseUrl.absoluteString
    switch board.deployment {
    case .server: return host
    case .cloud: return "\(host)|\(board.email ?? "")"
    }
}

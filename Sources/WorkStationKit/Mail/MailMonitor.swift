import Foundation
import Security

// Превью Exchange — до 256 символов; запас, но не килобайты
private let maxPreviewLength = 1000

// Короткий сбой сети (сменился Wi-Fi, переподключился VPN) — не повод прятать счётчик; через 10 минут он уже недостоверен
private let countStaleAfter: TimeInterval = 10 * 60
// «Запретить» или закрытое окно, когда macOS спросила доступ к паролю, — спрашивать каждую минуту незачем.
// Остальные ошибки связки ключей (например, она заблокирована после сна) проходят сами — их просто повторяем
private let keychainRefusals: Set<OSStatus> = [errSecAuthFailed, errSecUserCanceled]
// Пароль ушёл, а почта не ответила: один раз — бывает (оборвалась сеть), два раза подряд — уже похоже на неверный пароль
private let maxUnconfirmedLogins = 2
// После сбоя потока событий переподключаемся не сразу: от минуты до пяти. Счётчик тем временем опрашивается как раньше
private let listenRetryMin: TimeInterval = 60
private let listenRetryMax: TimeInterval = 5 * 60
// Поток, закрывшийся быстрее, — не штатное закрытие через 30 минут, а сбой
private let minHealthyStream: TimeInterval = 60
// Часы Mac и почтового сервера могут расходиться: если непрочитанных при запуске не было, точка отсчёта —
// с запасом в прошлое, чтобы первое же письмо не потерялось
private let clockSkewTolerance: TimeInterval = 5 * 60

/** Что показывает значок почты в углу LCD. */
public enum MailStatus: Equatable, Sendable {
    /** Непрочитанные письма без Jira. */
    case unread(Int)
    /** Пароль не подошёл или его нет — нужен вход в окне. */
    case loginRequired
    case unavailable
}

/**
 * Проверяет почту и держит поток событий «Входящих», чтобы новое письмо было видно сразу. Пароль, который почта
 * отклонила, больше не пробует — ни в этом процессе, ни после перезапуска: каждая неудачная попытка идёт в счёт
 * блокировки доменной учётки. Связку ключей, которая отказала в доступе, тоже не дёргает — иначе macOS спрашивала бы
 * каждую минуту. Снова пробует после вход в окне.
 */
public actor MailMonitor {
    private let paths: AppPaths
    private let passwords: TokenStore
    private let service: MailService
    private let now: @Sendable () -> Date
    private let log: @Sendable (String) -> Void
    private var activeConfig: (settings: MailSettings, version: Date?)?
    private var lastCount: (settings: MailSettings, value: Int, loadedAt: Date)?
    private var lastError: String?
    private var lastListenError: String?
    /** Неподтверждённые входы подряд — у каждого входа (версии mail.json) свой счёт. */
    private var unconfirmedLogins: (configVersion: Date?, count: Int)?
    /**
     * Версия mail.json, на которой пароль не подошёл, — флаг-файл в памяти: если файл не записался, этот процесс
     * всё равно не повторит попытку. nil — не отклонён; .some(nil) — отклонён, а версия не прочиталась.
     */
    private var rejectedConfigVersion: Date??
    /** Самое позднее письмо из виденных: новое — то, что пришло позже него. */
    private var newestSeen: (settings: MailSettings, receivedAt: Date)?
    private var newMail: NewMail?
    // Уведомление одноразовое, а в превью остаётся последнее непрочитанное письмо.
    private var inbox: (settings: MailSettings, id: String, message: NewMail)?

    public var inboxPreview: NewMail? {
        guard let inbox, let activeConfig,
              case .unread(let count) = lastCountOrUnavailable(inbox.settings), count > 0,
              canUse(inbox.settings, configVersion: activeConfig.version) else { return nil }
        return inbox.message
    }

    private var hasChange = false
    private var listener: (task: Task<Void, Never>, configVersion: Date?)?
    /** Пароль в памяти, пока mail.json тот же: иначе после обновления macOS спрашивала бы доступ каждую минуту. */
    private var cachedPassword: (configVersion: Date, account: String, password: String)?

    public init(
        paths: AppPaths,
        passwords: TokenStore = KeychainTokenStore.mailPasswords,
        session: URLSession = .mail,
        now: @escaping @Sendable () -> Date = { Date() },
        log: @escaping @Sendable (String) -> Void
    ) {
        self.init(paths: paths, passwords: passwords, service: EwsMailService(session: session), now: now, log: log)
    }

    init(
        paths: AppPaths,
        passwords: TokenStore,
        service: MailService,
        now: @escaping @Sendable () -> Date = { Date() },
        log: @escaping @Sendable (String) -> Void
    ) {
        self.paths = paths
        self.passwords = passwords
        self.service = service
        self.now = now
        self.log = log
    }

    /** nil — почта не подключена, значка на LCD нет. */
    public func refresh() async -> MailStatus? {
        let configVersion = mailConfigVersion()
        let settings: MailSettings?
        do {
            settings = try loadMailSettings(paths: paths)
        } catch {
            resetMailbox()
            report("не удалось загрузить настройки почты")
            return .unavailable
        }
        guard let settings else {
            resetMailbox()
            return nil
        }
        // Сначала закрываем старую подписку, даже если для нового ящика ещё нет пароля.
        if activeConfig?.settings != settings || activeConfig?.version != configVersion {
            resetMailbox()
            activeConfig = (settings, configVersion)
        }
        guard !isMailSetupNeeded(paths: paths), !isBlocked(configVersion) else {
            resetMailbox()
            return .loginRequired
        }

        let password: String?
        do {
            password = try loadPassword(settings, configVersion: configVersion)
        } catch TokenStoreError.keychain(let status) where keychainRefusals.contains(status) {
            block(configVersion, reason: "\(TokenStoreError.keychain(status).localizedDescription). Больше не спрашиваю — войдите в почту заново в окне")
            return .loginRequired
        } catch {
            report(error.localizedDescription)
            return lastCountOrUnavailable(settings)
        }
        guard let password else {
            report("нет пароля в связке ключей — войдите в почту в окне")
            return .loginRequired
        }
        return await check(settings, password: password, configVersion: configVersion)
    }

    /** Почта сообщила об изменении во «Входящих» после прошлого вызова — пора перечитать. */
    public func takeChange() -> Bool {
        defer { hasChange = false }
        return hasChange
    }

    /** «Обновить сейчас» или новый вход из меню: цикл в RunCommand перечитает почту за пару секунд. */
    public func requestRefresh() {
        hasChange = true
    }

    /** Новое письмо после прошлого вызова — для всплывашки; каждое отдаётся один раз. */
    public func takeNewMail() -> NewMail? {
        defer { newMail = nil }
        guard let newMail, newMail == inboxPreview else { return nil }
        return newMail
    }

    private func resetMailbox() {
        stopListening()
        activeConfig = nil
        cachedPassword = nil
        lastCount = nil
        newestSeen = nil
        inbox = nil
        newMail = nil
        hasChange = false
    }

    // Пока шёл запрос, настройки могли поменяться даже без очередного refresh().
    private func isCurrent(_ settings: MailSettings, configVersion: Date?) -> Bool {
        activeConfig?.settings == settings && activeConfig?.version == configVersion &&
            mailConfigVersion() == configVersion && (try? loadMailSettings(paths: paths)) == settings
    }

    private func canUse(_ settings: MailSettings, configVersion: Date?) -> Bool {
        !Task.isCancelled && !isBlocked(configVersion) && !isMailSetupNeeded(paths: paths) &&
            isCurrent(settings, configVersion: configVersion)
    }

    private func check(_ settings: MailSettings, password: String, configVersion: Date?) async -> MailStatus {
        do {
            // Правила — из профиля компании: импорт нового профиля действует с ближайшего опроса, mail.json не трогается
            let rules = loadCompanyProfile(paths: paths).mail.exclude
            let summary = try await service.inboxSummary(settings, password: password, excluding: rules)
            // Пока шёл запрос, поток событий наткнулся на отказ — с этим паролем больше ничего не делаем
            guard canUse(settings, configVersion: configVersion) else { return isBlocked(configVersion) ? .loginRequired : .unavailable }
            lastCount = (settings, summary.unreadCount, now())
            lastError = nil
            unconfirmedLogins = nil
            await noteNewest(summary.newest, settings: settings, password: password, configVersion: configVersion)
            guard canUse(settings, configVersion: configVersion) else { return isBlocked(configVersion) ? .loginRequired : .unavailable }
            startListening(settings, password: password, configVersion: configVersion)
            return .unread(summary.unreadCount)
        } catch let error as MailError where error.isLoginFailure {
            guard isCurrent(settings, configVersion: configVersion) else { return .unavailable }
            if error == .loginRejected { lastCount = nil }
            let isBlocked = handleLoginFailure(error, configVersion: configVersion)
            return isBlocked || error == .loginRejected ? .loginRequired : lastCountOrUnavailable(settings)
        } catch {
            guard isCurrent(settings, configVersion: configVersion) else { return .unavailable }
            report(error.localizedDescription)
            return lastCountOrUnavailable(settings)
        }
    }

    /** Первое письмо после запуска (или смены почты) — точка отсчёта; новое — то, что пришло позже всех виденных. */
    private func noteNewest(_ item: InboxItem?, settings: MailSettings, password: String, configVersion: Date?) async {
        // При первом опросе и после прочтения самого свежего письма заголовок уже
        // есть в FindItem. Дополнительный запрос за текстом делаем только для новых.
        if let item {
            if inbox?.id != item.id || inbox?.settings != settings {
                inbox = (settings, item.id, message(item, settings: settings, preview: nil))
            }
        } else {
            inbox = nil
        }
        guard let seen = newestSeen, seen.settings == settings else {
            newestSeen = (settings, item?.receivedAt ?? now().addingTimeInterval(-clockSkewTolerance))
            return
        }
        guard let item, item.receivedAt > seen.receivedAt else { return }
        newestSeen = (settings, item.receivedAt)
        let preview = await loadPreview(item, settings: settings, password: password, configVersion: configVersion)
        guard canUse(settings, configVersion: configVersion), inbox?.id == item.id else { return }
        let notification = message(item, settings: settings, preview: preview)
        inbox = (settings, item.id, notification)
        newMail = notification
    }

    private func message(_ item: InboxItem, settings: MailSettings, preview: String?) -> NewMail {
        NewMail(
            sender: displaySafe(item.sender),
            subject: displaySafe(item.subject),
            receivedAt: item.receivedAt,
            preview: preview.map { displaySafe($0, maxLength: maxPreviewLength) },
            link: item.supportsOwaItemId ? settings.messageLink(itemId: item.id) : nil
        )
    }

    private func loadPreview(_ item: InboxItem, settings: MailSettings, password: String, configVersion: Date?) async -> String? {
        guard !isBlocked(configVersion) else { return nil }
        do {
            return try await service.preview(itemId: item.id, settings, password: password)
        } catch let error as MailError where error.isLoginFailure {
            guard isCurrent(settings, configVersion: configVersion) else { return nil }
            handleLoginFailure(error, configVersion: configVersion)
        } catch {
            report("текст письма: \(error.localizedDescription)")
        }
        return nil
    }

    // MARK: - Поток событий

    private func startListening(_ settings: MailSettings, password: String, configVersion: Date?) {
        if let listener, listener.configVersion == configVersion { return }
        listener?.task.cancel()
        let task = Task { await self.listen(settings, password: password, configVersion: configVersion) }
        listener = (task, configVersion)
    }

    private func stopListening() {
        listener?.task.cancel()
        listener = nil
    }

    /** Подписка и поток событий: на каждое событие — отметка, и цикл в RunCommand сразу перечитывает почту. */
    private func listen(_ settings: MailSettings, password: String, configVersion: Date?) async {
        var subscriptionId: String?
        var retryDelay = listenRetryMin
        // mail-setup сменил пароль — этот поток со старым больше не нужен, refresh запустит новый
        while canUse(settings, configVersion: configVersion) {
            let startedAt = now()
            do {
                let id: String
                if let subscriptionId {
                    id = subscriptionId
                } else {
                    id = try await service.subscribe(settings, password: password)
                    guard canUse(settings, configVersion: configVersion) else { return }
                }
                subscriptionId = id
                try await service.streamChanges(subscriptionId: id, settings, password: password) { [weak self] in
                    await self?.noteChange(settings, configVersion: configVersion)
                }
                lastListenError = nil
                if now().timeIntervalSince(startedAt) >= minHealthyStream {
                    retryDelay = listenRetryMin
                    continue
                }
            } catch MailError.subscriptionExpired {
                subscriptionId = nil
            } catch where !canUse(settings, configVersion: configVersion) {
                // Поток остановила сама программа — ошибка оборванного запроса ничего не значит
                return
            } catch let error as MailError where error.isLoginFailure {
                guard !handleLoginFailure(error, configVersion: configVersion) else { return }
            } catch {
                reportListen(error.localizedDescription)
            }
            try? await Task.sleep(for: .seconds(retryDelay))
            retryDelay = min(retryDelay * 2, listenRetryMax)
        }
    }

    private func noteChange(_ settings: MailSettings, configVersion: Date?) {
        guard canUse(settings, configVersion: configVersion) else { return }
        hasChange = true
    }

    // MARK: - Защита учётки

    private func isBlocked(_ configVersion: Date?) -> Bool {
        rejectedConfigVersion == .some(configVersion)
    }

    /** Отказ или неподтверждённый вход. @return заблокирована ли теперь почта до mail-setup */
    @discardableResult
    private func handleLoginFailure(_ error: MailError, configVersion: Date?) -> Bool {
        switch error {
        case .loginRejected:
            // Пока шёл запрос, mail-setup сохранил новый пароль: отклонён старый, а новый блокировать нельзя
            guard mailConfigVersion() == configVersion else { return false }
            block(configVersion, reason: "\(error.localizedDescription). Больше не пробую, чтобы не заблокировать учётку, — войдите заново в окне")
            return true
        case .loginUnconfirmed(let message):
            // Как и с отказом: пароль сменили, пока шёл запрос, — к новому эта попытка отношения не имеет
            guard mailConfigVersion() == configVersion else { return false }
            let previous = unconfirmedLogins?.configVersion == configVersion ? unconfirmedLogins?.count ?? 0 : 0
            unconfirmedLogins = (configVersion, previous + 1)
            guard previous + 1 >= maxUnconfirmedLogins else {
                report(error.localizedDescription)
                return false
            }
            block(configVersion, reason: "почта второй раз подряд не ответила после пароля (\(message)). На всякий случай больше не пробую — войдите заново в окне")
            return true
        default:
            return false
        }
    }

    /** Сначала в памяти, потом в файле: не запишется файл — этот процесс всё равно больше не попробует. */
    private func block(_ configVersion: Date?, reason: String) {
        rejectedConfigVersion = .some(configVersion)
        unconfirmedLogins = nil
        resetMailbox()
        // Бывает раз на mail-setup — в лог всегда, даже если текст тот же, что в прошлый раз
        lastError = reason
        log("Почта: \(reason)")
        do {
            try markMailSetupNeeded(paths: paths)
        } catch {
            log("Почта: не сохранился \(paths.mailSetupNeededFile.lastPathComponent) (\(error.localizedDescription)) — после перезапуска WorkStation попробует пароль ещё раз")
        }
    }

    // MARK: - Прочее

    /** Короткий сбой сети — показываем последнее число, пока оно не устарело. */
    private func lastCountOrUnavailable(_ settings: MailSettings) -> MailStatus {
        guard let lastCount, lastCount.settings == settings, now().timeIntervalSince(lastCount.loadedAt) < countStaleAfter else {
            return .unavailable
        }
        return .unread(lastCount.value)
    }

    /** mail-setup всегда переписывает mail.json — по времени изменения видно, что пароль ввели заново. */
    private func loadPassword(_ settings: MailSettings, configVersion: Date?) throws -> String? {
        let account = mailPasswordAccount(settings)
        if let cached = cachedPassword, cached.configVersion == configVersion, cached.account == account {
            return cached.password
        }
        cachedPassword = nil
        // Запись до 1.7 (только логин) агент не берёт: она не знает сервера, и подменённый адрес в mail.json получил бы
        // пароль. Её переносит setup, который запускает человек, — или вход в окне
        guard let password = try passwords.load(account: account) else { return nil }
        if let configVersion { cachedPassword = (configVersion, account, password) }
        return password
    }

    private func mailConfigVersion() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: paths.mailConfigFile.path))?[.modificationDate] as? Date
    }

    /** Пока сеть лежит, ошибка повторяется каждую минуту — пишем только смену. */
    private func report(_ message: String) {
        if message != lastError { log("Почта: \(message)") }
        lastError = message
    }

    /** У потока событий свои ошибки — иначе они чередовались бы с ошибками опроса и попадали в лог каждый раз. */
    private func reportListen(_ message: String) {
        if message != lastListenError { log("Почта, события: \(message)") }
        lastListenError = message
    }
}

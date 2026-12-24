import AppKit
import WorkStationKit

/** Итог последнего действия — плашка внизу окна. */
struct ActionResult: Equatable {
    let text: String
    let isError: Bool
}

/** Разделы окна — пункты боковой навигации. */
enum AppSection: String, CaseIterable, Identifiable {
    case overview
    case board
    case mail
    case claude
    case lcd
    case settings

    var id: String { rawValue }
}

/**
 * Состояние для меню и окна и всё, что они умеют. Вход в почту — одна попытка на нажатие: пароль, который почта
 * не приняла, не сохраняется и сам не повторяется. Секреты сохраняются только после успешной проверки.
 */
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var status = AgentStatus()
    @Published private(set) var lcd = LcdConnection.searching
    @Published private(set) var taskBoard: TaskBoard?
    @Published private(set) var claude: ClaudeStatus?
    @Published private(set) var lastNewMail: NewMail?
    @Published private(set) var inboxPreview: NewMail?
    /** Страницы, которые сейчас на LCD (или были бы на нём) — превью в окне. */
    @Published private(set) var lcdPages: [NSImage] = []
    @Published private(set) var boardSettings: BoardSettings?
    @Published private(set) var mailLogin: String?
    /** Сервер почты для поля в окне: подключённый или из профиля компании. */
    @Published private(set) var mailServer: String?
    @Published private(set) var profile = CompanyProfile.neutral
    @Published private(set) var isClaudeConnected = false
    @Published private(set) var isCodexConnected = false
    @Published private(set) var islandSettings = IslandSettings.standard
    /** У выреза чужой остров — наш уступает ему место; видно в настройках острова. */
    @Published private(set) var isNotchTaken = false
    @Published private(set) var isBusy = false
    @Published var result: ActionResult?
    /** Профиль, который ждёт подтверждения: импорт покажет его серверы перед сохранением. */
    @Published var pendingProfile: CompanyProfile?
    @Published var section = AppSection.overview

    /** Меню перерисовывает значок, когда нужен вход. */
    var onStatusChange: (() -> Void)?

    private let paths: AppPaths
    private let mail: MailMonitor
    private let board: BoardControl
    let screen: LcdScreen
    private let store: LcdContentStore
    private var lcdPagesVersion = -1

    init(paths: AppPaths, mail: MailMonitor, board: BoardControl, store: LcdContentStore) {
        self.paths = paths
        self.mail = mail
        self.board = board
        self.store = store
        screen = LcdScreen(store: store)
        reloadSettings()
    }

    var isMailConnected: Bool { mailLogin != nil }
    var isBoardConfigured: Bool { boardSettings != nil }
    var theme: MaterialTheme { MaterialTheme(seed: profile.accentColor ?? defaultSeedColor) }

    // MARK: - Что прислали циклы агента

    func show(board state: BoardState) {
        status.board = state
        onStatusChange?()
    }

    func show(taskBoard newBoard: TaskBoard) {
        if newBoard != taskBoard { taskBoard = newBoard }
    }

    func show(mail mailStatus: MailStatus?, inbox: NewMail? = nil) {
        reloadSettings()
        status.mail = mailStatus.map(MailState.status) ?? .notConnected
        if case .unread(let count) = mailStatus, count > 0 {
            inboxPreview = inbox
        } else {
            inboxPreview = nil
        }
        if let lastNewMail, lastNewMail != inboxPreview {
            self.lastNewMail = nil
            store.clearOverlay()
        }
        onStatusChange?()
    }

    func show(newMail: NewMail) {
        lastNewMail = newMail
        inboxPreview = newMail
    }

    func show(claude newStatus: ClaudeStatus) {
        if newStatus != claude { claude = newStatus }
    }

    func show(isNotchTaken taken: Bool) {
        if taken != isNotchTaken { isNotchTaken = taken }
    }

    /** Раз в секунду: LCD, флаг скрытой доски и превью страниц — без сети, перерисовка только при изменении. */
    func updateLocalState() {
        let connection = store.connection
        if connection != lcd { lcd = connection }
        let isHidden = isBoardHidden(paths: paths)
        if isHidden != status.isBoardHidden { status.isBoardHidden = isHidden }
        let preview = store.pagesForPreview()
        if preview.version != lcdPagesVersion {
            lcdPagesVersion = preview.version
            lcdPages = preview.pages.compactMap(NSImage.init(data:))
        }
    }

    func reloadSettings() {
        let settings = try? loadBoardSettings(paths: paths)
        if settings != boardSettings { boardSettings = settings }
        let mailSettings = currentMailSettings()
        let login = mailSettings?.login
        let loaded = loadCompanyProfile(paths: paths)
        if loaded != profile { profile = loaded }
        let server = (mailSettings?.serverUrl ?? loaded.mail.serverUrl)?.absoluteString
        if login != mailLogin || server != mailServer {
            lastNewMail = nil
            inboxPreview = nil
            store.clearOverlay()
            status.mail = login == nil ? .notConnected : .loading
            mailLogin = login
            mailServer = server
        }
        let connected = isClaudeIntegrationConnected(paths: paths)
        if connected != isClaudeConnected { isClaudeConnected = connected }
        let codexConnected = isCodexIntegrationConnected(paths: paths)
        if codexConnected != isCodexConnected { isCodexConnected = codexConnected }
        let island = loadIslandSettings(paths: paths)
        if island != islandSettings { islandSettings = island }
    }

    // MARK: - Доска

    func canReuseToken(for settings: BoardSettings) -> Bool {
        guard let active = board.config?.board else { return false }
        return tokenAccount(active) == tokenAccount(settings)
    }

    /**
     * Доска из ссылки и токен: сначала проверка — доска должна открыться, — и только потом сохранение.
     * Пустой токен — оставить сохранённый для этой же Jira. @return сохранено ли — тогда поле токена можно очистить
     */
    func saveBoard(url: String, deployment: JiraDeployment?, email: String, token: String) async -> Bool {
        guard !isBusy else { return false }
        let settings: BoardSettings
        do {
            let parsed = try parseBoardUrl(url)
            let chosen = deployment.map(parsed.with(deployment:)) ?? parsed
            settings = chosen.deployment == .cloud ? chosen.with(email: nonBlankText(email)) : chosen
        } catch {
            result = ActionResult(text: error.localizedDescription, isError: true)
            return false
        }
        if settings.deployment == .cloud, settings.email?.contains("@") != true {
            result = ActionResult(text: "Для Jira Cloud нужна почта учётки Atlassian", isError: true)
            return false
        }
        let entered = nonBlankText(token)
        // Пустое поле относится только к подключённому серверу, порту и учётке.
        let current = canReuseToken(for: settings) ? board.config?.token : nil
        guard let token = entered ?? current else {
            result = ActionResult(text: "Введите токен для \(settings.serverName).", isError: true)
            return false
        }
        isBusy = true
        defer { isBusy = false }
        result = ActionResult(text: "Открываю доску…", isError: false)
        do {
            let config = JiraConfig(board: settings, token: token)
            let loaded = try await makeTaskSource(config).loadBoard()
            let cleanedUp = try saveJiraLogin(settings, token: entered, paths: paths)
            board.use(config)
            let updatedAt = Date()
            show(taskBoard: loaded)
            show(board: .shown(taskCount: loaded.taskCount, updatedAt: updatedAt))
            reloadSettings()
            _ = try? await screen.show(board: loaded, updatedAt: updatedAt)
            log("Jira: доска подключена")
            if cleanedUp {
                result = ActionResult(text: "Доска открылась: задач \(loaded.taskCount).", isError: false)
            } else {
                log("Jira: прежние токены не удалились из связки ключей")
                result = ActionResult(text: "Доска подключена. Не удалось удалить прежние токены из связки ключей.", isError: true)
            }
            return true
        } catch {
            result = ActionResult(text: "Не сохранено: \(error.localizedDescription)", isError: true)
            return false
        }
    }

    func setBoardShown(_ isShown: Bool) {
        guard isShown == isBoardHidden(paths: paths) else { return }
        do {
            try toggleBoardHidden(paths: paths)
            updateLocalState()
        } catch {
            result = ActionResult(text: error.localizedDescription, isError: true)
        }
    }

    func refreshNow() {
        board.requestRefresh()
        Task { await mail.requestRefresh() }
        result = ActionResult(text: "Обновляю доску и почту…", isError: false)
    }

    func openTask(_ key: String) {
        guard let settings = boardSettings, board.config?.board == settings,
              let url = settings.taskUrl(for: key) else { return }
        NSWorkspace.shared.open(url)
    }

    func openBoardInBrowser() {
        guard let settings = boardSettings,
              var components = URLComponents(url: settings.baseUrl.appendingPathComponent("secure/RapidBoard.jspa"), resolvingAgainstBaseURL: false)
        else { return }
        components.queryItems = [URLQueryItem(name: "rapidView", value: String(settings.boardId))]
            + settings.quickFilterIds.map { URLQueryItem(name: "quickFilter", value: String($0)) }
        components.url.map { _ = NSWorkspace.shared.open($0) }
    }

    // MARK: - Почта

    /** @return вошли ли — тогда поле пароля можно очистить */
    func logInToMail(server: String, login: String, password: String) async -> Bool {
        guard !isBusy, !password.isEmpty else { return false }
        let previous = currentMailSettings()
        let settings: MailSettings
        do {
            let fullLogin = mailLoginWithDomain(try parseMailLogin(login), defaultDomain: profile.mail.loginDomain)
            settings = MailSettings(serverUrl: try parseMailUrl(server), login: fullLogin)
        } catch {
            result = ActionResult(text: error.localizedDescription, isError: true)
            return false
        }
        isBusy = true
        defer { isBusy = false }
        result = ActionResult(text: "Проверяю вход в почту…", isError: false)
        do {
            let count = try await MailClient(settings: settings, password: password).unreadCount(excluding: profile.mail.exclude)
            let cleanedUp = try saveMailLogin(settings, password: password, previous: previous, paths: paths)
            await mail.requestRefresh()
            log("Почта: вход выполнен")
            reloadSettings()
            result = cleanedUp
                ? ActionResult(text: "Почта подключена: непрочитанных \(count).", isError: false)
                : ActionResult(text: "Почта подключена. Не удалось удалить прежний пароль из связки ключей.", isError: true)
            return true
        } catch MailError.loginRejected {
            result = ActionResult(
                text: "Почта не приняла логин или пароль. Проверьте раскладку и Caps Lock: несколько неверных паролей подряд — и домен заблокирует учётку.",
                isError: true
            )
        } catch {
            result = ActionResult(text: error.localizedDescription, isError: true)
        }
        return false
    }

    func disconnectMail() {
        guard !isBusy else { return }
        do {
            if let settings = currentMailSettings() {
                try KeychainTokenStore.mailPasswords.delete(account: mailPasswordAccount(settings))
                try? KeychainTokenStore.mailPasswords.delete(account: legacyMailPasswordAccount(settings))
            }
            try removeMailSettings(paths: paths)
            Task { await mail.requestRefresh() }
            reloadSettings()
            result = ActionResult(text: "Почта отключена, пароль удалён из связки ключей.", isError: false)
        } catch {
            result = ActionResult(text: "Не получилось отключить почту: \(error.localizedDescription)", isError: true)
        }
    }

    func openMailInBrowser() {
        guard let server = currentMailSettings()?.serverUrl ?? profile.mail.serverUrl else { return }
        NSWorkspace.shared.open(server.appendingPathComponent("owa/"))
    }

    func openMessage(_ link: MailMessageLink) {
        guard inboxPreview?.link == link, let settings = currentMailSettings(),
              !isMailSetupNeeded(paths: paths), let url = link.url(for: settings) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Профиль компании

    /** Читает и проверяет файл; сохранится он только после подтверждения — confirmProfileImport. */
    func chooseProfile(_ file: URL) {
        do {
            pendingProfile = try parseCompanyProfile(readProfileFile(file))
        } catch {
            result = ActionResult(text: error.localizedDescription, isError: true)
        }
    }

    func confirmProfileImport() {
        guard let profile = pendingProfile else { return }
        pendingProfile = nil
        do {
            try saveCompanyProfile(profile, paths: paths)
            reloadSettings()
            refreshNow()
            log("Профиль компании импортирован")
            result = ActionResult(text: "Профиль «\(profile.name ?? "компании")» подключён. Уже подключённые доска и почта не изменились.", isError: false)
        } catch {
            result = ActionResult(text: error.localizedDescription, isError: true)
        }
    }

    /** Профиль для коллег: адреса и домен из ваших настроек — без логина, доски и секретов. */
    func exportProfile(to file: URL) {
        let exported = profileFromSettings(board: boardSettings, mail: currentMailSettings(), base: profile)
        do {
            try encodeCompanyProfile(exported).write(to: file, options: .atomic)
            result = ActionResult(text: "Профиль сохранён: \(file.lastPathComponent). Логина и секретов в нём нет.", isError: false)
        } catch {
            result = ActionResult(text: error.localizedDescription, isError: true)
        }
    }

    func resetProfile() {
        do {
            try removeCompanyProfile(paths: paths)
            reloadSettings()
            result = ActionResult(text: "Профиль компании убран — настройки по умолчанию.", isError: false)
        } catch {
            result = ActionResult(text: error.localizedDescription, isError: true)
        }
    }

    // MARK: - Claude Code

    /** Claude Code в терминале (~/.claude) или Claude в Xcode. */
    var isClaudeInstalled: Bool { isTerminalClaudeInstalled || hasXcodeClaude(paths: paths) }

    private var isTerminalClaudeInstalled: Bool { FileManager.default.fileExists(atPath: paths.claudeFiles.claudeDirectory.path) }

    /**
     * Хуки и statusLine в ~/.claude/settings.json и хуки в настройки Claude в Xcode — с бэкапом; свой statusLine
     * человека остаётся, если не просят заменить. Каждое место — само по себе: ошибка в одном не мешает другому.
     */
    func connectClaude(replaceStatusLine: Bool) {
        var report = ConnectionReport()
        if isTerminalClaudeInstalled {
            report.run(failure: "Claude Code в терминале не подключён") {
                var keptForeign = false
                let backup = try updateAgentSettings(at: paths.claudeSettingsFile) { settings in
                    let change = installingClaudeIntegration(into: settings, binary: paths.installedBinary, replaceStatusLine: replaceStatusLine)
                    keptForeign = change.keptForeignStatusLine
                    return change.settings
                }
                let note = keptForeign ? "Ваш statusLine оставлен — без него на карточке не будет лимитов и контекста." : nil
                return ["Claude Code подключён.", note, backup.map { "Бэкап: \($0.lastPathComponent)" }]
            }
        }
        report.add(connectXcodeClaude(paths: paths), connected: "Claude в Xcode подключён.", failure: "Claude в Xcode не подключён")
        reloadSettings()
        result = report.connectionResult
    }

    func disconnectClaude() {
        var report = ConnectionReport()
        report.run(failure: "Из ~/.claude хуки не убраны") {
            try updateAgentSettings(at: paths.claudeSettingsFile) { removingClaudeIntegration(from: $0, binary: paths.installedBinary) }
            return []
        }
        report.run(failure: "Из Claude в Xcode хуки не убраны") {
            try disconnectXcodeClaude(paths: paths)
            return []
        }
        reloadSettings()
        result = report.removalResult("Хуки Claude Code убраны.")
    }

    // MARK: - Codex

    /** Codex в терминале (~/.codex) или Codex в Xcode. */
    var isCodexInstalled: Bool { isTerminalCodexInstalled || hasXcodeCodex(paths: paths) }

    private var isTerminalCodexInstalled: Bool { FileManager.default.fileExists(atPath: paths.codexFiles.claudeDirectory.path) }

    /** Хуки в ~/.codex/hooks.json и в hooks.json Codex в Xcode — с бэкапом. Codex запустит их, только когда им доверят в /hooks. */
    func connectCodex() {
        var report = ConnectionReport()
        if isTerminalCodexInstalled {
            report.run(failure: "Codex в терминале не подключён") {
                let backup = try updateAgentSettings(at: paths.codexHooksFile) { installingCodexIntegration(into: $0, binary: paths.installedBinary) }
                return [
                    "Codex подключён. Откройте Codex, наберите /hooks и доверьте хукам WorkStation — до этого Codex их не запускает.",
                    backup.map { "Бэкап: \($0.lastPathComponent)" },
                ]
            }
        }
        // Своего /hooks у Xcode нет — доверяют в терминальном Codex с той же папкой
        let trust = "Codex в Xcode подключён — доверить хукам: в Терминале \(xcodeCodexTrustCommand(paths: paths)), затем /hooks."
        report.add(connectXcodeCodex(paths: paths), connected: trust, failure: "Codex в Xcode не подключён")
        reloadSettings()
        result = report.connectionResult
    }

    func disconnectCodex() {
        var report = ConnectionReport()
        report.run(failure: "Из ~/.codex хуки не убраны") {
            try updateAgentSettings(at: paths.codexHooksFile) { removingCodexIntegration(from: $0, binary: paths.installedBinary) }
            return []
        }
        report.run(failure: "Из Codex в Xcode хуки не убраны") {
            try disconnectXcodeCodex(paths: paths)
            return []
        }
        reloadSettings()
        result = report.removalResult("Хуки Codex убраны.")
    }

    // MARK: - Остров у выреза

    func saveIsland(_ settings: IslandSettings) {
        do {
            try saveIslandSettings(settings, paths: paths)
            islandSettings = settings
        } catch {
            result = ActionResult(text: "Не сохранено: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Прочее

    var logFile: URL { paths.logFile }

    func openLog() {
        NSWorkspace.shared.open(paths.logFile)
    }

    /** Удаляет всё (агент, настройки, секреты, хуки, приложение) и выходит. */
    func uninstall() {
        do {
            try Lifecycle.uninstall(paths: paths)
            log("Удалён из окна")
            exit(0)
        } catch {
            result = ActionResult(text: error.localizedDescription, isError: true)
        }
    }

    func quit() {
        log("Выключен из меню")
        // Код 0: launchd перезапускает только упавший процесс
        exit(0)
    }

    func currentMailSettings() -> MailSettings? {
        (try? loadMailSettings(paths: paths)) ?? nil
    }
}

/** Итог подключения в несколько мест (терминал, Xcode): что вышло, что нет. Ошибка — только если не вышло нигде. */
private struct ConnectionReport {
    private var lines: [String] = []
    private var isAnyDone = false
    private var hasFailure = false

    /** [action] — строки для итога; бросил — «[failure]: причина». */
    mutating func run(failure: String, _ action: () throws -> [String?]) {
        do {
            lines += try action().compactMap { $0 }
            isAnyDone = true
        } catch {
            lines.append("\(failure): \(error.localizedDescription)")
            hasFailure = true
        }
    }

    mutating func add(_ xcode: XcodeHooksResult, connected: String, failure: String) {
        switch xcode {
        case .connected:
            lines.append(connected)
            isAnyDone = true
        case .failed(let message):
            lines.append("\(failure): \(message)")
            hasFailure = true
        case .noAgent:
            break
        }
    }

    var connectionResult: ActionResult {
        ActionResult(text: lines.isEmpty ? "Подключать некуда." : lines.joined(separator: " "), isError: !isAnyDone)
    }

    func removalResult(_ success: String) -> ActionResult {
        hasFailure ? ActionResult(text: lines.joined(separator: " "), isError: true) : ActionResult(text: success, isError: false)
    }
}

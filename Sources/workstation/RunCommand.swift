import AppKit
import WorkStationKit

private let refreshInterval: Duration = .seconds(3 * 60)
private let retryInterval: Duration = .seconds(30)
// Файлы хуков и statusLine дешёвые, транскрипты и status.claude.com монитор кэширует сам
private let claudePollInterval: Duration = .seconds(5)
// Изменения почты приходят потоком событий, и тогда она перечитывается сразу; опрос раз в минуту — запасной,
// если поток оборвался. Чаще опрашивать нельзя: каждый опрос — вход с паролем домена
private let mailPollInterval: Duration = .seconds(60)
// Проверка «было ли событие» — в памяти, без сети
private let mailEventCheckInterval: Duration = .seconds(1)
// Пачку событий (прочитали 20 писем подряд) перечитываем одним запросом, а не двадцатью
private let mailEventRefreshInterval: Duration = .seconds(2)
private let newMailShowDuration: TimeInterval = 15
// workstation toggle и открытие окна из WorkStation.app должны срабатывать сразу — проверка файлов раз в секунду ничего не стоит
private let localStatePollInterval: Duration = .seconds(1)
private let dockIconSize = 512
// «Обновить сейчас» и новый токен из меню — тоже без ожидания трёх минут
private let boardRequestCheckInterval: Duration = .seconds(1)

#if DEBUG
// Отладочной сборке токен можно дать переменной JIRA_TOKEN — без связки ключей
private let tokenOverrideEnvironment = ProcessInfo.processInfo.environment
#else
// Установленный агент берёт токен только из связки ключей: переменную окружения подложить проще, чем запись в ней
private let tokenOverrideEnvironment: [String: String] = [:]
#endif

/** Показ задач на LCD и отрисовка в PNG. */
enum RunCommand {
    /**
     * Агент автозапуска: LCD, обновления в фоне, значок в строке меню и окно WorkStation. Работает и без настроенной
     * доски — её выбирают в окне. Главный поток уже занят циклом событий AppKit (WorkStationCommand.runAgent).
     */
    static func run(paths: AppPaths) async throws {
        let lock = try RunLock(file: paths.lockFile)
        defer { withExtendedLifetime(lock) {} }
        restrictSupportFiles(paths: paths)
        trimLog(paths: paths)
        // Без доски или токена агент всё равно работает: доску выбирают в окне, а почта и Claude от неё не зависят
        let config: JiraConfig?
        do {
            config = try loadConfig(paths: paths)
            log("WorkStation \(appVersion): Jira настроена")
        } catch {
            config = nil
            log("WorkStation \(appVersion): не удалось загрузить настройки Jira — \(configProblem(error))")
        }

        let store = LcdContentStore()
        // До первого тика: скрытая доска не должна мелькнуть на экране при запуске
        store.isHidden = isBoardHidden(paths: paths)
        let display = LcdDisplayLoop(store: store, log: log)
        let usbThread = Thread { display.run() }
        usbThread.name = "lcd-usb"
        usbThread.start()

        let monitor = ClaudeStatusMonitor(
            claudeDirectory: paths.claudeFiles.claudeDirectory, codexDirectory: paths.codexFiles.claudeDirectory, log: log
        )
        let mail = MailMonitor(paths: paths, log: log)
        let board = BoardControl(config: config)
        let (model, window, menu, delegate, island) = await MainActor.run {
            NSApplication.shared.mainMenu = MainWindow.makeMainMenu()
            let seed = loadCompanyProfile(paths: paths).accentColor ?? defaultSeedColor
            NSApplication.shared.applicationIconImage = (try? renderAppIcon(size: dockIconSize, seed: seed)).flatMap(NSImage.init(data:))
            let model = AppModel(paths: paths, mail: mail, board: board, store: store)
            let window = MainWindow(model: model)
            let delegate = AppDelegate(window: window)
            // Ссылка у NSApplication слабая — держит её defer ниже
            NSApplication.shared.delegate = delegate
            return (model, window, StatusMenu(model: model, window: window), delegate, IslandController(model: model, window: window, approvalSocket: paths.approvalSocketFile))
        }
        defer { withExtendedLifetime((menu, delegate, island)) {} }
        let screen = model.screen
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await refreshBoard(board, screen: screen, model: model) }
            group.addTask { try await refreshClaude(monitor: monitor, screen: screen, model: model) }
            group.addTask { try await refreshMail(monitor: mail, screen: screen, model: model) }
            group.addTask { try await followLocalState(store: store, screen: screen, paths: paths, model: model, window: window) }
            try await group.waitForAll()
        }
    }

    static func preview(to file: URL, paths: AppPaths) async throws {
        let board = try await makeTaskSource(loadConfig(paths: paths)).loadBoard()
        let monitor = ClaudeStatusMonitor(claudeDirectory: paths.claudeFiles.claudeDirectory, log: log)
        await monitor.refreshService()
        let claude = await monitor.current()
        // Почту preview не проверяет: отладочная сборка не владеет паролем в связке ключей, а её отказ
        // заблокировал бы почту и у агента
        let appearance = LcdAppearance(profile: loadCompanyProfile(paths: paths))
        let pages = try TaskBoardRenderer(seed: appearance.seed, title: appearance.boardTitle).renderPages(board, claude: claude, updatedAt: Date())
        let files = pages.count == 1 ? [file] : pages.indices.map { pageFile(file, number: $0 + 1) }
        for (page, pageFile) in zip(pages, files) {
            try page.write(to: pageFile)
        }
        log("Задач: \(board.taskCount), картинки: \(files.map(\.path).joined(separator: ", "))")
    }

    /** Доска из config.json, токен из связки ключей (или JIRA_TOKEN в отладочной сборке — для разработки). */
    static func loadConfig(paths: AppPaths) throws -> JiraConfig {
        let board = try loadBoardSettings(paths: paths)
        let environment = tokenOverrideEnvironment
        let stored = environment["JIRA_TOKEN"] == nil ? try KeychainTokenStore().load(account: tokenAccount(board)) : nil
        return JiraConfig(board: board, token: try resolveToken(stored: stored, environment: environment))
    }

    /** Причина для лога — без адреса Jira. */
    private static func configProblem(_ error: Error) -> String {
        if case JiraConfigError.insecureBaseUrl = error { return "адрес не https" }
        return error.localizedDescription
    }

    private static func pageFile(_ file: URL, number: Int) -> URL {
        let name = "\(file.deletingPathExtension().lastPathComponent)-\(number)"
        return file.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(file.pathExtension)
    }

    private static func refreshBoard(_ control: BoardControl, screen: LcdScreen, model: AppModel) async throws {
        var loggedError: String?
        while true {
            guard let config = control.config else {
                await MainActor.run {
                    if control.config == nil { model.show(board: .notConfigured) }
                }
                // Ждём, пока доску выберут в окне: BoardControl.use попросит обновить сразу
                try await sleep(for: refreshInterval, unless: control)
                continue
            }
            let isRefreshed = await refresh(config, control: control, screen: screen, model: model, loggedError: &loggedError)
            try await sleep(for: isRefreshed ? refreshInterval : retryInterval, unless: control)
        }
    }

    /** [loggedError] — ошибка, которая уже в логе: без сети попытка каждые 30 с, и повторы его только раздували. */
    private static func refresh(
        _ config: JiraConfig, control: BoardControl, screen: LcdScreen, model: AppModel, loggedError: inout String?
    ) async -> Bool {
        do {
            let board = try await makeTaskSource(config).loadBoard()
            guard control.config == config else { return false }
            let updatedAt = Date()
            let pageCount = try await screen.show(board: board, updatedAt: updatedAt) { control.config == config }
            guard control.config == config else { return false }
            log("Jira: задач \(board.taskCount), страниц \(pageCount)")
            loggedError = nil
            await MainActor.run {
                guard control.config == config else { return }
                model.show(taskBoard: board)
                model.show(board: .shown(taskCount: board.taskCount, updatedAt: updatedAt))
            }
            return true
        } catch {
            guard control.config == config else { return false }
            if error.localizedDescription != loggedError { log("Jira: \(error.localizedDescription)") }
            loggedError = error.localizedDescription
            await screen.showErrorIfNoBoard(title: "Jira", text: error.localizedDescription)
            await MainActor.run {
                if control.config == config { model.show(board: boardState(after: error)) }
            }
            return false
        }
    }

    private static func boardState(after error: Error) -> BoardState {
        if case JiraError.http(let code) = error, code == 401 || code == 403 { return .tokenRejected }
        return .failed(error.localizedDescription)
    }

    /** Спит [duration], но просыпается раньше, если из меню попросили обновить. */
    private static func sleep(for duration: Duration, unless control: BoardControl) async throws {
        let deadline = ContinuousClock.now + duration
        while ContinuousClock.now < deadline, !control.takeRefreshRequest() {
            try await Task.sleep(for: boardRequestCheckInterval)
        }
    }

    private static func refreshClaude(monitor: ClaudeStatusMonitor, screen: LcdScreen, model: AppModel) async throws {
        while true {
            do {
                let status = await monitor.current()
                await model.show(claude: status)
                try await screen.show(claude: status)
            } catch {
                log("Claude: \(error.localizedDescription)")
            }
            try await Task.sleep(for: claudePollInterval)
        }
    }

    /** mail.json монитор читает каждый раз, так что mail-setup срабатывает без перезапуска. */
    private static func refreshMail(monitor: MailMonitor, screen: LcdScreen, model: AppModel) async throws {
        let clock = ContinuousClock()
        var lastRefresh: ContinuousClock.Instant?
        var logged: MailStatus??
        while true {
            let sinceRefresh = lastRefresh.map { $0.duration(to: clock.now) }
            var isDue = sinceRefresh.map { $0 >= mailPollInterval } ?? true
            if !isDue, let sinceRefresh, sinceRefresh >= mailEventRefreshInterval {
                isDue = await monitor.takeChange()
            }
            if isDue {
                lastRefresh = clock.now
                logged = await showMail(monitor: monitor, screen: screen, model: model, logged: logged)
            }
            try await Task.sleep(for: mailEventCheckInterval)
        }
    }

    /** @return показанный статус — лог пишется только при его смене */
    private static func showMail(monitor: MailMonitor, screen: LcdScreen, model: AppModel, logged: MailStatus??) async -> MailStatus? {
        let account = await model.currentMailSettings()
        let status = await monitor.refresh()
        // Забираем сразу: не показалось сейчас — показывать позже уже ни к чему
        let newMail = await monitor.takeNewMail()
        let inbox = await monitor.inboxPreview
        let accepted = await MainActor.run {
            guard account == model.currentMailSettings() else { return false }
            model.show(mail: status, inbox: inbox)
            if let newMail, newMail == inbox { model.show(newMail: newMail) }
            return true
        }
        guard accepted else { return nil }
        if status != logged { log("Почта: \(describe(status))") }
        do {
            try await screen.show(mail: status)
            if let newMail, newMail == inbox, await model.currentMailSettings() == account {
                try await screen.show(newMail: newMail, for: newMailShowDuration)
                log("Почта: новое письмо — на экране \(Int(newMailShowDuration)) с")
            }
        } catch {
            log("Почта: \(error.localizedDescription)")
        }
        return status
    }

    private static func describe(_ status: MailStatus?) -> String {
        switch status {
        case .unread(let count): return "непрочитанных: \(count)"
        case .loginRequired: return "ждёт входа в окне"
        case .unavailable: return "нет данных"
        case nil: return "не подключена"
        }
    }

    /**
     * Подхватывает workstation toggle и открытие окна из WorkStation.app — другие процессы только создают или удаляют
     * файлы-флаги — и обновляет в окне состояние LCD.
     */
    private static func followLocalState(
        store: LcdContentStore,
        screen: LcdScreen,
        paths: AppPaths,
        model: AppModel,
        window: MainWindow
    ) async throws {
        while true {
            let isHidden = isBoardHidden(paths: paths)
            if isHidden != store.isHidden {
                store.isHidden = isHidden
                log(isHidden ? "Доска скрыта" : "Доска снова на экране")
            }
            if takeAppWindowRequest(paths: paths) { await window.show() }
            // Профиль импортировали — цвет и заголовок страниц меняются без перезапуска
            try? await screen.use(LcdAppearance(profile: loadCompanyProfile(paths: paths)))
            await model.updateLocalState()
            trimLog(paths: paths)
            try await Task.sleep(for: localStatePollInterval)
        }
    }
}

import Foundation

// Состояние сессии показываем сразу, а проценты — не чаще раза в полминуты: карточка есть на каждой странице,
// и каждая перерисовка — новая заливка всех страниц по USB
private let claudeMinRefreshInterval: TimeInterval = 30

/**
 * Что показывает LCD: доска Jira с карточкой Claude внизу и значком почты в углу каждой страницы. Доска, карточка
 * и значок обновляются независимо, а страницы перерисовываются целиком из последних значений всех трёх.
 */
public actor LcdScreen {
    private let store: LcdContentStore
    private var appearance = LcdAppearance(profile: .neutral)
    private var renderer = TaskBoardRenderer()
    private var newMailPage = NewMailPage()
    private var board: (value: TaskBoard, updatedAt: Date)?
    private var claude: ClaudeStatus?
    private var claudeShownAt: Date?
    private var mail: MailStatus?

    public init(store: LcdContentStore) {
        self.store = store
    }

    /** Цвет и заголовок из профиля компании; сменились — страницы перерисовываются. */
    public func use(_ newAppearance: LcdAppearance) throws {
        guard newAppearance != appearance else { return }
        appearance = newAppearance
        renderer = TaskBoardRenderer(seed: newAppearance.seed, title: newAppearance.boardTitle)
        newMailPage = NewMailPage(seed: newAppearance.seed)
        try redraw()
    }

    /** @return сколько страниц получилось */
    public func show(board newBoard: TaskBoard, updatedAt: Date, isCurrent: @Sendable () -> Bool = { true }) throws -> Int {
        let pages = try renderer.renderPages(newBoard, claude: claude, mail: mail, updatedAt: updatedAt)
        // За время рендеринга пользователь мог уже выбрать другую доску.
        guard isCurrent() else { return 0 }
        board = (newBoard, updatedAt)
        store.update(.pages(pages))
        return pages.count
    }

    public func show(claude status: ClaudeStatus, now: Date = Date()) throws {
        guard status != claude else { return }
        let isActivityChanged = status.activity != claude?.activity
        if !isActivityChanged, let claudeShownAt, now.timeIntervalSince(claudeShownAt) < claudeMinRefreshInterval {
            return
        }
        claude = status
        claudeShownAt = now
        try redraw()
    }

    /** nil — почта не подключена, значок убирается. Число меняется редко, поэтому без троттлинга. */
    public func show(mail status: MailStatus?) throws {
        guard status != mail else { return }
        mail = status
        try redraw()
    }

    private func redraw() throws {
        guard let board else { return }
        store.update(.pages(try renderer.renderPages(board.value, claude: claude, mail: mail, updatedAt: board.updatedAt)))
    }

    /** Всплывашка о новом письме на [duration] секунд; потом LCD сам вернётся к доске. */
    public func show(newMail: NewMail, for duration: TimeInterval, now: Date = Date()) throws {
        let png = try newMailPage.render(newMail, status: mail, shownFor: Int(duration), now: now)
        store.showOverlay(png, until: now.addingTimeInterval(duration))
    }

    /** Старая доска полезнее ошибки: при сбое сети оставляем её на экране. */
    public func showErrorIfNoBoard(title: String, text: String) {
        if board == nil { store.update(.error(title: title, text: text)) }
    }
}

/** Как выглядят страницы: цвет компании (из него — схема Material 3) и заголовок доски. */
public struct LcdAppearance: Equatable, Sendable {
    public let seed: Rgb
    public let boardTitle: String

    public init(profile: CompanyProfile) {
        seed = profile.accentColor ?? defaultSeedColor
        boardTitle = profile.texts.boardTitle
    }
}

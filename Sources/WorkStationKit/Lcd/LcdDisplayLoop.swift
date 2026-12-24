import Foundation

// Команда раз в секунду, иначе дисплей через ~3 с считает хост отключённым
private let tickInterval: TimeInterval = 1
private let reconnectDelay: TimeInterval = 2
// Чужое устройство с тем же USB-ID никуда не денется — опрашивать его каждые 2 с незачем
private let foreignDeviceDelay: TimeInterval = 60
// Свои временные слоты 7…14, по странице на слот; пересылаем страницы при каждом переподключении —
// RAM дисплея не переживает его перезагрузку
private let firstAdSlot: UInt8 = 7
/** Сколько страниц доски дисплей листает; остальное TaskBoardRenderer считает в «+N ещё». */
public let maxLcdPages = 8
// ~10 с на страницу при тике раз в секунду
private let defaultTicksPerPage = 10
// Всплывашка занимает последний слот: если доска тоже дошла до него, её страница просто зальётся заново
private let overlaySlot = firstAdSlot + UInt8(maxLcdPages - 1)

public enum LcdContent: Equatable {
    /** PNG страниц доски, листаются по очереди */
    case pages([Data])
    case error(title: String, text: String)
}

/** Подключён ли LCD — для окна. */
public enum LcdConnection: Equatable, Sendable {
    case searching
    case connected
    case failed(String)
}

/** Что сейчас должно быть на экране. Пишет поток Jira, читает USB-поток; всё состояние под lock. */
public final class LcdContentStore: @unchecked Sendable {
    private let lock = NSLock()
    private var content: LcdContent?
    private var contentVersion = 0
    private var overlay: (png: Data, until: Date)?
    private var hidden = false
    private var lcdConnection = LcdConnection.searching

    public init() {}

    public func update(_ newContent: LcdContent) {
        lock.lock()
        defer { lock.unlock() }
        guard newContent != content else { return }
        content = newContent
        contentVersion += 1
    }

    /** Страницы для превью в окне и номер их версии: окно перерисовывает превью, только когда номер сменился. */
    public func pagesForPreview() -> (version: Int, pages: [Data]) {
        lock.lock()
        defer { lock.unlock() }
        guard case .pages(let pages) = content else { return (contentVersion, []) }
        return (contentVersion, pages)
    }

    /** Временная страница поверх доски (новое письмо) до [until]; потом снова доска. */
    public func showOverlay(_ png: Data, until: Date) {
        lock.lock()
        defer { lock.unlock() }
        overlay = (png, until)
    }

    public func clearOverlay() {
        lock.withLock { overlay = nil }
    }

    func overlay(at now: Date) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let overlay, now < overlay.until else {
            self.overlay = nil
            return nil
        }
        return overlay.png
    }

    /** Скрыть доску: на экране штатная заставка, а доска в фоне продолжает обновляться и вернётся сразу. */
    public var isHidden: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return hidden
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            hidden = newValue
        }
    }

    /** Пишет USB-поток при подключении и ошибках. */
    public var connection: LcdConnection {
        get {
            lock.lock()
            defer { lock.unlock() }
            return lcdConnection
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            lcdConnection = newValue
        }
    }

    public var hasBoard: Bool {
        if case .pages = current() { return true }
        return false
    }

    func current() -> LcdContent? {
        lock.lock()
        defer { lock.unlock() }
        return content
    }
}

/**
 * Одно подключение к дисплею. Контент показываем заново на каждом тике: после SHOW_AD дисплей
 * сам крутит рекламу и через какое-то время переключается на свою заставку.
 * Повторный показ заодно служит пингом. Страницы листаются раз в [ticksPerPage] тиков; страницу
 * заливаем в её слот перед показом и только если она изменилась.
 */
final class LcdSession {
    private let controller: LcdController
    private let store: LcdContentStore
    private let ticksPerPage: Int
    private let now: () -> Date
    private var uploadedPages: [UInt8: Data] = [:]
    private var tickCount = 0

    init(
        controller: LcdController,
        store: LcdContentStore,
        ticksPerPage: Int = defaultTicksPerPage,
        now: @escaping () -> Date = Date.init
    ) {
        self.controller = controller
        self.store = store
        self.ticksPerPage = ticksPerPage
        self.now = now
    }

    func tick() throws {
        defer { tickCount += 1 }
        // Как и доску, заставку показываем каждый тик: иначе дисплей сам перейдёт к рекламе — а среди неё наши страницы
        if store.isHidden {
            try controller.showLogo()
            return
        }
        if let overlay = store.overlay(at: now()) {
            try show(page: overlay, slot: overlaySlot)
            return
        }
        switch store.current() {
        case .pages(let pages) where !pages.isEmpty:
            let shownPages = pages.prefix(maxLcdPages)
            let index = tickCount / ticksPerPage % shownPages.count
            try show(page: shownPages[index], slot: firstAdSlot + UInt8(index))
        case .error(let title, let text):
            try controller.showError(title: title, text: text)
        case .pages, nil:
            try controller.ping()
        }
    }

    private func show(page png: Data, slot: UInt8) throws {
        if uploadedPages[slot] != png {
            // Если заливка оборвётся, в слоте останется неизвестно что — при повторе заливаем заново
            uploadedPages[slot] = nil
            try controller.uploadTemporaryAd(slot: slot, png: png)
            uploadedPages[slot] = png
        }
        try controller.showTemporaryAd(slot: slot)
    }
}

/**
 * Держит связь с LCD бесконечно: подключается, показывает контент из [LcdContentStore],
 * при отключении/ошибке ждёт и переподключается. Блокирует поток — запускать на отдельном Thread.
 * Изменяемое состояние трогает только этот поток, поэтому передавать экземпляр в него безопасно.
 */
public final class LcdDisplayLoop: @unchecked Sendable {
    private let store: LcdContentStore
    private let openTransport: () throws -> LcdTransport
    private let log: (String) -> Void
    private var lastErrorMessage: String?

    public init(
        store: LcdContentStore,
        openTransport: @escaping () throws -> LcdTransport = UsbLcdTransport.open,
        log: @escaping (String) -> Void
    ) {
        self.store = store
        self.openTransport = openTransport
        self.log = log
    }

    public func run() -> Never {
        while true {
            // USB-поток не возвращается в RunLoop. Освобождаем временные объекты и при каждом неудачном подключении.
            let delay = autoreleasepool {
                do {
                    try runSession()
                } catch {
                    report(error)
                    if error as? LcdError == .foreignDevice { return foreignDeviceDelay }
                }
                return reconnectDelay
            }
            Thread.sleep(forTimeInterval: delay)
        }
    }

    /** Пока дисплей отключён, ошибка повторяется каждые пару секунд — пишем только смену. */
    private func report(_ error: Error) {
        let message = error.localizedDescription
        store.connection = .failed(message)
        if message != lastErrorMessage {
            log("LCD: \(message)")
            lastErrorMessage = message
        }
    }

    func runSession() throws {
        let transport = try openTransport()
        defer { transport.close() }
        let controller = LcdController(transport: transport)
        let info = try controller.handshake()
        log("LCD подключён, протокол v\(info.protocol): \(info.rawJson)")
        store.connection = .connected
        lastErrorMessage = nil

        let session = LcdSession(controller: controller, store: store)
        while true {
            try autoreleasepool { try session.tick() }
            Thread.sleep(forTimeInterval: tickInterval)
        }
    }
}

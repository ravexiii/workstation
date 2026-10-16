import AppKit
import WorkStationKit

/**
 * Связь меню с циклом обновления доски: «Обновить сейчас» и новый токен — без перезапуска. Токен цикл берёт отсюда,
 * а не из связки ключей на каждом круге: если macOS начнёт спрашивать доступ, она спрашивала бы каждые 30 с.
 */
final class BoardControl: @unchecked Sendable {
    private let lock = NSLock()
    private var currentConfig: JiraConfig?
    private var isRefreshRequested = false

    /** nil — доску ещё не настроили: цикл ждёт, пока её выберут в окне. */
    init(config: JiraConfig?) {
        currentConfig = config
    }

    var config: JiraConfig? { lock.withLock { currentConfig } }

    /** Новый проверенный токен — и сразу обновить доску с ним. */
    func use(_ config: JiraConfig) {
        lock.withLock {
            currentConfig = config
            isRefreshRequested = true
        }
    }

    func requestRefresh() {
        lock.withLock { isRefreshRequested = true }
    }

    func takeRefreshRequest() -> Bool {
        lock.withLock {
            defer { isRefreshRequested = false }
            return isRefreshRequested
        }
    }
}

/**
 * Значок WorkStation в строке меню: что с доской и почтой, окно WorkStation, скрыть доску, обновить, выключить.
 * Значок — кошечка за работой; когда нужен вход в почту или новый токен, она переполошится.
 */
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let window: MainWindow
    // Кошечка шире квадрата строки меню — ширина по значку
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    // Рисуются один раз: статус меняется на каждом обновлении доски
    private let normalIcon = menuBarIcon(needsAttention: false)
    private let attentionIcon = menuBarIcon(needsAttention: true)

    init(model: AppModel, window: MainWindow) {
        self.model = model
        self.window = window
        super.init()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.setAccessibilityLabel("WorkStation")
        model.onStatusChange = { [weak self] in self?.updateIcon() }
        updateIcon()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.updateLocalState()
        let status = model.status
        menu.removeAllItems()
        menu.addItem(label("\(ProductIdentity.current.displayName) \(appVersion)"))
        menu.addItem(label(status.boardLine))
        menu.addItem(label(status.mailLine))
        menu.addItem(.separator())
        menu.addItem(action(status.needsAttention ? "Открыть WorkStation — нужно войти…" : "Открыть WorkStation…", #selector(openWindow)))
        menu.addItem(.separator())
        let boardItem = action("Доска на LCD", #selector(toggleBoard))
        boardItem.state = status.isBoardHidden ? .off : .on
        menu.addItem(boardItem)
        menu.addItem(action("Обновить сейчас", #selector(refreshNow)))
        menu.addItem(.separator())
        menu.addItem(action("Открыть лог", #selector(openLog)))
        menu.addItem(action("Выключить WorkStation", #selector(quit)))
    }

    @objc private func openWindow() {
        window.show()
    }

    @objc private func toggleBoard() {
        model.setBoardShown(model.status.isBoardHidden)
    }

    @objc private func refreshNow() {
        model.refreshNow()
    }

    @objc private func openLog() {
        model.openLog()
    }

    @objc private func quit() {
        guard Dialogs.confirm(
            title: "Выключить WorkStation?",
            text: "LCD перестанет обновляться до следующего входа в систему — тогда WorkStation запустится сам. Или откройте WorkStation из Launchpad.",
            action: "Выключить"
        ) else { return }
        model.quit()
    }

    private func updateIcon() {
        statusItem.button?.image = model.status.needsAttention ? attentionIcon : normalIcon
        statusItem.button?.toolTip = model.status.needsAttention ? "WorkStation: нужно войти — откройте меню" : "WorkStation"
    }

    private func label(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }
}

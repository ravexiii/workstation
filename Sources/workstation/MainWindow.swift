import AppKit
import WorkStationKit
import SwiftUI

private let windowWidth: CGFloat = 1000
private let windowHeight: CGFloat = 700
private let minimumWidth: CGFloat = 860
private let minimumHeight: CGFloat = 560

/**
 * Окно WorkStation. Пока оно открыто, у WorkStation есть значок в Dock и в ⌘Tab; закрыли — снова только строка меню,
 * а доска и почта продолжают обновляться в фоне.
 */
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        model.reloadSettings()
        model.updateLocalState()
        NSApp.setActivationPolicy(.regular)
        Dialogs.bringToFront()
        window.makeKeyAndOrderFront(nil)
        // Из Launchpad окно просит другой процесс (WorkStation.app), и macOS может не отдать WorkStation фокус —
        // окно всё равно должно оказаться поверх остальных, а не за ними
        window.orderFrontRegardless()
    }

    /** Свёрнутое в Dock окно тоже открыто: после закрытия window обнуляется. */
    var isOpen: Bool { window != nil }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Следующее окно — с чистыми полями: введённый, но не отправленный пароль не остаётся в памяти
        window = nil
    }

    /** Меню приложения: без «Правки» в полях не работают ⌘V и ⌘C — токен из Jira было бы не вставить. */
    static func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Закрыть окно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let editMenu = NSMenu(title: "Правка")
        editMenu.addItem(withTitle: "Отменить", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Скопировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Выбрать все", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for submenu in [appMenu, editMenu] {
            let item = NSMenuItem()
            item.submenu = submenu
            mainMenu.addItem(item)
        }
        return mainMenu
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: MainView(model: model)))
        window.title = ProductIdentity.current.displayName
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // Навигация идёт до верхнего края, как в приложениях Material: заголовок прозрачный, кнопки окна поверх неё
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = NSSize(width: minimumWidth, height: minimumHeight)
        window.setContentSize(NSSize(width: windowWidth, height: windowHeight))
        window.setFrameAutosaveName("main")
        if window.frame.origin == .zero { window.center() }
        return window
    }
}

import AppKit

/**
 * «Завершить» в Dock, в ⌘Tab или в Мониторе активности. Значок в Dock виден, пока открыто окно, и «Завершить» легко
 * принять за «закрыть окно», а молча выключаться нельзя: LCD вернётся к своей заставке, и сам WorkStation запустится
 * только при следующем входе в систему. Поэтому спрашиваем. Выход из системы и выключение Mac — без вопросов.
 */
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let window: MainWindow
    private var isAsking = false

    init(window: MainWindow) {
        self.window = window
    }

    /** Двойной щелчок по WorkStation.app, когда агент уже работает: macOS не запускает вторую копию, а зовёт эту. */
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.show()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isSystemQuit {
            log("Выключен: выход из системы")
            return .terminateNow
        }
        // Повторное «Завершить», пока вопрос на экране, — второй такой же вопрос поверх первого ни к чему
        guard !isAsking else { return .terminateCancel }
        isAsking = true
        defer { isAsking = false }
        // Окно, которое открыли из Launchpad, пока висел вопрос, просили только что — его не закрываем
        let wasWindowOpen = window.isOpen
        let isConfirmed = Dialogs.confirm(
            title: "Выключить WorkStation?",
            text: "Доска и почта на LCD перестанут обновляться — до следующего входа в систему или пока не откроете WorkStation снова. «Оставить работать» — окно закроется, а WorkStation останется в строке меню.",
            action: "Выключить",
            cancel: "Оставить работать",
            isCancelDefault: true
        )
        guard isConfirmed else {
            if wasWindowOpen { window.close() }
            return .terminateCancel
        }
        log("Выключен командой «Завершить»")
        return .terminateNow
    }

    /** Выход из системы, перезагрузка и выключение присылают «Завершить» с причиной; Dock и ⌘Tab — без неё. */
    private var isSystemQuit: Bool {
        NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }
}

import AppKit

/** Вопросы из меню WorkStation — модальные, на переднем плане. Ввод логина, пароля и токена — в окне WorkStation. */
@MainActor
enum Dialogs {
    /**
     * Подтверждение действия, которое сразу не отменить.
     * @param isCancelDefault Return — отказ: действие не выбирали явно, а «Завершить» в Dock могли нажать по ошибке
     */
    static func confirm(title: String, text: String, action: String, cancel: String = "Отмена", isCancelDefault: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        let actionButton = alert.addButton(withTitle: action)
        let cancelButton = alert.addButton(withTitle: cancel)
        if isCancelDefault {
            actionButton.keyEquivalent = ""
            cancelButton.keyEquivalent = "\r"
        } else {
            // Esc — безопасный ответ, а не действие
            cancelButton.keyEquivalent = "\u{1b}"
        }
        bringToFront()
        return alert.runModal() == .alertFirstButtonReturn
    }

    /** WorkStation живёт в строке меню — без этого его окно и вопросы откроются позади других и без клавиатуры. */
    static func bringToFront() {
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

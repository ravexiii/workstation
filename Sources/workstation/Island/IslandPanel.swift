import AppKit
import SwiftUI

/**
 * Прозрачная панель над строкой меню, в которой рисуется остров. Фокус не забирает: щелчок по острову не уводит
 * клавиатуру из окна, где вы работаете. Пустая часть панели щелчки пропускает — это переключает IslandController.
 */
final class IslandPanel: NSPanel {
    init(contentSize: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Выше строки меню: иначе вырез и ушки острова оказались бы под ней
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        // В раскрытом острове — отправитель и тема письма: при показе экрана на созвоне их видно быть не должно
        sharingType = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /** Без этого macOS сдвинула бы панель ниже строки меню — туда, где окнам положено быть. */
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/** Первый же щелчок — острову: панель не становится активной, и без этого щелчок уходил бы на «разбудить окно». */
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

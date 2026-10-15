import CoreGraphics

// Строка меню и всё, что выше неё: только такие окна могут рисовать у выреза
private let menuBarLayer = Int(CGWindowLevelForKey(.mainMenuWindow))
// Окно почти во всю ширину — сама строка меню или её тонировка (Bartender и похожие), а не чужой остров
private let fullWidthShare: CGFloat = 0.9
// Значки строки меню, спрятанные macOS за вырезом, — уже выреза и не ниже строки меню
private let statusItemShareOfNotch: CGFloat = 0.8
// Меню значка начинается ровно под строкой меню — касание края не считается
private let minOverlap: CGFloat = 2
// Невидимое окно (alphaValue почти 0) — служебное, ничего у выреза не рисует
private let minVisibleAlpha = 0.05
private let windowServer = "Window Server"

/** Окно на экране — из CGWindowListCopyWindowInfo; [bounds] — в координатах CG: от левого верхнего угла, y вниз. */
public struct ScreenWindow: Equatable, Sendable {
    public let ownerPID: Int32
    public let ownerName: String
    public let layer: Int
    public let bounds: CGRect
    /** Прозрачность всего окна (kCGWindowAlpha). */
    public let alpha: Double

    public init(ownerPID: Int32, ownerName: String, layer: Int, bounds: CGRect, alpha: Double = 1) {
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.layer = layer
        self.bounds = bounds
        self.alpha = alpha
    }
}

/**
 * Вырез уже занят чужим островом (NotchNook, Boring Notch и похожие): окно другой программы выше строки меню
 * накрывает вырез. Сама строка меню, её тонировка, значки, спрятанные за вырезом, и невидимые служебные окна не в счёт.
 * [notch] — в координатах CG. Ошибиться можно — поэтому уступать вырез можно выключить в настройках острова.
 */
public func isNotchTakenByOtherApp(windows: [ScreenWindow], notch: CGRect, screenWidth: CGFloat, ownPID: Int32) -> Bool {
    windows.contains { window in
        guard window.ownerPID != ownPID, window.ownerName != windowServer, window.layer >= menuBarLayer,
              window.alpha >= minVisibleAlpha else { return false }
        let overlap = window.bounds.intersection(notch)
        guard !overlap.isNull, overlap.width >= minOverlap, overlap.height >= minOverlap else { return false }
        let isFullWidth = window.bounds.width >= screenWidth * fullWidthShare
        let isStatusItem = window.bounds.width < notch.width * statusItemShareOfNotch && window.bounds.maxY <= notch.maxY
        return !isFullWidth && !isStatusItem
    }
}

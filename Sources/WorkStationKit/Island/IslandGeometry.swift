import CoreGraphics

// Вырез MacBook Pro 14 и 16, если macOS не сообщила боковые области строки меню
private let fallbackNotchWidth: CGFloat = 185
// Без выреза остров — тонкая полоса: не выше строки меню и не толще этого
private let maxBarHeight: CGFloat = 24

/** Что сверху экрана: вырез камеры (ширина и высота) или просто строка меню. */
public struct IslandGeometry: Equatable, Sendable {
    public let hasNotch: Bool
    /** Ширина выреза; без выреза — 0. */
    public let notchWidth: CGFloat
    /** Высота полосы, в которой живёт остров: высота выреза или (без него) строки меню. */
    public let barHeight: CGFloat

    /**
     * Из NSScreen: safeAreaInsets.top больше нуля только у экрана с вырезом, а сам вырез — то, что между
     * auxiliaryTopLeftArea и auxiliaryTopRightArea.
     */
    public init(screenWidth: CGFloat, safeAreaTop: CGFloat, auxiliaryLeftWidth: CGFloat?, auxiliaryRightWidth: CGFloat?, menuBarHeight: CGFloat) {
        hasNotch = safeAreaTop > 0
        guard hasNotch else {
            notchWidth = 0
            // Строка меню прячется сама — у неё нет высоты, но остров всё равно нужен
            barHeight = menuBarHeight > 0 ? min(maxBarHeight, menuBarHeight) : maxBarHeight
            return
        }
        let measured = auxiliaryLeftWidth.flatMap { left in auxiliaryRightWidth.map { screenWidth - left - $0 } }
        notchWidth = measured.flatMap { $0 > 0 && $0 < screenWidth ? $0 : nil } ?? fallbackNotchWidth
        barHeight = safeAreaTop
    }
}

/** Экран, на котором может жить остров: NSScreen.screens в том же порядке, первый — со строкой меню. */
public struct IslandScreenCandidate: Equatable, Sendable {
    public let hasNotch: Bool
    public let containsPointer: Bool

    public init(hasNotch: Bool, containsPointer: Bool) {
        self.hasNotch = hasNotch
        self.containsPointer = containsPointer
    }
}

/** Курсор на экране, включая края: на верхнем ряду пикселей y ровно на верхнем крае, а CGRect.contains край не включает. */
public func screenContains(_ frame: CGRect, _ point: CGPoint) -> Bool {
    point.x >= frame.minX && point.x <= frame.maxX && point.y >= frame.minY && point.y <= frame.maxY
}

/** Номер экрана для острова; nil — экранов нет. Выреза нет (крышка закрыта) — экран со строкой меню. */
public func islandScreenIndex(_ display: IslandDisplay, screens: [IslandScreenCandidate]) -> Int? {
    guard !screens.isEmpty else { return nil }
    let notchOrMenuBar = screens.firstIndex(where: \.hasNotch) ?? 0
    switch display {
    case .notch: return notchOrMenuBar
    case .menuBar: return 0
    case .pointer: return screens.firstIndex(where: \.containsPointer) ?? notchOrMenuBar
    }
}

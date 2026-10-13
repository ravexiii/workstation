import CoreGraphics

// Тонкий остров растёт только вправо от выреза: слева — меню приложения, у IDE оно доходит до самого выреза
private let earWidth: CGFloat = 110
private let earPadding: CGFloat = 8
private let compactMascotMaxSide: CGFloat = 36
private let compactMascotInset: CGFloat = 2
// Без выреза: маскот и счётчики в одной полосе
private let barWidth: CGFloat = 112
private let barMascotInset: CGFloat = 3
private let barHiddenWidth: CGFloat = 120
private let barPadding: CGFloat = 6
// Раскрытый остров: сводка под вырезом
private let expandedWidth: CGFloat = 460
private let expandedContentHeight: CGFloat = 160
private let expandedMascotSide: CGFloat = 100
private let expandedMascotLeft: CGFloat = 18
private let compactRadius: CGFloat = 10
private let expandedRadius: CGFloat = 24
// У выреза наведение ловится чуть шире острова — к нему подводят курсор вверх «до упора»
private let notchHoverMargin: CGFloat = 6
// Сверху наведение ловится и за краем экрана: курсор, упёртый в верхний край, стоит ровно на нём
private let topReach: CGFloat = 2

public enum IslandMode: Equatable, Sendable {
    /** Невидим: настройки выключили, Mac без человека или экран заблокирован. */
    case hidden
    /** Тонкий, вокруг выреза: маскот и счётчики. */
    case compact
    /** Раскрыт наведением или щелчком: сводка. */
    case expanded
}

/**
 * Размеры острова и где в нём маскот — в точках, начало в левом верхнем углу острова. Остров прижат к верхнему краю
 * экрана по центру; у экрана с вырезом его середина — сам вырез.
 */
public struct IslandLayout: Equatable, Sendable {
    public let size: CGSize
    /** Насколько середина острова правее середины экрана: тонкий остров у выреза растёт только вправо. */
    public let offsetX: CGFloat
    public let bottomRadius: CGFloat
    public let isVisible: Bool
    public let mascotCenter: CGPoint
    /** Сторона квадрата, в котором рисуется маскот. */
    public let mascotSide: CGFloat
    /** Место для счётчиков: правое «ушко» или, без выреза, всё справа от маскота. */
    public let accessoryFrame: CGRect
    /** Верх области под вырезом: у раскрытого острова там начинается сводка. */
    public let contentTop: CGFloat
    public let hoverMargin: CGFloat

    public init(geometry: IslandGeometry, mode: IslandMode) {
        let bar = geometry.barHeight
        hoverMargin = geometry.hasNotch || mode == .expanded ? notchHoverMargin : 0
        contentTop = bar
        offsetX = mode == .compact && geometry.hasNotch ? earWidth / 2 : 0
        switch (mode, geometry.hasNotch) {
        case (.hidden, _):
            // Невидимый, но наведение на это место открывает остров: без выреза — полоса посередине сверху
            let width = geometry.hasNotch ? geometry.notchWidth : barHiddenWidth
            size = CGSize(width: width, height: bar)
            bottomRadius = compactRadius
            isVisible = false
            mascotSide = 0
            mascotCenter = CGPoint(x: width / 2, y: bar / 2)
            accessoryFrame = .zero
        case (.compact, true):
            size = CGSize(width: geometry.notchWidth + earWidth, height: bar)
            bottomRadius = compactRadius
            isVisible = true
            mascotSide = min(compactMascotMaxSide, bar - compactMascotInset)
            mascotCenter = CGPoint(x: geometry.notchWidth + earPadding + mascotSide / 2, y: bar / 2)
            let accessoryLeft = mascotCenter.x + mascotSide / 2 + 2
            accessoryFrame = CGRect(x: accessoryLeft, y: 0, width: size.width - accessoryLeft - earPadding, height: bar)
        case (.compact, false):
            size = CGSize(width: barWidth, height: bar)
            bottomRadius = bar / 2
            isVisible = true
            mascotSide = bar - barMascotInset
            mascotCenter = CGPoint(x: barPadding + mascotSide / 2, y: bar / 2)
            let accessoryLeft = barPadding + mascotSide + barPadding
            accessoryFrame = CGRect(x: accessoryLeft, y: 0, width: barWidth - accessoryLeft - barPadding, height: bar)
        case (.expanded, _):
            size = CGSize(width: max(expandedWidth, geometry.notchWidth + 2 * earWidth), height: bar + expandedContentHeight)
            bottomRadius = expandedRadius
            isVisible = true
            mascotSide = expandedMascotSide
            mascotCenter = CGPoint(x: expandedMascotLeft + expandedMascotSide / 2, y: bar + expandedContentHeight / 2)
            accessoryFrame = CGRect(
                x: expandedMascotLeft * 2 + expandedMascotSide,
                y: bar,
                width: size.width - expandedMascotLeft * 3 - expandedMascotSide,
                height: expandedContentHeight
            )
        }
    }

    /** Остров на экране в координатах AppKit (y вверх): [centerX] — середина экрана, [top] — его верхний край. */
    public func frame(centerX: CGFloat, top: CGFloat) -> CGRect {
        CGRect(x: centerX + offsetX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
    }

    /** Где наведение и щелчки достаются острову, а не окну под ним. */
    public func hoverFrame(centerX: CGFloat, top: CGFloat) -> CGRect {
        let island = frame(centerX: centerX, top: top).insetBy(dx: -hoverMargin, dy: -hoverMargin)
        return CGRect(x: island.minX, y: island.minY, width: island.width, height: max(island.maxY, top + topReach) - island.minY)
    }

    /** Середина маскота на экране — туда, откуда он смотрит на курсор. */
    public func mascotScreenCenter(centerX: CGFloat, top: CGFloat) -> CGPoint {
        CGPoint(x: frame(centerX: centerX, top: top).minX + mascotCenter.x, y: top - mascotCenter.y)
    }
}

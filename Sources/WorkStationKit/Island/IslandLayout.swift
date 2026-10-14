import CoreGraphics
import Foundation

// Тонкий остров растёт только вправо от выреза: слева — меню приложения, у IDE оно доходит до самого выреза.
// Пока Claude занят, ушко «живое» — шире: что делает, таймер хода, лимиты и почта
private let earWidth: CGFloat = 72
private let liveEarWidth: CGFloat = 200
private let liveBarWidth: CGFloat = 236
// Только что закончивший Claude ещё столько времени держит ушко живым: «жду ввода»
private let liveAfterFinish: TimeInterval = 10 * 60
private let earPadding: CGFloat = 8
// Без выреза: счётчики в полосе посередине сверху
private let barWidth: CGFloat = 112
private let barHiddenWidth: CGFloat = 120
private let barPadding: CGFloat = 6
// Раскрытый остров: сводка под вырезом
private let expandedWidth: CGFloat = 460
private let expandedContentHeight: CGFloat = 150
private let expandedPadding: CGFloat = 18
// Оповещение: карточка под вырезом — уже раскрытого острова и ниже его
private let alertWidth: CGFloat = 400
private let alertContentHeight: CGFloat = 72
private let alertPadding: CGFloat = 16
// Ушки и штрихи кошечки заходят на нижний край острова — текст держится выше
private let catOverlap: CGFloat = 12
// Запрос разрешения: заголовок, инструмент, команда (по строке на каждую видимую строку), кнопки
private let approvalWidth: CGFloat = 480
private let approvalBaseHeight: CGFloat = 104
private let approvalLineHeight: CGFloat = 15
// Строки вызова и до трёх строк правила «Всегда»
private let maxApprovalLines = approvalVisibleLines + 3
private let alertRadius: CGFloat = 22
private let compactRadius: CGFloat = 10
private let expandedRadius: CGFloat = 24
// Кошечка: точек на единицу макета. Под вырезом — поменьше, под раскрытым островом — крупнее
private let notchCatScale: CGFloat = 2.0
private let barCatScale: CGFloat = 1.6
private let openCatScale: CGFloat = 2.4
// Глаза кошечки — на 9 единиц ниже края острова: от них она и смотрит на курсор
private let catEyesBelowEdge: CGFloat = 9
// У выреза наведение ловится чуть шире острова — к нему подводят курсор вверх «до упора»
private let notchHoverMargin: CGFloat = 6
// Сверху наведение ловится и за краем экрана: курсор, упёртый в верхний край, стоит ровно на нём
private let topReach: CGFloat = 2

public enum IslandMode: Equatable, Sendable {
    /** Невидим: настройки выключили, Mac без человека или экран заблокирован. */
    case hidden
    /** Тонкий, вокруг выреза: счётчики, под ним кошечка. */
    case compact
    /** Раскрыт наведением или щелчком: сводка. */
    case expanded
    /** Раскрылся сам: Claude ждёт разрешения, закончил или пришло письмо. */
    case alert
    /** Запрос разрешения с кнопками: ждёт ответа. */
    case approval
}

/**
 * Размеры острова в точках, начало — левый верхний угол острова. Остров прижат к верхнему краю экрана по центру;
 * у экрана с вырезом его середина — сам вырез. Кошечка висит под островом: лапки на нижнем крае посередине экрана.
 */
public struct IslandLayout: Equatable, Sendable {
    public let size: CGSize
    /** Насколько середина острова правее середины экрана: тонкий остров у выреза растёт только вправо. */
    public let offsetX: CGFloat
    public let bottomRadius: CGFloat
    public let isVisible: Bool
    /** Где кошечка держится за остров: середина экрана на нижнем крае острова (единица макета x = 13, y = 2). */
    public let mascotAnchor: CGPoint
    /** Точек на единицу макета кошечки. */
    public let mascotScale: CGFloat
    /** Место для содержимого: счётчики в ушке или полосе, сводка или текст оповещения. */
    public let accessoryFrame: CGRect
    /** Верх области под вырезом: у раскрытого острова там начинается сводка. */
    public let contentTop: CGFloat
    public let hoverMargin: CGFloat

    /**
     * [isEarLive] — из isIslandEarLive: тонкий остров шире, со строкой о том, что делает Claude.
     * [approvalLines] — из approvalCardLines: карточка запроса по размеру текста.
     */
    public init(geometry: IslandGeometry, mode: IslandMode, isEarLive: Bool = false, approvalLines: Int = 1) {
        let bar = geometry.barHeight
        let ear = isEarLive ? liveEarWidth : earWidth
        let barWidth = isEarLive ? liveBarWidth : barWidth
        hoverMargin = geometry.hasNotch || mode == .expanded || mode == .alert || mode == .approval ? notchHoverMargin : 0
        contentTop = bar
        offsetX = mode == .compact && geometry.hasNotch ? ear / 2 : 0
        switch (mode, geometry.hasNotch) {
        case (.hidden, _):
            // Невидимый, но наведение на это место открывает остров: без выреза — полоса посередине сверху
            size = CGSize(width: geometry.hasNotch ? geometry.notchWidth : barHiddenWidth, height: bar)
            bottomRadius = compactRadius
            isVisible = false
            mascotScale = geometry.hasNotch ? notchCatScale : barCatScale
            accessoryFrame = .zero
        case (.compact, true):
            size = CGSize(width: geometry.notchWidth + ear, height: bar)
            bottomRadius = compactRadius
            isVisible = true
            mascotScale = notchCatScale
            accessoryFrame = CGRect(x: geometry.notchWidth + earPadding, y: 0, width: ear - 2 * earPadding, height: bar)
        case (.compact, false):
            size = CGSize(width: barWidth, height: bar)
            bottomRadius = bar / 2
            isVisible = true
            mascotScale = barCatScale
            accessoryFrame = CGRect(x: barPadding, y: 0, width: barWidth - 2 * barPadding, height: bar)
        case (.alert, _):
            size = CGSize(width: max(alertWidth, geometry.notchWidth + 2 * alertPadding), height: bar + alertContentHeight)
            bottomRadius = alertRadius
            isVisible = true
            mascotScale = openCatScale
            accessoryFrame = CGRect(x: alertPadding, y: bar, width: size.width - 2 * alertPadding, height: alertContentHeight - catOverlap)
        case (.approval, _):
            let lines = CGFloat(min(max(approvalLines, 1), maxApprovalLines))
            let content = approvalBaseHeight + lines * approvalLineHeight
            size = CGSize(width: max(approvalWidth, geometry.notchWidth + 2 * alertPadding), height: bar + content)
            bottomRadius = alertRadius
            isVisible = true
            mascotScale = openCatScale
            accessoryFrame = CGRect(x: alertPadding, y: bar + 4, width: size.width - 2 * alertPadding, height: content - catOverlap - 4)
        case (.expanded, _):
            size = CGSize(width: max(expandedWidth, geometry.notchWidth + 2 * earWidth), height: bar + expandedContentHeight)
            bottomRadius = expandedRadius
            isVisible = true
            mascotScale = openCatScale
            accessoryFrame = CGRect(
                x: expandedPadding,
                y: bar,
                width: size.width - 2 * expandedPadding,
                height: expandedContentHeight - expandedPadding
            )
        }
        mascotAnchor = CGPoint(x: size.width / 2 - offsetX, y: size.height)
    }

    /** Остров на экране в координатах AppKit (y вверх): [centerX] — середина экрана, [top] — его верхний край. */
    public func frame(centerX: CGFloat, top: CGFloat) -> CGRect {
        CGRect(x: centerX + offsetX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
    }

    /** Где наведение и щелчки достаются острову, а не окну под ним. Кошечка щелчки пропускает. */
    public func hoverFrame(centerX: CGFloat, top: CGFloat) -> CGRect {
        let island = frame(centerX: centerX, top: top).insetBy(dx: -hoverMargin, dy: -hoverMargin)
        return CGRect(x: island.minX, y: island.minY, width: island.width, height: max(island.maxY, top + topReach) - island.minY)
    }

    /** Глаза кошечки на экране — оттуда она смотрит на курсор. */
    public func mascotScreenCenter(centerX: CGFloat, top: CGFloat) -> CGPoint {
        CGPoint(x: frame(centerX: centerX, top: top).minX + mascotAnchor.x, y: top - size.height - catEyesBelowEdge * mascotScale)
    }
}

/** Ушко живое, пока Claude работает или просит разрешения и ещё недолго после того, как закончил. */
public func isIslandEarLive(_ focus: ClaudeFocus?, now: Date) -> Bool {
    guard let focus else { return false }
    switch focus.state {
    case .working, .attention: return true
    case .waiting: return now.timeIntervalSince(focus.changedAt) < liveAfterFinish
    }
}

/** Сколько строк в карточке запроса: видимые строки вызова и строки с правилом «Всегда» — ровно как их покажут. */
public func approvalCardLines(_ request: ApprovalRequest) -> Int {
    let detail = min(approvalVisibleLines, approvalDetailLines(request.detail).count)
    let rule = request.canAlwaysAllow ? request.alwaysRule.map { approvalDetailLines(approvalAlwaysCaption($0)).count } ?? 0 : 0
    return detail + rule
}

/** Подпись к «Всегда»: какое правило добавится и куда. */
public func approvalAlwaysCaption(_ rule: String) -> String {
    "«Всегда» добавит: \(rule)"
}

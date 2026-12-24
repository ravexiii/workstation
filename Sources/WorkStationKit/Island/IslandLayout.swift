import CoreGraphics
import Foundation

// Тонкий остров: слева от выреза — крыло с кошечкой, справа — ушко. Пока Claude занят, ушко «живое» — шире:
// что делает, таймер хода, лимиты и почта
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
private let previewContentHeight: CGFloat = 218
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
// Кошечка держится за левую часть острова. Ждёт ввода или отдыхает — голова в каске внутри полосы, у самого
// выреза; за работой и с вопросом спускается и висит на лапках, крупнее; под раскрытым островом и карточками —
// крупнее всего (как у Coucou: маленькая в покое, 58 pt открытым). Точек на единицу макета:
private let busyCatScale: CGFloat = 2.4
private let openCatScale: CGFloat = 2.6
private let maxInsideCatScale: CGFloat = 1.6
// В единицах макета от точки лапок (13, 2): лапки с подушечками — по 15,7 в стороны; голова с усами — 23,4 в ширину,
// кончики ушек на 2 выше, подбородок на 15,8 ниже
private let catPawHalfSpan: CGFloat = 15.7
private let catHeadWidthUnits: CGFloat = 23.4
private let catHeadAboveAnchor: CGFloat = 2
private let catHeadBelowAnchor: CGFloat = 15.8
private let insideCatPadding: CGFloat = 3
private let catSlotPadding: CGFloat = 4
// Во сне справа от головы всплывают «z» — до 18,1 единицы от точки лапок, на 6,4 дальше усов
private let sleepZRoomUnits: CGFloat = 6.4
// Слева в крыле — лента: задачи и свежее письмо, шириной по своему тексту, но не шире этого; кошечка висит под ней
private let maxTickerWidth: CGFloat = 150
private let wingInnerPadding: CGFloat = 4
// Под карточкой — за её левую часть, правее скругления угла
private let cardPawInset: CGFloat = 28
// Глаза кошечки — на 9 единиц ниже точки лапок: от них она и смотрит на курсор
private let catEyesBelowEdge: CGFloat = 9
// У выреза наведение ловится чуть шире острова — к нему подводят курсор вверх «до упора»
private let notchHoverMargin: CGFloat = 6
// Сверху наведение ловится и за краем экрана: курсор, упёртый в верхний край, стоит ровно на нём
private let topReach: CGFloat = 2

/**
 * Прозрачная панель по центру верха экрана, в которой рисуется остров: с запасом под раскрытый остров, его тень,
 * кошечку под ним и тонкий остров с живым ушком — он растёт только вправо от выреза.
 */
public let islandPanelSize = CGSize(width: 760, height: 360)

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
 * у экрана с вырезом его середина — сам вырез. Тонкий остров: слева крыло — лента с задачами и письмом и кошечка,
 * справа ушко. Кошечка ждёт ввода или дремлет — сидит внутри крыла у выреза, работает — висит на лапках под лентой;
 * у раскрытого острова и карточек висит под их левой частью и спускается вместе с краем.
 */
public struct IslandLayout: Equatable, Sendable {
    public let size: CGSize
    /** Насколько середина острова правее середины экрана: тонкий остров у выреза растёт только вправо. */
    public let offsetX: CGFloat
    public let bottomRadius: CGFloat
    public let isVisible: Bool
    /** Куда приходится точка лапок кошечки (единица макета x = 13, y = 2): от неё рисуется вся кошечка. */
    public let mascotAnchor: CGPoint
    /** Точек на единицу макета кошечки. */
    public let mascotScale: CGFloat
    /** Остров спрятан — кошечку не рисуют. */
    public let isMascotVisible: Bool
    /** Кошечка внутри полосы — видна только голова; иначе висит под островом целиком. */
    public let isMascotInside: Bool
    /** Крыло тонкого острова слева от выреза: лента и кошечка; у раскрытого и спрятанного — 0. */
    public let leftWingWidth: CGFloat
    /** Место ленты в крыле; нет её — .zero. */
    public let tickerFrame: CGRect
    /** Место для содержимого: счётчики в ушке или полосе, сводка или текст оповещения. */
    public let accessoryFrame: CGRect
    /** Верх области под вырезом: у раскрытого острова там начинается сводка. */
    public let contentTop: CGFloat
    public let hoverMargin: CGFloat

    /**
     * [isEarLive] — из isIslandEarLive: тонкий остров шире, со строкой о том, что делает Claude.
     * [approvalLines] — из approvalCardLines: карточка запроса по размеру текста.
     * [mood] — настроение кошечки: за работой и с вопросом она висит под островом, иначе сидит внутри.
     * [tickerWidth] — сколько нужно ленте под её самую длинную строку; 0 — листать нечего.
     */
    public init(
        geometry: IslandGeometry, mode: IslandMode, isEarLive: Bool = false, approvalLines: Int = 1,
        mood: MascotMood = .idle, tickerWidth: CGFloat = 0, showsPreview: Bool = false
    ) {
        let bar = geometry.barHeight
        let ear = isEarLive ? liveEarWidth : earWidth
        let barWidth = isEarLive ? liveBarWidth : barWidth
        let isOpen = mode == .expanded || mode == .alert || mode == .approval
        let isBusy = mood == .working || mood == .attention
        let isDozing = !isOpen && mood == .sleeping
        let insideScale = min(maxInsideCatScale, (bar - 2 * insideCatPadding) / (catHeadAboveAnchor + catHeadBelowAnchor))
        let scale = isOpen ? openCatScale : (isBusy ? busyCatScale : insideScale)
        // Крыло — вплотную к вырезу и ровно под содержимое: скругление угла, лента, голова кошечки, если она внутри.
        // Висящей кошечке крыло не расширяют: лапками она держится за край ленты и выреза
        let corner = geometry.hasNotch ? compactRadius : bar / 2
        let ticker = min(max(tickerWidth, 0), maxTickerWidth)
        let headSlot = catHeadWidthUnits * insideScale + 2 * catSlotPadding
        let slot = isBusy ? 0 : headSlot + (isDozing ? sleepZRoomUnits * insideScale : 0)
        let wing = ticker + slot > 0 ? corner + ticker + slot + wingInnerPadding : 0
        // Голова внутри — посередине полосы по высоте, у выреза. Висит — правой лапкой у правого края ленты; ленты
        // нет — посередине под вырезом (без выреза — под левой частью полосы)
        let insideAnchor = CGPoint(x: corner + ticker + headSlot / 2, y: bar / 2 - (catHeadBelowAnchor - catHeadAboveAnchor) / 2 * insideScale)
        let pawReach = catPawHalfSpan * scale
        let hangingX = ticker > 0
            ? max(corner + pawReach, corner + ticker - pawReach)
            : (geometry.hasNotch ? wing + geometry.notchWidth / 2 : corner + pawReach)
        let wingAnchor = isBusy ? CGPoint(x: hangingX, y: bar) : insideAnchor
        let wingTicker = ticker > 0 ? CGRect(x: corner, y: 0, width: ticker, height: bar) : .zero
        hoverMargin = geometry.hasNotch || isOpen ? notchHoverMargin : 0
        contentTop = bar
        // Вырез — посередине экрана: крыло слева и ушко справа сдвигают середину острова на половину разницы
        offsetX = mode == .compact && geometry.hasNotch ? (ear - wing) / 2 : 0
        switch (mode, geometry.hasNotch) {
        case (.hidden, _):
            // Невидимый, но наведение на это место открывает остров: без выреза — полоса посередине сверху
            size = CGSize(width: geometry.hasNotch ? geometry.notchWidth : barHiddenWidth, height: bar)
            bottomRadius = compactRadius
            isVisible = false
            accessoryFrame = .zero
            leftWingWidth = 0
            tickerFrame = .zero
            mascotAnchor = CGPoint(x: size.width / 2, y: insideAnchor.y)
        case (.compact, true):
            size = CGSize(width: wing + geometry.notchWidth + ear, height: bar)
            bottomRadius = compactRadius
            isVisible = true
            accessoryFrame = CGRect(x: wing + geometry.notchWidth + earPadding, y: 0, width: ear - 2 * earPadding, height: bar)
            leftWingWidth = wing
            tickerFrame = wingTicker
            mascotAnchor = wingAnchor
        case (.compact, false):
            size = CGSize(width: wing + barWidth, height: bar)
            bottomRadius = bar / 2
            isVisible = true
            accessoryFrame = CGRect(x: wing + barPadding, y: 0, width: barWidth - 2 * barPadding, height: bar)
            leftWingWidth = wing
            tickerFrame = wingTicker
            mascotAnchor = wingAnchor
        case (.alert, _):
            size = CGSize(width: max(alertWidth, geometry.notchWidth + 2 * alertPadding), height: bar + alertContentHeight)
            bottomRadius = alertRadius
            isVisible = true
            accessoryFrame = CGRect(x: alertPadding, y: bar, width: size.width - 2 * alertPadding, height: alertContentHeight - catOverlap)
            leftWingWidth = 0
            tickerFrame = .zero
            mascotAnchor = CGPoint(x: cardPawInset + catPawHalfSpan * scale, y: size.height)
        case (.approval, _):
            let lines = CGFloat(min(max(approvalLines, 1), maxApprovalLines))
            let content = approvalBaseHeight + lines * approvalLineHeight
            size = CGSize(width: max(approvalWidth, geometry.notchWidth + 2 * alertPadding), height: bar + content)
            bottomRadius = alertRadius
            isVisible = true
            accessoryFrame = CGRect(x: alertPadding, y: bar + 4, width: size.width - 2 * alertPadding, height: content - catOverlap - 4)
            leftWingWidth = 0
            tickerFrame = .zero
            mascotAnchor = CGPoint(x: cardPawInset + catPawHalfSpan * scale, y: size.height)
        case (.expanded, _):
            let height = showsPreview ? previewContentHeight : expandedContentHeight
            size = CGSize(width: max(expandedWidth, geometry.notchWidth + 2 * earWidth), height: bar + height)
            bottomRadius = expandedRadius
            isVisible = true
            accessoryFrame = CGRect(
                x: expandedPadding,
                y: bar,
                width: size.width - 2 * expandedPadding,
                height: height - expandedPadding
            )
            leftWingWidth = 0
            tickerFrame = .zero
            mascotAnchor = CGPoint(x: cardPawInset + catPawHalfSpan * scale, y: size.height)
        }
        isMascotVisible = isVisible
        isMascotInside = !isOpen && !isBusy
        mascotScale = scale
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
        CGPoint(x: frame(centerX: centerX, top: top).minX + mascotAnchor.x, y: top - mascotAnchor.y - catEyesBelowEdge * mascotScale)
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

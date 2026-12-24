import CoreGraphics
import XCTest
@testable import WorkStationKit

// Кошечка в единицах макета от точки лапок (13, 2): лапки с подушечками — по 15,7 в стороны; голова с усами — по 11,7
// в стороны, кончики ушек — на 2 выше, подбородок — на 15,8 ниже
private let catPawHalfSpan: CGFloat = 15.7
private let catHeadHalfWidth: CGFloat = 11.7
private let catAnchorToEarTips: CGFloat = 2
private let catAnchorToChin: CGFloat = 15.8
// Лента под строку средней длины: «PAY-1301» и «Чек при частичной выдаче»
private let ticker: CGFloat = 120

final class IslandGeometryTests: XCTestCase {
    // MacBook Pro 16" в разрешении по умолчанию: экран 1728 pt, вырез 185 × 38
    private let notched = IslandGeometry(screenWidth: 1728, safeAreaTop: 38, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5, menuBarHeight: 38)
    private let external = IslandGeometry(screenWidth: 1920, safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil, menuBarHeight: 25)

    func testPreviewFitsPanelAndKeepsPointerInsideBelowSummary() {
        for screen in [notched, external] {
            let basic = IslandLayout(geometry: screen, mode: .expanded)
            let preview = IslandLayout(geometry: screen, mode: .expanded, showsPreview: true)
            XCTAssertEqual(preview.size.width, basic.size.width)
            XCTAssertGreaterThan(preview.accessoryFrame.height, basic.accessoryFrame.height)
            XCTAssertLessThanOrEqual(preview.mascotAnchor.y + catAnchorToChin * preview.mascotScale, islandPanelSize.height)
            let pointer = CGPoint(x: 500, y: 900 - preview.accessoryFrame.maxY)
            XCTAssertTrue(preview.hoverFrame(centerX: 500, top: 900).contains(pointer))
            XCTAssertFalse(basic.hoverFrame(centerX: 500, top: 900).contains(pointer))
            XCTAssertEqual(IslandLayout(geometry: screen, mode: .approval, showsPreview: true),
                           IslandLayout(geometry: screen, mode: .approval))
        }
    }

    func testMeasuresNotchBetweenMenuBarAreas() {
        XCTAssertTrue(notched.hasNotch)
        XCTAssertEqual(notched.notchWidth, 185)
        XCTAssertEqual(notched.barHeight, 38)
    }

    func testFallsBackToTypicalNotchWhenMacOSDoesNotReportAreas() {
        let unknown = IslandGeometry(screenWidth: 1728, safeAreaTop: 38, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil, menuBarHeight: 38)
        let broken = IslandGeometry(screenWidth: 1728, safeAreaTop: 38, auxiliaryLeftWidth: 900, auxiliaryRightWidth: 900, menuBarHeight: 38)

        XCTAssertEqual(unknown.notchWidth, 185)
        XCTAssertEqual(broken.notchWidth, 185)
    }

    func testScreenWithoutNotchGetsThinBarNoTallerThanMenuBar() {
        let narrowMenuBar = IslandGeometry(screenWidth: 1920, safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil, menuBarHeight: 22)
        // Строка меню прячется сама — высоты у неё нет, а остров всё равно нужен
        let hiddenMenuBar = IslandGeometry(screenWidth: 1920, safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil, menuBarHeight: 0)

        XCTAssertFalse(external.hasNotch)
        XCTAssertEqual(external.notchWidth, 0)
        XCTAssertEqual(external.barHeight, 24)
        XCTAssertEqual(narrowMenuBar.barHeight, 22)
        XCTAssertEqual(hiddenMenuBar.barHeight, 24)
    }

    func testHiddenIslandCoversOnlyTheNotchAndIsInvisible() {
        let layout = IslandLayout(geometry: notched, mode: .hidden)

        XCTAssertFalse(layout.isVisible)
        XCTAssertEqual(layout.size, CGSize(width: 185, height: 38))
    }

    func testCompactIslandTakesOnlyWhatCatNeedsLeftOfNotch() {
        let layout = IslandLayout(geometry: notched, mode: .compact)
        let working = IslandLayout(geometry: notched, mode: .compact, mood: .working)
        let frame = layout.frame(centerX: 864, top: 1117)

        XCTAssertTrue(layout.isVisible)
        XCTAssertEqual(layout.size.height, 38)
        // Слева от выреза — меню приложения: без ленты крыло — только под голову кошечки, а висит она под вырезом
        XCTAssertEqual(frame.minX, 864 - 185 / 2 - layout.leftWingWidth, accuracy: 0.001)
        XCTAssertLessThanOrEqual(layout.leftWingWidth, 60)
        XCTAssertEqual(working.leftWingWidth, 0)
        XCTAssertGreaterThan(frame.maxX, 864 + 185 / 2)
        // Под камерой ничего не рисуем: счётчики — правее выреза
        XCTAssertGreaterThanOrEqual(layout.accessoryFrame.minX, 185)
        XCTAssertLessThanOrEqual(layout.accessoryFrame.maxX, layout.size.width)
    }

    func testEarWidensWhileClaudeIsBusyButStaysRightOfNotch() {
        let quiet = IslandLayout(geometry: notched, mode: .compact)
        let live = IslandLayout(geometry: notched, mode: .compact, isEarLive: true)
        let liveBar = IslandLayout(geometry: external, mode: .compact, isEarLive: true)

        XCTAssertGreaterThan(live.size.width, quiet.size.width + 80)
        XCTAssertEqual(live.frame(centerX: 864, top: 1117).minX + live.leftWingWidth, 864 - 185 / 2, accuracy: 0.001)
        XCTAssertGreaterThan(live.accessoryFrame.width, 150)
        // Ушко растёт вправо, а кошечка остаётся на месте — слева от выреза
        XCTAssertEqual(live.mascotScreenCenter(centerX: 864, top: 1117).x, quiet.mascotScreenCenter(centerX: 864, top: 1117).x)
        XCTAssertLessThan(live.mascotScreenCenter(centerX: 864, top: 1117).x, 864 - 185 / 2)
        XCTAssertGreaterThan(liveBar.size.width, IslandLayout(geometry: external, mode: .compact).size.width)
        XCTAssertEqual(liveBar.frame(centerX: 960, top: 1080).midX, 960)
        // Раскрытому острову всё равно
        XCTAssertEqual(IslandLayout(geometry: notched, mode: .expanded, isEarLive: true), IslandLayout(geometry: notched, mode: .expanded))
    }

    func testEarIsLiveWhileClaudeWorksAsksOrJustFinished() {
        let now = Date()
        func focus(_ state: SessionState, minutesAgo: Double) -> ClaudeFocus {
            ClaudeFocus(state: state, project: nil, action: nil, turnStartedAt: nil, changedAt: now.addingTimeInterval(-minutesAgo * 60))
        }

        XCTAssertTrue(isIslandEarLive(focus(.working, minutesAgo: 25), now: now))
        XCTAssertTrue(isIslandEarLive(focus(.attention, minutesAgo: 5), now: now))
        XCTAssertTrue(isIslandEarLive(focus(.waiting, minutesAgo: 9), now: now))
        XCTAssertFalse(isIslandEarLive(focus(.waiting, minutesAgo: 10), now: now))
        XCTAssertFalse(isIslandEarLive(focus(.waiting, minutesAgo: 11), now: now))
        XCTAssertFalse(isIslandEarLive(nil, now: now))
    }

    func testWorkingCatWithoutTickerHangsRightUnderNotch() {
        let layout = IslandLayout(geometry: notched, mode: .compact, mood: .working)
        let frame = layout.frame(centerX: 864, top: 1117)
        let eyes = layout.mascotScreenCenter(centerX: 864, top: 1117)

        XCTAssertTrue(layout.isMascotVisible)
        XCTAssertFalse(layout.isMascotInside)
        // Слева ничего — вырез у левого края острова, кошечка держится за его нижний край посередине экрана
        XCTAssertEqual(frame.minX, 864 - 185 / 2, accuracy: 0.001)
        XCTAssertEqual(layout.mascotAnchor.y, layout.size.height)
        XCTAssertEqual(eyes.x, 864, accuracy: 0.001)
        XCTAssertLessThan(eyes.y, frame.minY)
    }

    func testWorkingCatHangsUnderTickerRightAtTheNotch() {
        let layout = IslandLayout(geometry: notched, mode: .compact, mood: .working, tickerWidth: ticker)
        let short = IslandLayout(geometry: notched, mode: .compact, mood: .working, tickerWidth: 50)
        let frame = layout.frame(centerX: 864, top: 1117)

        // Крыло — ровно под ленту, ни точки лишнего чёрного; вырез — посередине экрана
        XCTAssertEqual(layout.leftWingWidth, layout.tickerFrame.maxX + 4, accuracy: 0.001)
        XCTAssertEqual(frame.minX + layout.leftWingWidth, 864 - 185 / 2, accuracy: 0.001)
        // Висит под правым краем ленты, у самого выреза
        XCTAssertEqual(layout.mascotAnchor.y, 38)
        XCTAssertEqual(layout.mascotAnchor.x + catPawHalfSpan * layout.mascotScale, layout.tickerFrame.maxX, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(layout.mascotAnchor.x - catPawHalfSpan * layout.mascotScale, 0)
        // Лента короче размаха лапок — крыло не раздувается, правой лапкой кошечка держится за край выреза
        XCTAssertEqual(short.leftWingWidth, short.tickerFrame.maxX + 4, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(short.mascotAnchor.x - catPawHalfSpan * short.mascotScale, 0)
        XCTAssertLessThanOrEqual(short.mascotAnchor.x + catPawHalfSpan * short.mascotScale, short.leftWingWidth + 185)
    }

    func testWorkingCatGrowsAndAskingCatToo() {
        let resting = IslandLayout(geometry: notched, mode: .compact)
        let working = IslandLayout(geometry: notched, mode: .compact, mood: .working)
        let asking = IslandLayout(geometry: notched, mode: .compact, mood: .attention)

        XCTAssertGreaterThan(working.mascotScale, resting.mascotScale)
        XCTAssertEqual(asking.mascotScale, working.mascotScale)
        XCTAssertEqual(asking.mascotAnchor, working.mascotAnchor)
    }

    func testWaitingCatClimbsInsideTheIslandNextToNotch() {
        for (geometry, notchWidth) in [(notched, CGFloat(185)), (external, 0)] {
            for mood in [MascotMood.idle, .finished, .newMail, .problem, .tired] {
                let layout = IslandLayout(geometry: geometry, mode: .compact, mood: mood, tickerWidth: ticker)
                let bar = geometry.barHeight

                XCTAssertTrue(layout.isMascotInside, "\(mood)")
                XCTAssertTrue(layout.isMascotVisible, "\(mood)")
                // Вся голова — в полосе: ниже строки меню ничего
                XCTAssertGreaterThanOrEqual(layout.mascotAnchor.y - catAnchorToEarTips * layout.mascotScale, 0, "\(mood)")
                XCTAssertLessThanOrEqual(layout.mascotAnchor.y + catAnchorToChin * layout.mascotScale, bar, "\(mood)")
                // Между лентой и вырезом (без выреза — и счётчиками)
                XCTAssertGreaterThanOrEqual(layout.mascotAnchor.x - catHeadHalfWidth * layout.mascotScale, layout.tickerFrame.maxX, "\(mood)")
                XCTAssertLessThanOrEqual(layout.mascotAnchor.x + catHeadHalfWidth * layout.mascotScale, layout.leftWingWidth, "\(mood)")
                XCTAssertGreaterThanOrEqual(layout.accessoryFrame.minX, layout.leftWingWidth + notchWidth, "\(mood)")
            }
        }
    }

    func testTickerFitsItsTextHugsTheNotchAndStaysWhileCatSleeps() {
        let working = IslandLayout(geometry: notched, mode: .compact, mood: .working, tickerWidth: ticker)
        let quiet = IslandLayout(geometry: notched, mode: .compact, mood: .working)

        XCTAssertEqual(working.tickerFrame.width, ticker)
        XCTAssertEqual(working.tickerFrame.height, 38)
        XCTAssertEqual(quiet.tickerFrame, .zero)
        // Очень длинная строка — лента не шире предела, дальше текст обрезается
        let long = IslandLayout(geometry: notched, mode: .compact, tickerWidth: 900)
        XCTAssertLessThanOrEqual(long.tickerFrame.width, 150)
        // Уснула — лента остаётся, кошечка дремлет рядом с ней
        let asleep = IslandLayout(geometry: notched, mode: .compact, mood: .sleeping, tickerWidth: ticker)
        XCTAssertEqual(asleep.tickerFrame.width, ticker)
        XCTAssertTrue(asleep.isMascotVisible)
        XCTAssertGreaterThanOrEqual(asleep.mascotAnchor.x - catHeadHalfWidth * asleep.mascotScale, asleep.tickerFrame.maxX)
        // У раскрытого острова ленты нет — там сводка
        XCTAssertEqual(IslandLayout(geometry: notched, mode: .expanded, tickerWidth: ticker).tickerFrame, .zero)
    }

    func testEveryIslandFitsItsPanel() {
        // Панель — по центру верха экрана; тонкий остров с работающей кошечкой и живым ушком — шире всех
        let wideNotch = IslandGeometry(screenWidth: 1728, safeAreaTop: 38, auxiliaryLeftWidth: 750, auxiliaryRightWidth: 750, menuBarHeight: 38)
        for geometry in [notched, wideNotch, external] {
            for mode in [IslandMode.compact, .expanded, .alert, .approval] {
                for mood in [MascotMood.working, .idle] {
                    let layout = IslandLayout(geometry: geometry, mode: mode, isEarLive: true, approvalLines: 8, mood: mood, tickerWidth: ticker)
                    let frame = layout.frame(centerX: islandPanelSize.width / 2, top: islandPanelSize.height)

                    XCTAssertGreaterThanOrEqual(frame.minX, 0, "\(mode) \(mood)")
                    XCTAssertLessThanOrEqual(frame.maxX, islandPanelSize.width, "\(mode) \(mood)")
                }
            }
        }
    }

    func testSleepingCatDozesInsideTheIslandWithRoomForItsZs() {
        // «z» всплывают справа от головы, до 31 единицы макета (от точки лапок — 18), голова во сне опущена на 1,4
        let zReach: CGFloat = 18
        let headDrop: CGFloat = 1.4
        for geometry in [notched, external] {
            let awake = IslandLayout(geometry: geometry, mode: .compact)
            let asleep = IslandLayout(geometry: geometry, mode: .compact, mood: .sleeping)

            XCTAssertTrue(asleep.isMascotVisible)
            XCTAssertTrue(asleep.isMascotInside)
            XCTAssertEqual(asleep.mascotScale, awake.mascotScale)
            XCTAssertEqual(asleep.mascotAnchor, awake.mascotAnchor)
            // Опущенная во сне голова — всё ещё в полосе, «z» — в крыле, а не под вырезом
            XCTAssertLessThanOrEqual(asleep.mascotAnchor.y + (catAnchorToChin + headDrop) * asleep.mascotScale, geometry.barHeight)
            XCTAssertLessThanOrEqual(asleep.mascotAnchor.x + zReach * asleep.mascotScale, asleep.leftWingWidth)
            XCTAssertGreaterThan(asleep.leftWingWidth, awake.leftWingWidth)
        }
    }

    func testCatRidesLeftPartOfOpenCardsAndIsBiggestThere() {
        let working = IslandLayout(geometry: notched, mode: .compact, mood: .working)
        for mode in [IslandMode.expanded, .alert, .approval] {
            let layout = IslandLayout(geometry: notched, mode: mode, mood: .sleeping)

            XCTAssertTrue(layout.isMascotVisible, "\(mode)")
            XCTAssertEqual(layout.mascotAnchor.y, layout.size.height, "\(mode)")
            XCTAssertLessThan(layout.mascotAnchor.x, layout.size.width / 2, "\(mode)")
            XCTAssertGreaterThanOrEqual(layout.mascotAnchor.x - catPawHalfSpan * layout.mascotScale, 0, "\(mode)")
            XCTAssertGreaterThanOrEqual(layout.mascotScale, working.mascotScale, "\(mode)")
        }
    }

    func testExpandedIslandShowsSummaryBelowTheNotch() {
        let compact = IslandLayout(geometry: notched, mode: .compact)
        let layout = IslandLayout(geometry: notched, mode: .expanded)

        XCTAssertEqual(layout.contentTop, 38)
        XCTAssertGreaterThan(layout.size.width, compact.size.width)
        XCTAssertGreaterThan(layout.size.height, 38 + 100)
        XCTAssertGreaterThanOrEqual(layout.accessoryFrame.minY, layout.contentTop)
        XCTAssertGreaterThan(layout.accessoryFrame.width, 300)
        // Кошечка висит под раскрытым островом и чуть крупнее
        XCTAssertEqual(layout.mascotAnchor.y, layout.size.height)
        XCTAssertGreaterThanOrEqual(layout.mascotScale, compact.mascotScale)
    }

    func testBarWithoutNotchHangsWorkingCatFromItsLeftPart() {
        let layout = IslandLayout(geometry: external, mode: .compact, mood: .working)

        XCTAssertEqual(layout.size.height, 24)
        XCTAssertEqual(layout.mascotAnchor.y, 24)
        XCTAssertGreaterThanOrEqual(layout.mascotAnchor.x - catPawHalfSpan * layout.mascotScale, 0)
        XCTAssertLessThanOrEqual(layout.mascotAnchor.x + catPawHalfSpan * layout.mascotScale, layout.size.width)
        XCTAssertLessThanOrEqual(layout.accessoryFrame.maxX, layout.size.width)
        // Без выреза полоса не должна перехватывать щелчки по окну прямо под строкой меню
        XCTAssertEqual(layout.hoverMargin, 0)
    }

    func testFramesAreAnchoredToTopCenterOfScreen() {
        let layout = IslandLayout(geometry: notched, mode: .expanded)

        let frame = layout.frame(centerX: 864, top: 1117)
        let mascot = layout.mascotScreenCenter(centerX: 864, top: 1117)

        XCTAssertEqual(frame.midX, 864)
        XCTAssertEqual(frame.maxY, 1117)
        // Кошечка держится за левую часть раскрытого острова
        XCTAssertLessThan(mascot.x, 864)
        XCTAssertGreaterThan(mascot.x, frame.minX)
        XCTAssertLessThan(mascot.y, frame.minY)
        XCTAssertTrue(layout.hoverFrame(centerX: 864, top: 1117).contains(frame))
        XCTAssertEqual(IslandLayout(geometry: notched, mode: .hidden).frame(centerX: 864, top: 1117).midX, 864)
        XCTAssertEqual(IslandLayout(geometry: external, mode: .compact).frame(centerX: 960, top: 1080).midX, 960)
    }

    func testPicksScreenForEachDisplayChoice() {
        let screens = [
            IslandScreenCandidate(hasNotch: false, containsPointer: false),
            IslandScreenCandidate(hasNotch: true, containsPointer: false),
            IslandScreenCandidate(hasNotch: false, containsPointer: true),
        ]

        XCTAssertEqual(islandScreenIndex(.notch, screens: screens), 1)
        XCTAssertEqual(islandScreenIndex(.menuBar, screens: screens), 0)
        XCTAssertEqual(islandScreenIndex(.pointer, screens: screens), 2)
    }

    func testFallsBackToMenuBarScreenWhenLidIsClosed() {
        let screens = [IslandScreenCandidate(hasNotch: false, containsPointer: false)]

        XCTAssertEqual(islandScreenIndex(.notch, screens: screens), 0)
        XCTAssertEqual(islandScreenIndex(.pointer, screens: screens), 0)
        XCTAssertNil(islandScreenIndex(.notch, screens: []))
    }

    func testPointerPushedToTopEdgeIsOverIsland() {
        // На верхнем ряду пикселей NSEvent.mouseLocation.y равен верхнему краю экрана — туда курсор и «докидывают»
        for (geometry, centerX, top) in [(notched, CGFloat(864), CGFloat(1117)), (external, 960, 1080)] {
            for mode in [IslandMode.hidden, .compact, .expanded] {
                let layout = IslandLayout(geometry: geometry, mode: mode)
                let frame = layout.frame(centerX: centerX, top: top)
                XCTAssertTrue(layout.hoverFrame(centerX: centerX, top: top).contains(CGPoint(x: frame.midX, y: top)), "\(mode)")
            }
        }
    }

    func testBarWithoutNotchDoesNotCatchClicksBelowIt() {
        let layout = IslandLayout(geometry: external, mode: .compact)
        let frame = layout.frame(centerX: 960, top: 1080)

        XCTAssertFalse(layout.hoverFrame(centerX: 960, top: 1080).contains(CGPoint(x: frame.midX, y: frame.minY - 1)))
    }

    func testScreenContainsPointerOnItsEdges() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)

        XCTAssertTrue(screenContains(screen, CGPoint(x: 864, y: 1117)))
        XCTAssertTrue(screenContains(screen, CGPoint(x: 1728, y: 500)))
        XCTAssertFalse(screenContains(screen, CGPoint(x: 864, y: 1118)))
    }

    func testCountersKeepRoomWhenNotchWidthIsGuessed() {
        let guessed = IslandGeometry(screenWidth: 1512, safeAreaTop: 32, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil, menuBarHeight: 0)
        let layout = IslandLayout(geometry: guessed, mode: .compact)

        XCTAssertEqual(guessed.barHeight, 32)
        XCTAssertGreaterThan(layout.accessoryFrame.width, 40)
    }

    func testPollsOftenOnlyWhenSomethingHappens() {
        XCTAssertEqual(islandPollInterval(mode: .expanded, isPointerNear: false, mascotFrameInterval: nil), 1.0 / 30)
        XCTAssertEqual(islandPollInterval(mode: .compact, isPointerNear: true, mascotFrameInterval: nil), 1.0 / 30)
        XCTAssertEqual(islandPollInterval(mode: .compact, isPointerNear: false, mascotFrameInterval: 1.0 / 12), 1.0 / 12)
        XCTAssertEqual(islandPollInterval(mode: .compact, isPointerNear: true, mascotFrameInterval: 1.0 / 12), 1.0 / 30)
        XCTAssertEqual(islandPollInterval(mode: .compact, isPointerNear: false, mascotFrameInterval: nil), 1.0 / 6)
        // Никого за Mac — только заметить, что человек вернулся
        XCTAssertEqual(islandPollInterval(mode: .hidden, isPointerNear: true, mascotFrameInterval: 1.0 / 30), 1)
    }
}

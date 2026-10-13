import CoreGraphics
import XCTest
@testable import WorkStationKit

final class IslandGeometryTests: XCTestCase {
    // MacBook Pro 16" в разрешении по умолчанию: экран 1728 pt, вырез 185 × 38
    private let notched = IslandGeometry(screenWidth: 1728, safeAreaTop: 38, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5, menuBarHeight: 38)
    private let external = IslandGeometry(screenWidth: 1920, safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil, menuBarHeight: 25)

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

    func testCompactIslandGrowsOnlyToTheRightLeavingAppMenusFree() {
        let layout = IslandLayout(geometry: notched, mode: .compact)
        let frame = layout.frame(centerX: 864, top: 1117)

        XCTAssertTrue(layout.isVisible)
        XCTAssertEqual(layout.size.height, 38)
        // Слева от выреза — меню приложения: остров начинается ровно у левого края выреза
        XCTAssertEqual(frame.minX, 864 - 185 / 2)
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
        XCTAssertEqual(live.frame(centerX: 864, top: 1117).minX, 864 - 185 / 2)
        XCTAssertGreaterThan(live.accessoryFrame.width, 150)
        XCTAssertEqual(live.mascotScreenCenter(centerX: 864, top: 1117).x, 864)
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

    func testCatHangsUnderNotchInScreenCenter() {
        let layout = IslandLayout(geometry: notched, mode: .compact)
        let frame = layout.frame(centerX: 864, top: 1117)
        let eyes = layout.mascotScreenCenter(centerX: 864, top: 1117)

        XCTAssertEqual(frame.minX + layout.mascotAnchor.x, 864)
        XCTAssertEqual(layout.mascotAnchor.y, layout.size.height)
        XCTAssertEqual(eyes.x, 864)
        XCTAssertLessThan(eyes.y, frame.minY)
        XCTAssertGreaterThan(layout.mascotScale, 1)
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

    func testBarWithoutNotchHangsCatBelowCounters() {
        let layout = IslandLayout(geometry: external, mode: .compact)

        XCTAssertEqual(layout.size.height, 24)
        XCTAssertEqual(layout.mascotAnchor, CGPoint(x: layout.size.width / 2, y: 24))
        XCTAssertGreaterThanOrEqual(layout.accessoryFrame.minX, 0)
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
        XCTAssertEqual(mascot.x, 864)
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

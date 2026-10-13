import XCTest
@testable import WorkStationKit

final class IslandPresenceTests: XCTestCase {

    func testAppearsCompactOnceEnabledAndSomeoneIsAtTheMac() {
        XCTAssertEqual(IslandPresence.hidden.mode, .hidden)
        XCTAssertEqual(IslandPresence.hidden.next(input(at: 0)).mode, .compact)
    }

    func testStaysHiddenWhenTurnedOffEvenIfItWasOpen() {
        let expanded = open(at: 0)

        XCTAssertEqual(expanded.next(input(at: 1, isEnabled: false, isPointerInside: true)).mode, .hidden)
    }

    func testHidesWhileNobodyIsAtTheMacAndComesBack() {
        let away = open(at: 0).next(input(at: 1, isUserAway: true, isPointerInside: true))

        XCTAssertEqual(away.mode, .hidden)
        XCTAssertEqual(away.next(input(at: 2)).mode, .compact)
    }

    func testHoverOpensOnlyAfterShortDelay() {
        let compact = IslandPresence.hidden.next(input(at: 0))

        let hovering = compact.next(input(at: 1, isPointerInside: true)).next(input(at: 1.1, isPointerInside: true))
        let opened = hovering.next(input(at: 1.3, isPointerInside: true))

        XCTAssertEqual(hovering.mode, .compact)
        XCTAssertEqual(opened.mode, .expanded)
    }

    func testPassingPointerDoesNotOpenIsland() {
        let compact = IslandPresence.hidden.next(input(at: 0))

        let passed = compact
            .next(input(at: 1, isPointerInside: true))
            .next(input(at: 1.1))
            .next(input(at: 1.3, isPointerInside: true))

        // Задержка считается с нового входа, а не с первого
        XCTAssertEqual(passed.mode, .compact)
    }

    func testClickOpensCompactIslandRightAway() {
        let compact = IslandPresence.hidden.next(input(at: 0))

        XCTAssertEqual(compact.expandedByClick().mode, .expanded)
        XCTAssertEqual(IslandPresence.hidden.expandedByClick().mode, .hidden)
    }

    func testFoldsShortlyAfterPointerLeaves() {
        let expanded = open(at: 0)

        let justLeft = expanded.next(input(at: 1))
        let folded = justLeft.next(input(at: 1.6))

        XCTAssertEqual(justLeft.mode, .expanded)
        XCTAssertEqual(folded.mode, .compact)
    }

    func testComingBackWithinGraceKeepsItOpen() {
        let expanded = open(at: 0)

        let stayed = expanded
            .next(input(at: 1))
            .next(input(at: 1.2, isPointerInside: true))
            .next(input(at: 1.5))
            .next(input(at: 1.8))

        XCTAssertEqual(stayed.mode, .expanded)
    }

    private func open(at time: TimeInterval) -> IslandPresence {
        let presence = IslandPresence.hidden.next(input(at: time)).expandedByClick()
        XCTAssertEqual(presence.mode, .expanded)
        return presence
    }

    private func input(at time: TimeInterval, isEnabled: Bool = true, isUserAway: Bool = false, isPointerInside: Bool = false) -> IslandInput {
        IslandInput(isEnabled: isEnabled, isUserAway: isUserAway, isPointerInside: isPointerInside, now: time)
    }
}

import XCTest
@testable import WorkStationKit

final class ClaudeCardTests: XCTestCase {
    private let card = ClaudeCard(left: 32, width: 536, palette: LcdPalette())

    func testFitsInQuarterOfScreenSoTasksKeepMostOfEveryPage() {
        XCTAssertLessThanOrEqual(card.height(sampleClaudeStatus(incident: "Elevated errors on Claude Code")), 1024 / 4)
    }

    func testKeepsGaugeRowWhileAnyGaugeHasData() {
        let full = sampleClaudeStatus()
        let contextOnly = ClaudeStatus(activity: full.activity, fiveHourLimit: nil, weeklyLimit: nil, context: full.context, service: full.service)
        let empty = ClaudeStatus(activity: nil, fiveHourLimit: nil, weeklyLimit: nil, context: nil, service: nil)

        XCTAssertEqual(card.height(contextOnly), card.height(full))
        XCTAssertLessThan(card.height(empty), card.height(contextOnly))
        XCTAssertGreaterThan(card.height(empty), 0)
    }

    func testGrowsByIncidentNote() {
        XCTAssertGreaterThan(card.height(sampleClaudeStatus(incident: "Elevated errors")), card.height(sampleClaudeStatus()))
    }
}

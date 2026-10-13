import XCTest
@testable import WorkStationKit

final class MascotMoodTests: XCTestCase {
    private let accent = Rgb(hex: 0x9FC5FF)

    func testIdleWhenNothingHappens() {
        XCTAssertEqual(mood(claude: nil), .idle)
        XCTAssertEqual(mood(claude: status(.waiting)), .idle)
    }

    func testWorksAlongWithClaude() {
        XCTAssertEqual(mood(claude: status(.working)), .working)
    }

    func testPermissionRequestBeatsEverythingElse() {
        let events = MascotEvents.none
            .noting(claudeState: .working, now: 0)
            .noting(claudeState: .waiting, now: 1)
            .notingNewMail(now: 1)

        XCTAssertEqual(mood(claude: status(.attention), events: events, now: 2), .attention)
    }

    func testCelebratesWhenClaudeFinishesThenCalmsDown() {
        let events = MascotEvents.none
            .noting(claudeState: .working, now: 0)
            .noting(claudeState: .waiting, now: 10)

        XCTAssertEqual(mood(claude: status(.waiting), events: events, now: 12), .finished)
        XCTAssertEqual(mood(claude: status(.waiting), events: events, now: 15), .idle)
    }

    func testClosedSessionOrStillWaitingIsNotFinished() {
        let closed = MascotEvents.none.noting(claudeState: .working, now: 0).noting(claudeState: nil, now: 1)
        let stillWaiting = MascotEvents.none.noting(claudeState: .waiting, now: 0).noting(claudeState: .waiting, now: 1)

        XCTAssertNil(closed.finishedAt)
        XCTAssertNil(stillWaiting.finishedAt)
    }

    func testReactsToNewMailForAMoment() {
        let events = MascotEvents.none.notingNewMail(now: 10)

        XCTAssertEqual(mood(claude: status(.working), events: events, now: 11), .newMail)
        XCTAssertEqual(mood(claude: status(.working), events: events, now: 15), .working)
    }

    func testFinishedBeatsNewMail() {
        let events = MascotEvents.none
            .noting(claudeState: .working, now: 0)
            .noting(claudeState: .waiting, now: 10)
            .notingNewMail(now: 10)

        XCTAssertEqual(mood(claude: status(.waiting), events: events, now: 11), .finished)
    }

    func testShowsProblemWhenLoginOrTokenIsNeeded() {
        var agent = AgentStatus(board: .tokenRejected, mail: .notConnected)
        XCTAssertEqual(mood(claude: status(.working, fiveHour: 95), agent: agent), .problem)

        agent = AgentStatus(board: .loading, mail: .status(.loginRequired))
        XCTAssertEqual(mood(claude: nil, agent: agent), .problem)
    }

    func testTiredWhenFiveHourLimitIsNearlyUsed() {
        XCTAssertEqual(mood(claude: status(.working, fiveHour: 90)), .tired)
        XCTAssertEqual(mood(claude: status(.working, fiveHour: 89)), .working)
    }

    func testStyleMatchesMood() {
        let attention = MascotStyle(mood: .attention, idleColor: accent)
        let finished = MascotStyle(mood: .finished, idleColor: accent)
        let idle = MascotStyle(mood: .idle, idleColor: accent)

        XCTAssertEqual(attention.eyes, .wide)
        XCTAssertEqual(attention.badge, .exclamation)
        XCTAssertEqual(finished.eyes, .happy)
        XCTAssertEqual(idle.color, accent)
        XCTAssertNil(idle.badge)
        XCTAssertEqual(MascotStyle(mood: .working, idleColor: accent).badge, .dots)
        XCTAssertEqual(MascotStyle(mood: .newMail, idleColor: accent).badge, .envelope)
        XCTAssertEqual(MascotStyle(mood: .problem, idleColor: accent).eyes, .flat)
        XCTAssertEqual(MascotStyle(mood: .tired, idleColor: accent).eyes, .tired)
    }

    func testEveryMoodHasItsOwnLook() {
        let styles = MascotMood.allCases.map { MascotStyle(mood: $0, idleColor: accent) }

        XCTAssertEqual(Set(styles.map(\.color)).count + 1, MascotMood.allCases.count, "у почты — цвет компании, как в покое")
    }

    private func mood(
        claude: ClaudeStatus?,
        agent: AgentStatus = AgentStatus(board: .loading, mail: .notConnected),
        events: MascotEvents = .none,
        now: TimeInterval = 100
    ) -> MascotMood {
        mascotMood(claude: claude, status: agent, events: events, now: now)
    }

    private func status(_ state: SessionState, fiveHour: Int? = nil) -> ClaudeStatus {
        ClaudeStatus(
            activity: ClaudeActivity(state: state, project: "app", otherSessions: 0),
            fiveHourLimit: fiveHour.map { UsageLimit(usedPercent: $0, resetsAt: Date()) },
            weeklyLimit: nil,
            context: nil,
            service: nil
        )
    }
}

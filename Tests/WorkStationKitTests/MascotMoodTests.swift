import XCTest
@testable import WorkStationKit

final class MascotMoodTests: XCTestCase {

    func testIdleWhenNothingHappens() {
        XCTAssertEqual(mood(claude: nil), .idle)
        XCTAssertEqual(mood(claude: status(.waiting)), .idle)
    }

    func testWorksAlongWithClaude() {
        XCTAssertEqual(mood(claude: status(.working)), .working)
    }

    func testWorksWhenAnySessionWorksEvenIfAnotherWaits() {
        let busy = ClaudeStatus(
            activity: ClaudeActivity(state: .waiting, project: "old", otherSessions: 1, focus: ClaudeFocus(
                state: .working, project: "app", action: nil, turnStartedAt: nil, changedAt: Date()
            )),
            fiveHourLimit: nil, weeklyLimit: nil, context: nil, service: nil
        )

        XCTAssertEqual(mood(claude: busy), .working)
    }

    func testWaitsWideEyedWhileIslandAsksForPermission() {
        // Пока хук ждёт ответа в острове, терминал молчит и файлы сессии ещё говорят «работает»
        XCTAssertEqual(mascotMood(claude: status(.working), status: AgentStatus(), events: .none, now: 1, isApprovalPending: true), .attention)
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

    func testOneSessionFinishingWhileAnotherWorksIsFinished() {
        // Сессия A закончила, B работает: состояние острова — всё ещё «работает», но ход A кончился
        let (watch, didFinish) = FinishWatch.initial.observing(nil).watch.observing(Date(timeIntervalSince1970: 100))
        let events = MascotEvents.none.noting(claudeState: .working, now: 0).noting(claudeState: .working, didFinish: didFinish, now: 5)

        XCTAssertTrue(didFinish)
        XCTAssertEqual(events.finishedAt, 5)
        XCTAssertFalse(watch.observing(Date(timeIntervalSince1970: 100)).didFinish)
    }

    func testFinishesSeenBeforeLaunchAreNotCelebrated() {
        let first = FinishWatch.initial.observing(Date(timeIntervalSince1970: 100))

        XCTAssertFalse(first.didFinish)
        XCTAssertTrue(first.watch.observing(Date(timeIntervalSince1970: 200)).didFinish)
        XCTAssertFalse(first.watch.observing(Date(timeIntervalSince1970: 50)).didFinish)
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

    func testShowsProblemWhenLoginOrTokenIsNeededButWorkComesFirst() {
        let rejected = AgentStatus(board: .tokenRejected, mail: .notConnected)
        let loginNeeded = AgentStatus(board: .loading, mail: .status(.loginRequired))

        XCTAssertEqual(mood(claude: status(.waiting), agent: rejected), .problem)
        XCTAssertEqual(mood(claude: nil, agent: loginNeeded), .problem)
        // Как в макете: «Работает» важнее остального, кроме уведомлений
        XCTAssertEqual(mood(claude: status(.working), agent: rejected), .working)
    }

    func testTiredWhenContextOrLimitIsNearlyUsed() {
        XCTAssertEqual(mood(claude: status(.waiting, context: 85)), .tired)
        XCTAssertEqual(mood(claude: status(.waiting, fiveHour: 90)), .tired)
        XCTAssertEqual(mood(claude: status(.waiting, context: 84, fiveHour: 89)), .idle)
        XCTAssertEqual(mood(claude: status(.working, context: 95)), .working)
    }

    func testFallsAsleepAfterFiveQuietMinutesAndWakesUp() {
        let quiet = MascotEvents.none.noting(claudeState: .waiting, now: 0)
        let mail = quiet.notingNewMail(now: 500)

        XCTAssertEqual(mood(claude: status(.waiting), events: quiet, now: 299), .idle)
        XCTAssertEqual(mood(claude: status(.waiting), events: quiet, now: 300), .sleeping)
        XCTAssertEqual(mood(claude: status(.working), events: quiet.noting(claudeState: .working, now: 400), now: 400), .working)
        XCTAssertEqual(mood(claude: status(.waiting), events: mail, now: 700), .idle)
        XCTAssertEqual(mood(claude: status(.waiting), events: mail, now: 800), .sleeping)
    }

    func testFallsAsleepEvenWhenTiredOrWaitingForLoginButNotWhileWorking() {
        let quiet = MascotEvents.none.noting(claudeState: .waiting, now: 0)
        let rejected = AgentStatus(board: .tokenRejected, mail: .notConnected)

        // Сессия закончилась на 90% контекста — клевать носом часами незачем
        XCTAssertEqual(mood(claude: status(.waiting, context: 90), events: quiet, now: 299), .tired)
        XCTAssertEqual(mood(claude: status(.waiting, context: 90), events: quiet, now: 300), .sleeping)
        XCTAssertEqual(mood(claude: status(.waiting), agent: rejected, events: quiet, now: 300), .sleeping)
        XCTAssertEqual(mood(claude: status(.working, context: 90), events: quiet, now: 3000), .working)
    }

    func testSleepsWithoutClaudeSessionsTooButNotBeforeAnythingIsKnown() {
        XCTAssertEqual(mood(claude: nil, events: MascotEvents.none.noting(claudeState: nil, now: 0), now: 301), .sleeping)
        XCTAssertEqual(mood(claude: nil, events: .none, now: 10_000), .idle)
    }

    private func mood(
        claude: ClaudeStatus?,
        agent: AgentStatus = AgentStatus(board: .loading, mail: .notConnected),
        events: MascotEvents = .none,
        now: TimeInterval = 100
    ) -> MascotMood {
        mascotMood(claude: claude, status: agent, events: events, now: now)
    }

    private func status(_ state: SessionState, context: Int? = nil, fiveHour: Int? = nil) -> ClaudeStatus {
        ClaudeStatus(
            activity: ClaudeActivity(state: state, project: "app", otherSessions: 0),
            fiveHourLimit: fiveHour.map { UsageLimit(usedPercent: $0, resetsAt: Date()) },
            weeklyLimit: nil,
            context: context.map { ContextUsage(usedPercent: $0, model: nil) },
            service: nil
        )
    }
}

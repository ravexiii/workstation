import CoreGraphics
import XCTest
@testable import WorkStationKit

final class IslandAlertTests: XCTestCase {
    private let all = Set(IslandAlertKind.allCases)

    // MARK: - Какое оповещение сейчас

    func testPermissionRequestOpensForAWhileThenLeavesItToMascot() {
        let events = MascotEvents.none.noting(claudeState: .working, now: 0).noting(claudeState: .attention, now: 10)

        XCTAssertEqual(freshIslandAlerts(events: events, kinds: all, now: 11).first, IslandAlert(kind: .permission, startedAt: 10))
        // Запрос висит дальше, но остров уже свернулся: оранжевый маскот напоминает сам
        XCTAssertNil(freshIslandAlerts(events: events, kinds: all, now: 26).first)
    }

    func testStillWaitingPermissionKeepsItsStartTime() {
        let events = MascotEvents.none
            .noting(claudeState: .attention, now: 10)
            .noting(claudeState: .attention, now: 15)

        XCTAssertEqual(events.attentionAt, 10)
    }

    func testNewPermissionRequestIsNewAlert() {
        let events = MascotEvents.none
            .noting(claudeState: .attention, now: 10)
            .noting(claudeState: .working, now: 12)
            .noting(claudeState: .attention, now: 40)

        XCTAssertEqual(freshIslandAlerts(events: events, kinds: all, now: 41).first, IslandAlert(kind: .permission, startedAt: 40))
    }

    func testFinishedAndNewMailOpenBriefly() {
        let finished = MascotEvents.none.noting(claudeState: .working, now: 0).noting(claudeState: .waiting, now: 10)
        let mail = MascotEvents.none.notingNewMail(now: 10)

        XCTAssertEqual(freshIslandAlerts(events: finished, kinds: all, now: 14).first, IslandAlert(kind: .finished, startedAt: 10))
        XCTAssertNil(freshIslandAlerts(events: finished, kinds: all, now: 16).first)
        XCTAssertEqual(freshIslandAlerts(events: mail, kinds: all, now: 15).first, IslandAlert(kind: .newMail, startedAt: 10))
        XCTAssertNil(freshIslandAlerts(events: mail, kinds: all, now: 17).first)
    }

    func testMostUrgentAlertWins() {
        let events = MascotEvents.none
            .noting(claudeState: .working, now: 0)
            .noting(claudeState: .waiting, now: 10)
            .notingNewMail(now: 10)

        XCTAssertEqual(freshIslandAlerts(events: events, kinds: all, now: 11).first?.kind, .finished)
        XCTAssertEqual(freshIslandAlerts(events: events.noting(claudeState: .attention, now: 11), kinds: all, now: 11).first?.kind, .permission)
    }

    func testAlertsTurnedOffInSettingsDoNotOpen() {
        let events = MascotEvents.none.notingNewMail(now: 10)

        XCTAssertNil(freshIslandAlerts(events: events, kinds: [.permission, .finished], now: 11).first)
    }

    // MARK: - Остров и оповещения

    func testAlertOpensCompactIsland() {
        let alert = IslandAlert(kind: .newMail, startedAt: 5)
        let presence = compact().next(input(at: 5, alert: alert))

        XCTAssertEqual(presence.mode, .alert)
        XCTAssertEqual(presence.alert, alert)
    }

    func testMailPreviewDoesNotReplayNotificationAfterPointerLeaves() {
        let mail = IslandAlert(kind: .newMail, startedAt: 1)
        let alert = compact().next(input(at: 1, alert: mail))
        let preview = alert.dismissingAlert().expandedByClick()
        XCTAssertEqual(preview.mode, .expanded)
        XCTAssertNil(preview.alert)
        let leaving = preview.next(input(at: 2, alert: mail))
        let closed = leaving.next(input(at: 3, alert: mail))
        XCTAssertEqual(closed.next(input(at: 4, alert: mail)).mode, .compact)
    }

    func testAlertDoesNotInterruptOpenSummary() {
        let expanded = compact().expandedByClick()

        XCTAssertEqual(expanded.next(input(at: 5, isPointerInside: true, alert: IslandAlert(kind: .finished, startedAt: 5))).mode, .expanded)
    }

    func testAlertGoneFoldsIslandOrLeavesSummaryUnderPointer() {
        let shown = compact().next(input(at: 5, alert: IslandAlert(kind: .finished, startedAt: 5)))

        XCTAssertEqual(shown.next(input(at: 11)).mode, .compact)
        XCTAssertEqual(shown.next(input(at: 11, isPointerInside: true)).mode, .expanded)
        XCTAssertNil(shown.next(input(at: 11)).alert)
    }

    func testDismissedAlertDoesNotComeBackButNextOneDoes() {
        let alert = IslandAlert(kind: .permission, startedAt: 5)
        let dismissed = compact().next(input(at: 5, alert: alert)).dismissingAlert()

        XCTAssertEqual(dismissed.mode, .compact)
        XCTAssertEqual(dismissed.next(input(at: 6, alert: alert)).mode, .compact)
        XCTAssertEqual(dismissed.next(input(at: 40, alert: IslandAlert(kind: .permission, startedAt: 40))).mode, .alert)
    }

    func testOnlyPermissionRequestShowsWhileNobodyIsAtTheMac() {
        let away = compact().next(input(at: 1, isUserAway: true))

        XCTAssertEqual(away.next(input(at: 2, isUserAway: true, alert: IslandAlert(kind: .permission, startedAt: 2))).mode, .alert)
        XCTAssertEqual(away.next(input(at: 2, isUserAway: true, alert: IslandAlert(kind: .newMail, startedAt: 2))).mode, .hidden)
    }

    func testYieldsTakenNotchAndShowsOnlyPermissionRequests() {
        let yielding = compact().next(taken(at: 1))

        XCTAssertEqual(yielding.mode, .hidden)
        // Наведение — чужому острову: наш не раскрывается
        XCTAssertEqual(yielding.next(taken(at: 2, isPointerInside: true)).next(taken(at: 3, isPointerInside: true)).mode, .hidden)
        XCTAssertEqual(yielding.next(taken(at: 4, alert: IslandAlert(kind: .newMail, startedAt: 4))).mode, .hidden)
        XCTAssertEqual(yielding.next(taken(at: 4, alert: IslandAlert(kind: .finished, startedAt: 4))).mode, .hidden)
        let asking = yielding.next(taken(at: 5, alert: IslandAlert(kind: .permission, startedAt: 5)))
        XCTAssertEqual(asking.mode, .alert)
        // Спросили — и снова спрятался
        XCTAssertEqual(asking.next(taken(at: 30)).mode, .hidden)
        XCTAssertEqual(yielding.next(IslandInput(isEnabled: true, isUserAway: false, isPointerInside: false, now: 6, hasApproval: true, isNotchTaken: true)).mode, .approval)
        // Вырез освободился — остров вернулся
        XCTAssertEqual(yielding.next(input(at: 7)).mode, .compact)
    }

    func testTurnedOffIslandShowsNoAlerts() {
        let alert = IslandAlert(kind: .permission, startedAt: 2)

        XCTAssertEqual(compact().next(IslandInput(isEnabled: false, isUserAway: false, isPointerInside: false, now: 2, alerts: [alert])).mode, .hidden)
    }

    func testDismissedAlertDoesNotHideNextFreshOne() {
        let permission = IslandAlert(kind: .permission, startedAt: 5)
        let mail = IslandAlert(kind: .newMail, startedAt: 5)
        let dismissed = compact().next(alerts([permission, mail], at: 5)).dismissingAlert()

        let next = dismissed.next(alerts([permission, mail], at: 6))

        XCTAssertEqual(next.mode, .alert)
        XCTAssertEqual(next.alert, mail)
    }

    func testEveryDismissedAlertStaysDismissed() {
        let finished = IslandAlert(kind: .finished, startedAt: 1)
        let permission = IslandAlert(kind: .permission, startedAt: 2)
        let bothDismissed = compact()
            .next(alerts([finished], at: 1)).dismissingAlert()
            .next(alerts([permission, finished], at: 2)).dismissingAlert()

        XCTAssertEqual(bothDismissed.next(alerts([permission, finished], at: 3)).mode, .compact)
    }

    func testAlertSeenInOpenSummaryDoesNotPopUpAfterwards() {
        let finished = IslandAlert(kind: .finished, startedAt: 5)
        let summary = compact().expandedByClick()

        let folded = summary
            .next(IslandInput(isEnabled: true, isUserAway: false, isPointerInside: true, now: 5, alerts: [finished]))
            .next(alerts([finished], at: 6))
            .next(alerts([finished], at: 7))

        XCTAssertEqual(folded.mode, .compact)
        XCTAssertEqual(folded.next(alerts([finished], at: 8)).mode, .compact)
    }

    func testDismissalSurvivesLockAndTurningIslandOffAndOn() {
        let alert = IslandAlert(kind: .permission, startedAt: 5)
        let dismissed = compact().next(alerts([alert], at: 5)).dismissingAlert()

        let afterLock = dismissed.hiding().next(alerts([alert], at: 7))
        let afterToggle = dismissed
            .next(IslandInput(isEnabled: false, isUserAway: false, isPointerInside: false, now: 6, alerts: [alert]))
            .next(alerts([alert], at: 7))

        XCTAssertEqual(afterLock.mode, .compact)
        XCTAssertEqual(afterToggle.mode, .compact)
    }

    func testLeavingTheMacHidesMailAlertButNotPermissionRequest() {
        let mail = IslandAlert(kind: .newMail, startedAt: 5)
        let showing = compact().next(alerts([mail], at: 5))

        XCTAssertEqual(showing.next(input(at: 6, isUserAway: true, alert: mail)).mode, .hidden)
    }

    func testPermissionAfterGapIsNewRequest() {
        // Ответили — Claude поработал — снова спрашивает: это новый запрос, о нём стоит сказать
        let events = MascotEvents.none
            .noting(claudeState: .attention, now: 10)
            .noting(claudeState: nil, now: 15)
            .noting(claudeState: .attention, now: 20)

        XCTAssertEqual(events.attentionAt, 20)
    }

    // MARK: - Запрос разрешения с кнопками

    func testApprovalRequestOpensCardEvenOverSummaryAndWhenAway() {
        let summary = compact().expandedByClick()
        let away = compact().next(input(at: 1, isUserAway: true))

        XCTAssertEqual(summary.next(approval(at: 2, isPointerInside: true)).mode, .approval)
        XCTAssertEqual(away.next(approval(at: 2, isUserAway: true)).mode, .approval)
        XCTAssertEqual(compact().next(approval(at: 2, alerts: [IslandAlert(kind: .newMail, startedAt: 2)])).mode, .approval)
    }

    func testApprovalStaysUntilAnsweredThenFolds() {
        let card = compact().next(approval(at: 2))

        XCTAssertEqual(card.next(approval(at: 60)).mode, .approval)
        XCTAssertEqual(card.next(input(at: 61)).mode, .compact)
        XCTAssertEqual(card.next(input(at: 61, isPointerInside: true)).mode, .expanded)
        // Щелчок мимо кнопок не закрывает карточку
        XCTAssertEqual(card.expandedByClick().mode, .approval)
        XCTAssertEqual(card.dismissingAlert().mode, .approval)
    }

    func testTurnedOffIslandAsksNothing() {
        XCTAssertEqual(compact().next(IslandInput(isEnabled: false, isUserAway: false, isPointerInside: false, now: 2, hasApproval: true)).mode, .hidden)
    }

    func testApprovalCardIsTallerThanAlertWithCatBelow() {
        let geometry = IslandGeometry(screenWidth: 1728, safeAreaTop: 38, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5, menuBarHeight: 38)
        let alert = IslandLayout(geometry: geometry, mode: .alert)
        let layout = IslandLayout(geometry: geometry, mode: .approval)

        XCTAssertGreaterThan(layout.size.height, alert.size.height + 40)
        XCTAssertEqual(layout.frame(centerX: 864, top: 1117).midX, 864)
        XCTAssertEqual(layout.mascotAnchor.y, layout.size.height)
        XCTAssertEqual(layout.mascotAnchor.x, alert.mascotAnchor.x)
        XCTAssertGreaterThan(layout.accessoryFrame.width, 380)
        XCTAssertEqual(islandPollInterval(mode: .approval, isPointerNear: false, mascotFrameInterval: nil), 1.0 / 6)
    }

    func testApprovalCardFitsItsText() {
        let geometry = IslandGeometry(screenWidth: 1728, safeAreaTop: 38, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5, menuBarHeight: 38)
        let short = ApprovalRequest(id: "a", tool: "Bash", detail: "npm test", isComplete: true, project: nil)
        let multiline = ApprovalRequest(id: "b", tool: "Bash", detail: "a\nb\nc", isComplete: true, project: nil, alwaysRule: "Bash(a:*)")
        let huge = ApprovalRequest(id: "c", tool: "Bash", detail: String(repeating: "x", count: 1000), isComplete: false, project: nil)

        XCTAssertEqual(approvalCardLines(short), 1)
        // Три строки команды и строка с правилом «Всегда»
        XCTAssertEqual(approvalCardLines(multiline), 4)
        XCTAssertEqual(approvalCardLines(huge), approvalVisibleLines)
        XCTAssertGreaterThan(
            IslandLayout(geometry: geometry, mode: .approval, approvalLines: 4).size.height,
            IslandLayout(geometry: geometry, mode: .approval, approvalLines: 1).size.height + 40
        )
    }

    // MARK: - Как выглядит

    func testAlertCardIsCenteredBelowNotchWithCatUnderItsLeftPart() {
        let geometry = IslandGeometry(screenWidth: 1728, safeAreaTop: 38, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5, menuBarHeight: 38)
        let compact = IslandLayout(geometry: geometry, mode: .compact)
        let expanded = IslandLayout(geometry: geometry, mode: .expanded)
        let layout = IslandLayout(geometry: geometry, mode: .alert)

        XCTAssertTrue(layout.isVisible)
        XCTAssertEqual(layout.frame(centerX: 864, top: 1117).midX, 864)
        XCTAssertGreaterThan(layout.size.height, compact.size.height + 40)
        XCTAssertLessThan(layout.size.height, expanded.size.height)
        XCTAssertEqual(layout.mascotAnchor.y, layout.size.height)
        XCTAssertLessThan(layout.mascotAnchor.x, layout.size.width / 2)
        XCTAssertGreaterThanOrEqual(layout.mascotScale, compact.mascotScale)
        XCTAssertGreaterThanOrEqual(layout.accessoryFrame.minY, layout.contentTop)
        XCTAssertGreaterThan(layout.accessoryFrame.width, 300)
    }

    func testAlertPollsLikeCompactIsland() {
        XCTAssertEqual(islandPollInterval(mode: .alert, isPointerNear: false, mascotFrameInterval: nil), 1.0 / 6)
        XCTAssertEqual(islandPollInterval(mode: .alert, isPointerNear: false, mascotFrameInterval: 1.0 / 30), 1.0 / 30)
    }

    private func alerts(_ alerts: [IslandAlert], at time: TimeInterval) -> IslandInput {
        IslandInput(isEnabled: true, isUserAway: false, isPointerInside: false, now: time, alerts: alerts)
    }

    private func approval(at time: TimeInterval, isUserAway: Bool = false, isPointerInside: Bool = false, alerts: [IslandAlert] = []) -> IslandInput {
        IslandInput(isEnabled: true, isUserAway: isUserAway, isPointerInside: isPointerInside, now: time, alerts: alerts, hasApproval: true)
    }

    private func compact() -> IslandPresence {
        IslandPresence.hidden.next(input(at: 0))
    }

    private func input(at time: TimeInterval, isUserAway: Bool = false, isPointerInside: Bool = false, alert: IslandAlert? = nil) -> IslandInput {
        IslandInput(isEnabled: true, isUserAway: isUserAway, isPointerInside: isPointerInside, now: time, alerts: alert.map { [$0] } ?? [])
    }

    private func taken(at time: TimeInterval, isPointerInside: Bool = false, alert: IslandAlert? = nil) -> IslandInput {
        IslandInput(isEnabled: true, isUserAway: false, isPointerInside: isPointerInside, now: time, alerts: alert.map { [$0] } ?? [], isNotchTaken: true)
    }
}

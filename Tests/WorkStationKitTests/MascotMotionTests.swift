import CoreGraphics
import XCTest
@testable import WorkStationKit

final class MascotMotionTests: XCTestCase {

    func testLooksStraightWhenPointerIsOnMascot() {
        XCTAssertEqual(lookTarget(pointer: CGPoint(x: 500, y: 900), mascot: CGPoint(x: 500, y: 900)), .zero)
    }

    func testLookFollowsPointerAndSaturatesFarAway() {
        let mascot = CGPoint(x: 500, y: 900)

        let right = lookTarget(pointer: CGPoint(x: 3000, y: 900), mascot: mascot)
        let near = lookTarget(pointer: CGPoint(x: 600, y: 900), mascot: mascot)
        let below = lookTarget(pointer: CGPoint(x: 500, y: 100), mascot: mascot)

        XCTAssertGreaterThan(right.x, 0.99)
        XCTAssertLessThan(right.x, 1)
        XCTAssertGreaterThan(near.x, 0.3)
        XCTAssertLessThan(near.x, right.x)
        // Координаты AppKit: y растёт вверх — курсор ниже маскота даёт взгляд вниз
        XCTAssertLessThan(below.y, -0.99)
        XCTAssertEqual(lookTarget(pointer: CGPoint(x: 400, y: 900), mascot: mascot).x, -near.x, accuracy: 1e-12)
    }

    func testSmoothingDoesNotDependOnFrameRate() {
        let oneStep = approach(0, 1, rate: 14, dt: 1.0 / 30)
        let twoSteps = approach(approach(0, 1, rate: 14, dt: 1.0 / 60), 1, rate: 14, dt: 1.0 / 60)

        XCTAssertEqual(oneStep, twoSteps, accuracy: 1e-12)
        XCTAssertEqual(approach(0.3, 1, rate: 14, dt: 0), 0.3)
        XCTAssertEqual(approach(0, 1, rate: 14, dt: 2), 1, accuracy: 1e-9)
    }

    func testPoseTurnsTowardsLookTarget() {
        var pose = MascotPose.resting(at: 0)
        for frame in 1...30 {
            pose = pose.advanced(to: Double(frame) / 60, look: CGPoint(x: 1, y: -1), random: { 0.5 })
        }

        XCTAssertGreaterThan(pose.yaw, 0.5)
        XCTAssertLessThan(pose.pitch, -0.4)
    }

    func testBlinksAndOpensEyesAgain() {
        let pose = MascotPose.resting(at: 0)
        let blinkAt = pose.nextBlinkAt

        let blinking = pose.advanced(to: blinkAt + 0.01, look: .zero, random: { 0.9 })

        XCTAssertEqual(pose.eyeOpenness(at: blinkAt - 0.1), 1)
        XCTAssertLessThan(blinking.eyeOpenness(at: blinkAt + 0.09), 0.2)
        XCTAssertEqual(blinking.eyeOpenness(at: blinkAt + 0.3), 1)
        XCTAssertGreaterThanOrEqual(blinking.nextBlinkAt, blinkAt + 2.2)
        XCTAssertLessThanOrEqual(blinking.nextBlinkAt, blinkAt + 5.5)
    }

    func testSometimesBlinksTwice() {
        let pose = MascotPose.resting(at: 0)
        let blinkAt = pose.nextBlinkAt

        let first = pose.advanced(to: blinkAt + 0.01, look: .zero, random: { 0.1 })
        let second = first.advanced(to: blinkAt + 0.25, look: .zero, random: { 0.9 })

        XCTAssertLessThan(second.eyeOpenness(at: blinkAt + 0.33), 0.2)
    }

    func testIdleOnlyBreathes() {
        for time in stride(from: 0.0, to: 4, by: 0.1) {
            let motion = moodMotion(.idle, elapsed: time, time: time)
            XCTAssertEqual(motion.lift, 0)
            XCTAssertEqual(motion.scaleY, 1, accuracy: 0.03)
        }
    }

    func testAttentionBouncesUpwardsThenRests() {
        let lifts = stride(from: 0.0, to: 2, by: 0.05).map { moodMotion(.attention, elapsed: $0, time: $0).lift }
        let resting = stride(from: 10.0, to: 20, by: 0.05).map { moodMotion(.attention, elapsed: $0, time: $0).lift }

        XCTAssertTrue(lifts.allSatisfy { $0 >= 0 })
        XCTAssertGreaterThan(lifts.max() ?? 0, 0.03)
        XCTAssertEqual(resting.max(), 0)
    }

    func testFinishedJumpsAndNewMailHopsOnce() {
        XCTAssertGreaterThan(moodMotion(.finished, elapsed: 0.25, time: 5).lift, 0.05)
        XCTAssertGreaterThan(moodMotion(.newMail, elapsed: 0.15, time: 5).lift, 0.02)
        XCTAssertEqual(moodMotion(.newMail, elapsed: 1, time: 5).lift, 0)
    }

    func testSettlesOnceTurnedAndEyesAreOpen() {
        let look = CGPoint(x: 0.4, y: 0.2)
        var pose = MascotPose.resting(at: 0)

        XCTAssertFalse(pose.isSettled(towards: look, at: 0))
        for frame in 1...60 {
            pose = pose.advanced(to: Double(frame) / 60, look: look, random: { 0.5 })
        }

        XCTAssertTrue(pose.isSettled(towards: look, at: 1))
        XCTAssertFalse(pose.isSettled(towards: CGPoint(x: -0.4, y: 0.2), at: 1))
        // Доведённая до цели поза дальше не меняется — новые кадры совпадают с прежним
        let snapped = pose.snapped(towards: look)
        let next = snapped.advanced(to: 1.1, look: look, random: { 0.5 })
        XCTAssertEqual(next.yaw, snapped.yaw)
        XCTAssertEqual(next.pitch, snapped.pitch)
    }

    func testBlinkingOrWaitingForSecondBlinkIsNotSettled() {
        let pose = MascotPose.resting(at: 0)
        let blinkAt = pose.nextBlinkAt
        let blinking = pose.advanced(to: blinkAt, look: .zero, random: { 0.1 })

        XCTAssertTrue(pose.isSettled(towards: .zero, at: 0))
        XCTAssertFalse(blinking.isSettled(towards: .zero, at: blinkAt + 0.05))
        // Между двумя морганиями глаза открыты, но второе вот-вот — кадры ещё нужны
        XCTAssertFalse(blinking.isSettled(towards: .zero, at: blinkAt + 0.2))
    }

    func testOnlyAlertsAndJumpsMoveByThemselves() {
        XCTAssertTrue(isMoodMoving(.attention, elapsed: 1))
        // Разрешения ждут часами — подпрыгивает время от времени, а не без остановки
        XCTAssertFalse(isMoodMoving(.attention, elapsed: 10))
        XCTAssertTrue(isMoodMoving(.attention, elapsed: 31))
        XCTAssertTrue(isMoodMoving(.finished, elapsed: 1))
        XCTAssertTrue(isMoodMoving(.newMail, elapsed: 0.1))
        XCTAssertFalse(isMoodMoving(.newMail, elapsed: 1))
        XCTAssertFalse(isMoodMoving(.idle, elapsed: 1))
        XCTAssertFalse(isMoodMoving(.working, elapsed: 1))
    }
}

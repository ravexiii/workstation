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

        XCTAssertGreaterThan(pose.lookX, 0.95)
        XCTAssertLessThan(pose.lookY, -0.95)
    }

    func testBlinksAndOpensEyesAgain() {
        let pose = MascotPose.resting(at: 0)
        let blinkAt = pose.nextBlinkAt

        let blinking = pose.advanced(to: blinkAt + 0.01, look: .zero, random: { 0.9 })

        XCTAssertEqual(pose.eyeOpenness(at: blinkAt - 0.1), 1)
        // Как в макете: полуприкрыты — закрыты — полуприкрыты, около 0,3 с
        XCTAssertLessThan(blinking.eyeOpenness(at: blinkAt + 0.15), 0.2)
        XCTAssertEqual(blinking.eyeOpenness(at: blinkAt + 0.35), 1)
        XCTAssertGreaterThanOrEqual(blinking.nextBlinkAt, blinkAt + 2.5)
        XCTAssertLessThanOrEqual(blinking.nextBlinkAt, blinkAt + 6.1)
    }

    func testSometimesBlinksTwice() {
        let pose = MascotPose.resting(at: 0)
        let blinkAt = pose.nextBlinkAt

        let first = pose.advanced(to: blinkAt + 0.01, look: .zero, random: { 0.1 })
        let second = first.advanced(to: blinkAt + 0.4, look: .zero, random: { 0.9 })

        XCTAssertLessThan(second.eyeOpenness(at: blinkAt + 0.54), 0.2)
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
        XCTAssertEqual(next.lookX, snapped.lookX)
        XCTAssertEqual(next.lookY, snapped.lookY)
    }

    func testBlinkingOrWaitingForSecondBlinkIsNotSettled() {
        let pose = MascotPose.resting(at: 0)
        let blinkAt = pose.nextBlinkAt
        let blinking = pose.advanced(to: blinkAt, look: .zero, random: { 0.1 })

        XCTAssertTrue(pose.isSettled(towards: .zero, at: 0))
        // В самый первый миг моргания глаза ещё открыты, но кадры уже нужны — иначе начало моргания пропадёт
        let single = pose.advanced(to: blinkAt, look: .zero, random: { 0.9 })
        XCTAssertFalse(single.isSettled(towards: .zero, at: blinkAt))
        XCTAssertTrue(single.isSettled(towards: .zero, at: blinkAt + 0.3))
        XCTAssertFalse(blinking.isSettled(towards: .zero, at: blinkAt + 0.05))
        // Между двумя морганиями глаза открыты, но второе вот-вот — кадры ещё нужны
        XCTAssertFalse(blinking.isSettled(towards: .zero, at: blinkAt + 0.35))
    }
}

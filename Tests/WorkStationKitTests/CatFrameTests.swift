import CoreGraphics
import XCTest
@testable import WorkStationKit

final class CatFrameTests: XCTestCase {

    func testWorkingCatFrownsGripsAndLashesTail() {
        let early = frame(.working, time: 0.45)
        let late = frame(.working, time: 1.36)

        XCTAssertEqual(early.eyes, .grit)
        XCTAssertEqual(early.mouth, .smirk)
        XCTAssertTrue(early.hasClaws)
        XCTAssertTrue(early.isAngry)
        XCTAssertEqual(early.earAngle, -10)
        XCTAssertGreaterThan(early.tailAngle, 5)
        XCTAssertLessThan(late.tailAngle, -5)
    }

    func testWorkingCatSwingsOnItsPawsAndOthersHangStill() {
        let swings = stride(from: 0.0, to: 4.0, by: 0.1).map { frame(.working, time: $0).swing }

        XCTAssertGreaterThan(swings.max() ?? 0, 2)
        XCTAssertLessThan(swings.min() ?? 0, -2)
        XCTAssertTrue(swings.allSatisfy { abs($0) <= 6 })
        XCTAssertEqual(frame(.idle, time: 1.0).swing, 0)
        XCTAssertEqual(frame(.working, time: 1.0, reduceMotion: true).swing, 0)
    }

    func testWatchingCatFollowsPointerWithEyesAndTurnsOnlyWhenFar() {
        let near = frame(.idle, look: CGPoint(x: 0.3, y: 0))
        let far = frame(.idle, look: CGPoint(x: 0.95, y: 0))
        let above = frame(.idle, look: CGPoint(x: 0, y: 1))

        XCTAssertEqual(near.eyesDx, 0.225, accuracy: 1e-9)
        XCTAssertEqual(near.faceDx, 0)
        XCTAssertGreaterThan(far.faceDx, 0.5)
        XCTAssertLessThan(frame(.idle, look: CGPoint(x: -0.95, y: 0)).faceDx, -0.5)
        // Курсор выше кошечки — глаза вверх; y макета растёт вниз
        XCTAssertLessThan(above.eyesDy, 0)
    }

    func testBusyOrSleepyCatDoesNotFollowPointer() {
        for mood in [MascotMood.working, .tired, .sleeping, .attention] {
            let busy = frame(mood, look: CGPoint(x: 1, y: 1))
            XCTAssertEqual(busy.eyesDx, 0, "\(mood)")
            XCTAssertEqual(busy.faceDx, 0, "\(mood)")
        }
    }

    func testBlinkOverlaysAwakeStatesOnly() {
        XCTAssertEqual(frame(.idle, openness: 0.08).eyes, .closed)
        XCTAssertEqual(frame(.idle, openness: 0.6).eyes, .half)
        XCTAssertEqual(frame(.working, openness: 0.08).eyes, .closed)
        XCTAssertEqual(frame(.attention, openness: 0.08).eyes, .wide)
        XCTAssertEqual(frame(.sleeping, openness: 1).eyes, .sleep)
    }

    func testAlertCatJumpsAndFlashesThenRests() {
        let jump = frame(.attention, elapsed: 0.1)
        let between = frame(.attention, elapsed: 0.6)
        let resting = frame(.attention, elapsed: 10)

        XCTAssertEqual(jump.eyes, .wide)
        XCTAssertEqual(jump.mouth, .o)
        XCTAssertTrue(jump.isTailPuffed)
        XCTAssertEqual(jump.headDy, -1.6)
        XCTAssertTrue(jump.isAlertFlash)
        XCTAssertFalse(between.isAlertFlash)
        XCTAssertEqual(between.headDy, -0.8)
        // Разрешения ждут часами — между подскоками кошечка замирает, а не дёргается без конца
        XCTAssertFalse(resting.isAlertFlash)
        XCTAssertEqual(resting.headDy, -0.8)
    }

    func testAlarmedCatIsStillAttentionWithAlertStrokes() {
        let still = frame(.attention, reduceMotion: true)

        // Для значка в строке меню: неподвижная, но штрихи над каской — сразу видно, что нужно войти
        XCTAssertEqual(CatFrame.alarmed, CatFrame(
            eyes: still.eyes, mouth: still.mouth, headDy: still.headDy, earAngle: still.earAngle,
            tailAngle: still.tailAngle, isTailPuffed: still.isTailPuffed, isAlertFlash: true
        ))
    }

    func testTiredCatNodsOff() {
        let drowsy = frame(.tired, elapsed: 0.5)
        let nodding = frame(.tired, elapsed: 2.0)

        XCTAssertEqual(drowsy.eyes, .half)
        XCTAssertEqual(drowsy.mouth, .flat)
        XCTAssertEqual(nodding.eyes, .closed)
        XCTAssertGreaterThan(nodding.headDy, 0.5)
        XCTAssertLessThan(nodding.earAngle, -16)
    }

    func testSleepingCatBreathesAndDreams() {
        let asleep = frame(.sleeping, time: 1)

        XCTAssertEqual(asleep.eyes, .sleep)
        XCTAssertEqual(asleep.mouth, .sleep)
        XCTAssertGreaterThan(asleep.bubbleRadius, 0)
        XCTAssertEqual(asleep.zs.count, 2)
        XCTAssertGreaterThan(asleep.headDy, 0.8)
    }

    func testOtherMoodsHaveTheirOwnFaces() {
        XCTAssertEqual(frame(.newMail, elapsed: 0.2).eyes, .wide)
        XCTAssertLessThan(frame(.newMail, elapsed: 0.15).headDy, 0)
        XCTAssertEqual(frame(.newMail, elapsed: 3).eyes, .open)
        XCTAssertEqual(frame(.problem).eyes, .focus)
        XCTAssertEqual(frame(.problem).mouth, .flat)
        XCTAssertEqual(frame(.finished).mouth, .cute)
    }

    func testReduceMotionKeepsCatStill() {
        let first = frame(.working, time: 0.45, reduceMotion: true)
        let second = frame(.working, time: 1.36, reduceMotion: true)

        XCTAssertEqual(first, second)
        XCTAssertFalse(frame(.attention, elapsed: 0.1, reduceMotion: true).isAlertFlash)
        XCTAssertEqual(frame(.sleeping, time: 0.3, reduceMotion: true), frame(.sleeping, time: 2.9, reduceMotion: true))
        XCTAssertEqual(frame(.tired, elapsed: 0.5, reduceMotion: true), frame(.tired, elapsed: 2.0, reduceMotion: true))
    }

    func testDrawsOnlyAsOftenAsMoodNeeds() {
        XCTAssertEqual(catFrameInterval(.working, elapsed: 1), 1.0 / 12)
        XCTAssertEqual(catFrameInterval(.tired, elapsed: 1), 1.0 / 12)
        XCTAssertEqual(catFrameInterval(.sleeping, elapsed: 1), 1.0 / 4)
        XCTAssertEqual(catFrameInterval(.attention, elapsed: 1), 1.0 / 15)
        XCTAssertNil(catFrameInterval(.attention, elapsed: 10))
        XCTAssertEqual(catFrameInterval(.attention, elapsed: 31), 1.0 / 15)
        XCTAssertEqual(catFrameInterval(.newMail, elapsed: 0.5), 1.0 / 15)
        XCTAssertNil(catFrameInterval(.idle, elapsed: 1))
        XCTAssertNil(catFrameInterval(.newMail, elapsed: 3))
    }

    private func frame(
        _ mood: MascotMood,
        elapsed: TimeInterval = 1,
        time: TimeInterval = 1,
        look: CGPoint = .zero,
        openness: Double = 1,
        reduceMotion: Bool = false
    ) -> CatFrame {
        catFrame(CatInput(mood: mood, elapsed: elapsed, time: time, look: look, eyeOpenness: openness, isReduceMotion: reduceMotion))
    }
}

import AppKit
import SwiftUI
import WorkStationKit

// Курсор на маскоте столько времени — он жмурится от удовольствия
private let pettingDelay: TimeInterval = 0.8
// Где курсор считается «на маскоте» — доля стороны его квадрата от середины
private let pettingReach: CGFloat = 0.45

/** Кадр, который сейчас на экране. Меняется, только пока маскот двигается: замер — SwiftUI ничего не перерисовывает. */
@MainActor
final class MascotModel: ObservableObject {
    @Published private(set) var frame = MascotFrame.resting

    func show(_ newFrame: MascotFrame) {
        if newFrame != frame { frame = newFrame }
    }
}

/** Рисует готовый кадр; кадры считает MascotEngine, как выглядит маскот — MascotPainter. */
struct MascotView: View {
    @ObservedObject var mascot: MascotModel
    let idleColor: Rgb

    var body: some View {
        // Кадр — значением в замыкании: замыкание новое, и Canvas точно перерисуется
        let frame = mascot.frame
        Canvas { context, size in
            MascotPainter(frame: frame, idleColor: idleColor).draw(in: context, size: size)
        }
    }
}

/** Что известно движку на этом шаге; время — монотонное, точки — в координатах экрана AppKit. */
struct MascotInput {
    let now: TimeInterval
    let pointer: CGPoint
    let mascotCenter: CGPoint
    let side: CGFloat
    let mood: MascotMood
    let moodStartedAt: TimeInterval
    let isExpanded: Bool
    let isReduceMotion: Bool
}

/** Взгляд на курсор, моргание, «гладят ли» и движение по настроению — на каждом шаге новая поза. */
@MainActor
final class MascotEngine {
    private var pose = MascotPose.resting(at: islandClock())
    private var pettingSince: TimeInterval?

    /** @return кадр и нужны ли следующие кадры часто — пока голова доворачивается, маскот моргает или прыгает */
    func step(_ input: MascotInput) -> (frame: MascotFrame, isMoving: Bool) {
        let look = lookTarget(pointer: input.pointer, mascot: input.mascotCenter)
        let advanced = pose.advanced(to: input.now, look: look, random: { Double.random(in: 0..<1) })
        let isSettled = advanced.isSettled(towards: look, at: input.now)
        pose = isSettled ? advanced.snapped(towards: look) : advanced

        let distance = hypot(input.pointer.x - input.mascotCenter.x, input.pointer.y - input.mascotCenter.y)
        let isOnMascot = input.isExpanded && distance < input.side * pettingReach
        pettingSince = isOnMascot ? (pettingSince ?? input.now) : nil
        let isPetted = pettingSince.map { input.now - $0 >= pettingDelay } ?? false

        let elapsed = input.now - input.moodStartedAt
        let isBodyMoving = !input.isReduceMotion && isMoodMoving(input.mood, elapsed: elapsed)
        // Дыхание и бегущие точки видны только у крупного маскота — в тонком острове тело стоит
        let isAnimated = !input.isReduceMotion && (input.isExpanded || isBodyMoving)
        let motion = isAnimated ? moodMotion(input.mood, elapsed: elapsed, time: input.now) : .still
        let frame = MascotFrame(
            yaw: pose.yaw,
            pitch: pose.pitch,
            eyeOpenness: pose.eyeOpenness(at: input.now),
            isPetted: isPetted,
            mood: input.mood,
            lift: motion.lift,
            scaleX: motion.scaleX,
            scaleY: motion.scaleY,
            time: isAnimated ? input.now : 0
        )
        let isWaitingForPetting = pettingSince != nil && !isPetted
        return (frame, isAnimated || !isSettled || isWaitingForPetting)
    }
}

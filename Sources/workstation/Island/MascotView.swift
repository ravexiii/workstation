import AppKit
import SwiftUI
import WorkStationKit

// Пока кошечка следит за курсором или моргает — 30 кадров в секунду, иначе — сколько нужно её настроению
private let lookFrameInterval: TimeInterval = 1.0 / 30

/** Кадр, который сейчас на экране. Меняется, только пока кошечка двигается: замерла — SwiftUI ничего не перерисовывает. */
@MainActor
final class MascotModel: ObservableObject {
    @Published private(set) var frame = CatFrame.resting

    func show(_ newFrame: CatFrame) {
        if newFrame != frame { frame = newFrame }
    }
}

/** Рисует готовый кадр; кадры считает MascotEngine, как выглядит кошечка — CatPainter. */
struct MascotView: View {
    @ObservedObject var mascot: MascotModel
    /** Внутри тонкого острова — только голова. */
    var isHeadOnly = false

    var body: some View {
        // Кадр — значением в замыкании: замыкание новое, и Canvas точно перерисуется
        let frame = mascot.frame
        let isHeadOnly = isHeadOnly
        Canvas { context, size in
            CatPainter(frame: frame, isHeadOnly: isHeadOnly).draw(in: context, size: size)
        }
    }
}

/** Что известно движку на этом шаге; время — монотонное, точки — в координатах экрана AppKit. */
struct MascotInput {
    let now: TimeInterval
    let pointer: CGPoint
    let mascotCenter: CGPoint
    let mood: MascotMood
    let moodStartedAt: TimeInterval
    let isReduceMotion: Bool
}

/** Взгляд на курсор, моргание и движения по настроению — на каждом шаге новая поза и новый кадр. */
@MainActor
final class MascotEngine {
    private var pose = MascotPose.resting(at: islandClock())

    /** @return кадр и через сколько нужен следующий; nil — кошечка замерла, пока курсор не двинется */
    func step(_ input: MascotInput) -> (frame: CatFrame, frameInterval: TimeInterval?) {
        let target = lookTarget(pointer: input.pointer, mascot: input.mascotCenter)
        let advanced = pose.advanced(to: input.now, look: target, random: { Double.random(in: 0..<1) })
        let isSettled = advanced.isSettled(towards: target, at: input.now)
        pose = isSettled ? advanced.snapped(towards: target) : advanced
        let elapsed = input.now - input.moodStartedAt
        let frame = catFrame(CatInput(
            mood: input.mood,
            elapsed: elapsed,
            time: input.now,
            look: CGPoint(x: pose.lookX, y: pose.lookY),
            eyeOpenness: pose.eyeOpenness(at: input.now),
            isReduceMotion: input.isReduceMotion
        ))
        // Курсор и моргание важны, только пока кошечка свободна и следит; за работой и во сне — её собственный ритм
        let isFollowing = [MascotMood.idle, .finished, .problem, .newMail].contains(input.mood)
        if isFollowing && (!isSettled || frame.earTwitch != 0) { return (frame, lookFrameInterval) }
        return (frame, input.isReduceMotion ? nil : catFrameInterval(input.mood, elapsed: elapsed))
    }
}

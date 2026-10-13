import CoreGraphics
import Foundation

// На каком расстоянии (pt) взгляд поворачивается заметно: дальше — почти до упора, но не за край
private let lookReachX: CGFloat = 260
private let lookReachY: CGFloat = 200
// Насколько поворачивается голова при взгляде до упора
private let maxYaw = 0.62
private let maxPitch = 0.5
// Как быстро взгляд догоняет курсор: за ~70 мс — плавно, но без «резинки»
private let lookRate = 14.0
// Моргание: раз в 2.2–5.4 с, иногда дважды подряд
private let blinkDuration: TimeInterval = 0.16
private let minBlinkInterval: TimeInterval = 2.2
private let blinkIntervalSpread: TimeInterval = 3.2
private let doubleBlinkChance = 0.22
private let doubleBlinkDelay: TimeInterval = 0.23
private let closedEyes = 0.08
private let firstBlinkDelay: TimeInterval = 1.5
// Голова «довернулась», если до цели меньше этого: дальше кадры ничего не меняют на экране
private let settledDistance = 0.002
private let newMailHopDuration: TimeInterval = 0.35
// Разрешения ждут и часами: подпрыгивает первые секунды и потом раз в полминуты, а не без остановки
private let attentionCycle: TimeInterval = 30
private let attentionBounceWindow: TimeInterval = 6

/**
 * Куда смотреть: −1…1 по каждой оси, в координатах AppKit (y вверх). tanh — чтобы взгляд плавно упирался в край,
 * а не улетал, когда курсор на другом конце экрана.
 */
public func lookTarget(pointer: CGPoint, mascot: CGPoint) -> CGPoint {
    CGPoint(x: tanh((pointer.x - mascot.x) / lookReachX), y: tanh((pointer.y - mascot.y) / lookReachY))
}

/** Шаг экспоненциального сглаживания: два шага по dt/2 — то же, что один по dt, при любой частоте кадров. */
public func approach(_ current: Double, _ target: Double, rate: Double, dt: Double) -> Double {
    current + (target - current) * (1 - exp(-rate * max(0, dt)))
}

/** Поворот головы и моргание — новое значение на каждый кадр. Время — монотонное, в секундах. */
public struct MascotPose: Equatable, Sendable {
    /** Поворот вправо (+) и влево (−). */
    public let yaw: Double
    /** Взгляд вверх (+) и вниз (−). */
    public let pitch: Double
    public let lastFrameAt: TimeInterval
    public let blinkStartedAt: TimeInterval?
    public let nextBlinkAt: TimeInterval
    public let secondBlinkAt: TimeInterval?

    public static func resting(at now: TimeInterval) -> MascotPose {
        MascotPose(yaw: 0, pitch: 0, lastFrameAt: now, blinkStartedAt: nil, nextBlinkAt: now + firstBlinkDelay, secondBlinkAt: nil)
    }

    /** [look] — из lookTarget; [random] — 0…1, подменяется в тестах. */
    public func advanced(to now: TimeInterval, look: CGPoint, random: () -> Double) -> MascotPose {
        let dt = now - lastFrameAt
        var blinkStart = blinkStartedAt
        var next = nextBlinkAt
        var second = secondBlinkAt
        if now >= next {
            blinkStart = now
            next = now + minBlinkInterval + random() * blinkIntervalSpread
            second = random() < doubleBlinkChance ? now + doubleBlinkDelay : nil
        } else if let at = second, now >= at {
            blinkStart = now
            second = nil
        }
        return MascotPose(
            yaw: approach(yaw, Double(look.x) * maxYaw, rate: lookRate, dt: dt),
            pitch: approach(pitch, Double(look.y) * maxPitch, rate: lookRate, dt: dt),
            lastFrameAt: now,
            blinkStartedAt: blinkStart,
            nextBlinkAt: next,
            secondBlinkAt: second
        )
    }

    /**
     * Голова довернулась к [look], глаза открыты и второго моргания не ждём — новые кадры ничего не изменят,
     * и маскот можно не перерисовывать, пока не двинется курсор или не подойдёт время моргнуть.
     */
    public func isSettled(towards look: CGPoint, at now: TimeInterval) -> Bool {
        abs(yaw - Double(look.x) * maxYaw) < settledDistance
            && abs(pitch - Double(look.y) * maxPitch) < settledDistance
            && eyeOpenness(at: now) == 1
            && secondBlinkAt == nil
    }

    /** Та же поза, но голова точно на цели: кадры перестают отличаться друг от друга на доли точки. */
    public func snapped(towards look: CGPoint) -> MascotPose {
        MascotPose(
            yaw: Double(look.x) * maxYaw,
            pitch: Double(look.y) * maxPitch,
            lastFrameAt: lastFrameAt,
            blinkStartedAt: blinkStartedAt,
            nextBlinkAt: nextBlinkAt,
            secondBlinkAt: secondBlinkAt
        )
    }

    /** 1 — глаза открыты; во время моргания закрываются и открываются за blinkDuration. */
    public func eyeOpenness(at now: TimeInterval) -> Double {
        guard let start = blinkStartedAt else { return 1 }
        let phase = (now - start) / blinkDuration
        guard phase >= 0, phase < 1 else { return 1 }
        return closedEyes + (1 - closedEyes) * abs(1 - 2 * phase)
    }
}

/**
 * Движение тела: [lift] — подъём в долях стороны маскота (вверх +), [scaleX]/[scaleY] — сжатие при приземлении и дыхание.
 */
public struct MoodMotion: Equatable, Sendable {
    public let lift: Double
    public let scaleX: Double
    public let scaleY: Double

    public static let still = MoodMotion(lift: 0, scaleX: 1, scaleY: 1)
}

/** Двигается ли тело само, даже когда курсор стоит. Дыхание не в счёт: у маленького маскота его не видно. */
public func isMoodMoving(_ mood: MascotMood, elapsed: TimeInterval) -> Bool {
    switch mood {
    case .attention: return isAttentionBouncing(elapsed: elapsed)
    case .finished: return true
    case .newMail: return elapsed < newMailHopDuration
    case .idle, .working, .tired, .problem: return false
    }
}

/** [elapsed] — сколько длится это настроение, [time] — общее время для дыхания и подпрыгиваний. */
public func moodMotion(_ mood: MascotMood, elapsed: TimeInterval, time: TimeInterval) -> MoodMotion {
    switch mood {
    case .attention:
        // Подпрыгивает на месте, пока не ответят, — с передышками
        guard isAttentionBouncing(elapsed: elapsed) else { return .still }
        return MoodMotion(lift: abs(sin(time * 5.2)) * 0.07, scaleX: 1, scaleY: 1)
    case .finished:
        return jump(elapsed: elapsed)
    case .newMail:
        let hop = elapsed < newMailHopDuration ? sin(.pi * elapsed / newMailHopDuration) * 0.06 : 0
        return MoodMotion(lift: hop, scaleX: 1, scaleY: 1)
    case .tired:
        // Дышит глубже и медленнее
        return MoodMotion(lift: 0, scaleX: 1 + sin(time * 1.1) * 0.012, scaleY: 1 - sin(time * 1.1) * 0.025)
    case .idle, .working, .problem:
        return MoodMotion(lift: 0, scaleX: 1 - sin(time * 1.8) * 0.009, scaleY: 1 + sin(time * 1.8) * 0.015)
    }
}

private func isAttentionBouncing(elapsed: TimeInterval) -> Bool {
    elapsed.truncatingRemainder(dividingBy: attentionCycle) < attentionBounceWindow
}

/** Прыжки радости: взлёт, приземление с приседанием, снова. */
private func jump(elapsed: TimeInterval) -> MoodMotion {
    let period = 0.8
    let flight = 0.5
    let landing = 0.15
    let phase = elapsed.truncatingRemainder(dividingBy: period)
    if phase < flight {
        return MoodMotion(lift: sin(.pi * phase / flight) * 0.12, scaleX: 0.97, scaleY: 1.04)
    }
    guard phase < flight + landing else { return .still }
    let squash = sin(.pi * (phase - flight) / landing)
    return MoodMotion(lift: 0, scaleX: 1 + squash * 0.07, scaleY: 1 - squash * 0.09)
}

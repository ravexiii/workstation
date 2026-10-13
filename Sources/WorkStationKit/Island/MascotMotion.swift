import CoreGraphics
import Foundation

// На каком расстоянии (pt) взгляд поворачивается заметно: дальше — почти до упора, но не за край
private let lookReachX: CGFloat = 260
private let lookReachY: CGFloat = 200
// Как быстро взгляд догоняет курсор: в макете реакция ≤ 100 мс
private let lookRate = 14.0
// Моргание как в макете: полуприкрыты — закрыты — полуприкрыты за ~0,3 с, раз в 2,5–6 с, иногда дважды подряд
private let blinkDuration: TimeInterval = 0.28
private let minBlinkInterval: TimeInterval = 2.5
private let blinkIntervalSpread: TimeInterval = 3.5
private let doubleBlinkChance = 0.22
private let doubleBlinkDelay: TimeInterval = 0.38
private let closedEyes = 0.08
private let firstBlinkDelay: TimeInterval = 1.5
// Взгляд «дошёл», если до цели меньше этого: дальше кадры ничего не меняют на экране
private let settledDistance = 0.003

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

/** Куда смотрит маскот и моргание — новое значение на каждый кадр. Время — монотонное, в секундах. */
public struct MascotPose: Equatable, Sendable {
    /** Сглаженный взгляд, −1…1: вправо (+) и влево (−). */
    public let lookX: Double
    /** Вверх (+) и вниз (−). */
    public let lookY: Double
    public let lastFrameAt: TimeInterval
    public let blinkStartedAt: TimeInterval?
    public let nextBlinkAt: TimeInterval
    public let secondBlinkAt: TimeInterval?

    public static func resting(at now: TimeInterval) -> MascotPose {
        MascotPose(lookX: 0, lookY: 0, lastFrameAt: now, blinkStartedAt: nil, nextBlinkAt: now + firstBlinkDelay, secondBlinkAt: nil)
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
            lookX: approach(lookX, Double(look.x), rate: lookRate, dt: dt),
            lookY: approach(lookY, Double(look.y), rate: lookRate, dt: dt),
            lastFrameAt: now,
            blinkStartedAt: blinkStart,
            nextBlinkAt: next,
            secondBlinkAt: second
        )
    }

    /**
     * Взгляд дошёл до [look], глаза открыты и второго моргания не ждём — новые кадры ничего не изменят,
     * и маскот можно не перерисовывать, пока не двинется курсор или не подойдёт время моргнуть.
     */
    public func isSettled(towards look: CGPoint, at now: TimeInterval) -> Bool {
        abs(lookX - Double(look.x)) < settledDistance
            && abs(lookY - Double(look.y)) < settledDistance
            && !isBlinking(at: now)
            && secondBlinkAt == nil
    }

    /** Та же поза, но взгляд точно на цели: кадры перестают отличаться друг от друга на доли точки. */
    public func snapped(towards look: CGPoint) -> MascotPose {
        MascotPose(
            lookX: Double(look.x),
            lookY: Double(look.y),
            lastFrameAt: lastFrameAt,
            blinkStartedAt: blinkStartedAt,
            nextBlinkAt: nextBlinkAt,
            secondBlinkAt: secondBlinkAt
        )
    }

    /** Моргание идёт — с самого первого мига, когда глаза ещё открыты. */
    private func isBlinking(at now: TimeInterval) -> Bool {
        guard let start = blinkStartedAt else { return false }
        return now >= start && now - start < blinkDuration
    }

    /** 1 — глаза открыты; во время моргания закрываются и открываются за blinkDuration. */
    public func eyeOpenness(at now: TimeInterval) -> Double {
        guard let start = blinkStartedAt else { return 1 }
        let phase = (now - start) / blinkDuration
        guard phase >= 0, phase < 1 else { return 1 }
        return closedEyes + (1 - closedEyes) * abs(1 - 2 * phase)
    }
}

import CoreGraphics
import Foundation

// Тайминги — из макета «Кошечка-трудяга» (там кадр 70 мс). Единицы — макета: холст 36 × 20, край острова — y = 2
private let workTailPeriod: TimeInterval = 1.82
private let workTailSwing = 9.0
// За работой кошечка раскачивается на лапках — медленнее хвоста, чтобы движения не совпадали
private let workSwingPeriod: TimeInterval = 2.6
private let workSwing = 4.0
private let stillWorkTail = 6.0
private let watchTail = -4.0
private let earTwitchPeriod: TimeInterval = 4.9
private let earTwitchDuration: TimeInterval = 0.21
private let earTwitchAngle = 14.0
private let tiredCycle: TimeInterval = 3.64
private let tiredDozeFrom: TimeInterval = 1.4
private let tiredJerkFrom: TimeInterval = 2.24
private let tiredJerkUntil: TimeInterval = 2.52
private let alertCycle: TimeInterval = 3.99
private let alertJump: TimeInterval = 0.28
private let alertFlashesUntil: TimeInterval = 2.38
private let alertFlashPeriod: TimeInterval = 0.77
private let alertFlashOn: TimeInterval = 0.49
private let alertTailPeriod: TimeInterval = 0.56
// Разрешения ждут и часами: подпрыгивает первые секунды и потом раз в полминуты, а не без остановки
private let attentionCycle: TimeInterval = 30
private let attentionBounceWindow: TimeInterval = 6
private let sleepBreath: TimeInterval = 4.0
private let zPeriod: TimeInterval = 3.01
private let zOffset: TimeInterval = 1.47
// Письмо: удивлённые глаза и подскок головы
private let surpriseDuration: TimeInterval = 1.2
private let surpriseHop: TimeInterval = 0.3
// Взгляд: глаза ±0,75 ед., мордочка поворачивается на ±0,9 ед., только когда курсор далеко в стороне
private let eyeTravelX = 0.75
private let eyeTravelY = 0.55
private let faceTurn = 0.9
private let faceTurnFrom = 0.6
private let faceTurnSpan = 0.3
// Моргание поверх глаз: ниже первого порога глаза закрыты, ниже второго — полуприкрыты
private let closedBelow = 0.4
private let halfBelow = 0.8
// Сколько кадров в секунду нужно настроению: макет — спрайтовый, около 14
private let workFrameInterval: TimeInterval = 1.0 / 12
private let tiredFrameInterval: TimeInterval = 1.0 / 12
// Сон медленный: дыхание — 4 с, «z» всплывает за 3 с; чаще четырёх кадров глаз разницы не увидит
private let sleepFrameInterval: TimeInterval = 1.0 / 4
private let reactionFrameInterval: TimeInterval = 1.0 / 15

public enum CatEyes: Equatable, Sendable {
    case open
    /** Сосредоточенные, с бровками. */
    case focus
    case wide
    /** Прищур «за работой». */
    case grit
    case half
    case closed
    case sleep
}

public enum CatMouth: Equatable, Sendable {
    case cute
    case focus
    case flat
    /** Удивлённое «о». */
    case o
    case sleep
    /** Ухмылка с клычком. */
    case smirk
}

/** Буква «z» над спящей кошечкой. */
public struct CatZ: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let size: Double
    public let opacity: Double
}

/** Кадр кошечки в единицах макета (y вниз): какие глаза и рот, куда сдвинуты голова, мордочка и глаза, хвост и ушки. */
public struct CatFrame: Equatable, Sendable {
    public let eyes: CatEyes
    public let mouth: CatMouth
    public let isAngry: Bool
    public let hasClaws: Bool
    public let headDy: Double
    public let faceDx: Double
    public let eyesDx: Double
    public let eyesDy: Double
    /** Наклон ушек, градусы: минус — обвисли. */
    public let earAngle: Double
    /** Подёргивание правого ушка, градусы. */
    public let earTwitch: Double
    public let tailAngle: Double
    public let isTailPuffed: Bool
    /** Раскачивание всей кошечки вокруг лапок, градусы: плюс — по часовой. */
    public let swing: Double
    /** Оранжевые штрихи над головой — только при запросе разрешения. */
    public let isAlertFlash: Bool
    public let bubbleRadius: Double
    public let zs: [CatZ]

    init(
        eyes: CatEyes = .open, mouth: CatMouth = .cute, isAngry: Bool = false, hasClaws: Bool = false,
        headDy: Double = 0, faceDx: Double = 0, eyesDx: Double = 0, eyesDy: Double = 0,
        earAngle: Double = 0, earTwitch: Double = 0, tailAngle: Double = watchTail, isTailPuffed: Bool = false,
        swing: Double = 0, isAlertFlash: Bool = false, bubbleRadius: Double = 0, zs: [CatZ] = []
    ) {
        self.eyes = eyes
        self.mouth = mouth
        self.isAngry = isAngry
        self.hasClaws = hasClaws
        self.headDy = headDy
        self.faceDx = faceDx
        self.eyesDx = eyesDx
        self.eyesDy = eyesDy
        self.earAngle = earAngle
        self.earTwitch = earTwitch
        self.tailAngle = tailAngle
        self.isTailPuffed = isTailPuffed
        self.swing = swing
        self.isAlertFlash = isAlertFlash
        self.bubbleRadius = bubbleRadius
        self.zs = zs
    }

    public static let resting = CatFrame()

    /** Переполошилась от запроса — неподвижно, но со штрихами над каской: значок в строке меню, когда нужно войти. */
    public static let alarmed = CatFrame(eyes: .wide, mouth: .o, headDy: -0.8, earAngle: 8, tailAngle: -14, isTailPuffed: true, isAlertFlash: true)

    /** Тот же кадр с моргнувшими глазами: [openness] из MascotPose.eyeOpenness. */
    func blinking(_ openness: Double) -> CatFrame {
        let eyes = openness < closedBelow ? CatEyes.closed : (openness < halfBelow ? .half : self.eyes)
        return CatFrame(
            eyes: eyes, mouth: mouth, isAngry: isAngry, hasClaws: hasClaws, headDy: headDy, faceDx: faceDx,
            eyesDx: eyesDx, eyesDy: eyesDy, earAngle: earAngle, earTwitch: earTwitch, tailAngle: tailAngle,
            isTailPuffed: isTailPuffed, swing: swing, isAlertFlash: isAlertFlash, bubbleRadius: bubbleRadius, zs: zs
        )
    }
}

/** Что нужно для кадра: [elapsed] — сколько длится настроение, [time] — общие часы, [look] — из lookTarget. */
public struct CatInput: Sendable {
    public let mood: MascotMood
    public let elapsed: TimeInterval
    public let time: TimeInterval
    public let look: CGPoint
    public let eyeOpenness: Double
    public let isReduceMotion: Bool

    public init(mood: MascotMood, elapsed: TimeInterval, time: TimeInterval, look: CGPoint, eyeOpenness: Double, isReduceMotion: Bool) {
        self.mood = mood
        self.elapsed = elapsed
        self.time = time
        self.look = look
        self.eyeOpenness = eyeOpenness
        self.isReduceMotion = isReduceMotion
    }
}

/**
 * Кадр по настроению. За курсором кошечка следит, только когда свободна: за работой, уставшая, спящая и при запросе
 * разрешения — нет. Моргание — поверх бодрствующих состояний, в остальных глаза ведёт своя анимация.
 */
public func catFrame(_ input: CatInput) -> CatFrame {
    let isAnimated = !input.isReduceMotion
    switch input.mood {
    case .working:
        return CatFrame(
            eyes: .grit, mouth: .smirk, isAngry: true, hasClaws: true, earAngle: -10,
            tailAngle: isAnimated ? workTailSwing * wave(input.time, workTailPeriod) : stillWorkTail,
            swing: isAnimated ? workSwing * wave(input.time, workSwingPeriod) : 0
        ).blinking(input.eyeOpenness)
    case .tired:
        return tired(elapsed: input.elapsed, time: input.time, isAnimated: isAnimated)
    case .attention:
        return alerted(elapsed: input.elapsed, time: input.time, isAnimated: isAnimated && isAttentionBouncing(input.elapsed))
    case .sleeping:
        return sleeping(time: input.time, isAnimated: isAnimated)
    case .idle, .finished, .problem, .newMail:
        return watching(input, isAnimated: isAnimated).blinking(input.eyeOpenness)
    }
}

/** Сколько ждать до следующего кадра, чтобы настроение двигалось; nil — само тело стоит, кадры нужны только взгляду. */
public func catFrameInterval(_ mood: MascotMood, elapsed: TimeInterval) -> TimeInterval? {
    switch mood {
    case .working: return workFrameInterval
    case .tired: return tiredFrameInterval
    case .sleeping: return sleepFrameInterval
    case .attention: return isAttentionBouncing(elapsed) ? reactionFrameInterval : nil
    case .newMail: return elapsed < surpriseDuration ? reactionFrameInterval : nil
    case .idle, .finished, .problem: return nil
    }
}

private func watching(_ input: CatInput, isAnimated: Bool) -> CatFrame {
    let isSurprised = input.mood == .newMail && input.elapsed < surpriseDuration
    let hop = isAnimated && isSurprised && input.elapsed < surpriseHop ? -0.8 * sin(.pi * input.elapsed / surpriseHop) : 0
    let lookX = Double(input.look.x)
    let turn = min(1, max(0, (abs(lookX) - faceTurnFrom) / faceTurnSpan))
    let isTwitching = isAnimated && input.time.truncatingRemainder(dividingBy: earTwitchPeriod) < earTwitchDuration
    let face: (CatEyes, CatMouth) = isSurprised ? (.wide, .o) : (input.mood == .problem ? (.focus, .flat) : (.open, .cute))
    return CatFrame(
        eyes: face.0, mouth: face.1, headDy: hop,
        faceDx: faceTurn * turn * (lookX < 0 ? -1 : 1),
        eyesDx: eyeTravelX * lookX,
        // Курсор выше — глаза вверх; y макета растёт вниз
        eyesDy: -eyeTravelY * Double(input.look.y),
        earTwitch: isTwitching ? earTwitchAngle : 0
    )
}

private func tired(elapsed: TimeInterval, time: TimeInterval, isAnimated: Bool) -> CatFrame {
    let tail = 12 + (isAnimated ? 1.5 * wave(time, 5.6) : 0)
    guard isAnimated else { return CatFrame(eyes: .half, mouth: .flat, headDy: 0.9, earAngle: -16, tailAngle: tail) }
    let phase = elapsed.truncatingRemainder(dividingBy: tiredCycle)
    if phase >= tiredDozeFrom && phase < tiredJerkFrom {
        // Клюёт носом: глаза закрываются, голова медленно опускается
        let nod = min(1.5, 0.5 + 0.09 * (phase - tiredDozeFrom) / 0.07)
        return CatFrame(eyes: .closed, mouth: .flat, headDy: nod, earAngle: -20, tailAngle: tail)
    }
    if phase >= tiredJerkFrom && phase < tiredJerkUntil {
        // …и вздрагивает обратно
        return CatFrame(eyes: .open, mouth: .flat, headDy: -0.2, earAngle: -4, tailAngle: tail)
    }
    return CatFrame(eyes: .half, mouth: .flat, earAngle: -16, tailAngle: tail)
}

private func alerted(elapsed: TimeInterval, time: TimeInterval, isAnimated: Bool) -> CatFrame {
    let phase = elapsed.truncatingRemainder(dividingBy: alertCycle)
    let isJumping = isAnimated && phase < alertJump
    let isFlash = isAnimated && phase < alertFlashesUntil && phase.truncatingRemainder(dividingBy: alertFlashPeriod) < alertFlashOn
    return CatFrame(
        eyes: .wide, mouth: .o, headDy: isJumping ? -1.6 : -0.8, earAngle: 8,
        tailAngle: -14 + (isAnimated ? 3 * wave(time, alertTailPeriod) : 0),
        isTailPuffed: true, isAlertFlash: isFlash
    )
}

private func sleeping(time: TimeInterval, isAnimated: Bool) -> CatFrame {
    guard isAnimated else {
        let zs = [CatZ(x: 28.4, y: 7.6, size: 1.5, opacity: 1), CatZ(x: 29.0, y: 4.6, size: 2.0, opacity: 0.85)]
        return CatFrame(eyes: .sleep, mouth: .sleep, headDy: 1.2, earAngle: -7, tailAngle: 18, bubbleRadius: 1.1, zs: zs)
    }
    let breath = wave(time, sleepBreath)
    return CatFrame(
        eyes: .sleep, mouth: .sleep, headDy: 1.15 + 0.25 * breath, earAngle: -7, tailAngle: 18 + 1.2 * breath,
        bubbleRadius: 0.95 + 0.4 * breath, zs: [floatingZ(time: time), floatingZ(time: time + zOffset)]
    )
}

/** «z» всплывает, покачиваясь и растя, появляется и тает. */
private func floatingZ(time: TimeInterval) -> CatZ {
    let q = time.truncatingRemainder(dividingBy: zPeriod) / zPeriod
    let opacity = q < 0.15 ? q / 0.15 : (q > 0.75 ? (1 - q) / 0.25 : 1)
    return CatZ(x: 28.5 + 0.45 * sin(q * 2 * .pi), y: 10.5 - q * 6, size: 1.4 + q * 0.7, opacity: opacity)
}

private func isAttentionBouncing(_ elapsed: TimeInterval) -> Bool {
    elapsed.truncatingRemainder(dividingBy: attentionCycle) < attentionBounceWindow
}

private func wave(_ time: TimeInterval, _ period: TimeInterval) -> Double {
    sin(2 * .pi * time / period)
}

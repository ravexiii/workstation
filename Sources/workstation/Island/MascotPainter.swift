import SwiftUI
import WorkStationKit

// Внешность маскота — маленький экранчик на подставке с пиксельными глазами. Всё в долях стороны квадрата s,
// поэтому один рисунок годится и для ушка у выреза (~32 pt), и для раскрытого острова (100 pt).
/** Холст маскота больше его квадрата: прыжки, значок и свечение не обрезаются краем. */
let mascotCanvasScale: CGFloat = 1.4
// Мелкие детали (подставка, развёртка, значок, свечение) — только когда маскот крупный
private let detailSide: CGFloat = 44
private let bodyWidth: CGFloat = 0.80
private let bodyHeight: CGFloat = 0.62
private let bodyCorner: CGFloat = 0.13
private let screenInset: CGFloat = 0.055
private let screenChin: CGFloat = 0.035
private let screenCorner: CGFloat = 0.075
// Поворот головы: лицо сдвигается и чуть сужается, сбоку выглядывает задняя крышка
private let yawShift: CGFloat = 0.02
private let yawDepth: CGFloat = 0.045
private let yawSqueeze: CGFloat = 0.07
private let eyeSpacing: CGFloat = 0.30
private let eyeWidth: CGFloat = 0.15
private let eyeHeight: CGFloat = 0.46
private let eyeTravelX: CGFloat = 0.17
private let eyeTravelY: CGFloat = 0.22
private let eyePerspective: CGFloat = 0.12
private let bezelTop = Rgb(hex: 0xF4F5F7)
private let bezelBottom = Rgb(hex: 0xC5C8D0)
private let bezelBack = Rgb(hex: 0x7D818B)
private let standColor = Rgb(hex: 0x9EA2AB)
private let screenTop = Rgb(hex: 0x141924)
private let screenBottom = Rgb(hex: 0x07090D)

/** Всё, что нужно для одного кадра: поворот, глаза, настроение и движение тела. */
struct MascotFrame: Equatable {
    let yaw: Double
    let pitch: Double
    let eyeOpenness: Double
    let isPetted: Bool
    let mood: MascotMood
    /** Подъём в долях стороны маскота (вверх +) и сжатие — из moodMotion. */
    let lift: Double
    let scaleX: Double
    let scaleY: Double
    /** Время для бегущих точек; 0 — тело стоит. */
    let time: TimeInterval

    static let resting = MascotFrame(yaw: 0, pitch: 0, eyeOpenness: 1, isPetted: false, mood: .idle, lift: 0, scaleX: 1, scaleY: 1, time: 0)
}

/** Рисует маскота в середине холста size (сам маскот — size / mascotCanvasScale); y вниз, как в Canvas. */
struct MascotPainter {
    let frame: MascotFrame
    let style: MascotStyle

    init(frame: MascotFrame, idleColor: Rgb) {
        self.frame = frame
        style = MascotStyle(mood: frame.mood, idleColor: idleColor)
    }

    func draw(in context: GraphicsContext, size: CGSize) {
        let s = min(size.width, size.height) / mascotCanvasScale
        guard s > 0 else { return }
        let isLarge = s >= detailSide
        let yaw = CGFloat(frame.yaw)
        var ctx = context
        // С подставкой тело чуть выше середины, чтобы она поместилась
        ctx.translateBy(x: size.width / 2, y: size.height / 2 + s * (isLarge ? -0.04 : 0.02) - CGFloat(frame.lift) * s)
        ctx.scaleBy(x: CGFloat(frame.scaleX), y: CGFloat(frame.scaleY))

        let width = s * bodyWidth
        let height = s * bodyHeight
        let squeeze = 1 - abs(yaw) * yawSqueeze
        let front = CGRect(x: -width * squeeze / 2 + yaw * s * yawShift, y: -height / 2, width: width * squeeze, height: height)
        if isLarge {
            drawGlow(ctx, front: front, s: s)
            drawStand(ctx, front: front, s: s, yaw: yaw)
        }
        let back = CGRect(x: -width / 2 - yaw * s * yawDepth, y: -height / 2 + s * 0.01, width: width, height: height)
        ctx.fill(rounded(back, s * bodyCorner), with: .color(Color(bezelBack)))
        ctx.fill(
            rounded(front, s * bodyCorner),
            with: .linearGradient(Gradient(colors: [Color(bezelTop), Color(bezelBottom)]), startPoint: CGPoint(x: 0, y: front.minY), endPoint: CGPoint(x: 0, y: front.maxY))
        )
        let screen = CGRect(
            x: front.minX + s * screenInset,
            y: front.minY + s * screenInset,
            width: front.width - 2 * s * screenInset,
            height: front.height - 2 * s * screenInset - s * screenChin
        )
        drawScreen(ctx, screen: screen, s: s, squeeze: squeeze, isLarge: isLarge)
        if isLarge {
            drawChinLight(ctx, front: front, screen: screen, s: s)
            if let badge = style.badge { drawBadge(ctx, badge, front: front, s: s) }
        }
    }

    // MARK: - Части

    private func drawGlow(_ ctx: GraphicsContext, front: CGRect, s: CGFloat) {
        guard style.badge != nil || style.eyes != .open else { return }
        // Радиальный градиент вместо размытия: выглядит так же, а размытие на каждом кадре стоит дорого
        let halo = front.insetBy(dx: -s * 0.14, dy: -s * 0.16)
        ctx.fill(
            Path(ellipseIn: halo),
            with: .radialGradient(
                Gradient(colors: [Color(style.color).opacity(0.3), Color(style.color).opacity(0)]),
                center: CGPoint(x: halo.midX, y: halo.midY),
                startRadius: 0,
                endRadius: halo.width / 2
            )
        )
    }

    private func drawStand(_ ctx: GraphicsContext, front: CGRect, s: CGFloat, yaw: CGFloat) {
        let neck = CGRect(x: -s * 0.05 + yaw * s * 0.01, y: front.maxY - s * 0.01, width: s * 0.10, height: s * 0.08)
        let base = CGRect(x: -s * 0.17 + yaw * s * 0.015, y: front.maxY + s * 0.065, width: s * 0.34, height: s * 0.045)
        ctx.fill(Path(neck), with: .color(Color(standColor)))
        ctx.fill(rounded(base, s * 0.022), with: .color(Color(standColor)))
    }

    private func drawScreen(_ ctx: GraphicsContext, screen: CGRect, s: CGFloat, squeeze: CGFloat, isLarge: Bool) {
        let shape = rounded(screen, s * screenCorner)
        ctx.fill(shape, with: .linearGradient(Gradient(colors: [Color(screenTop), Color(screenBottom)]), startPoint: CGPoint(x: 0, y: screen.minY), endPoint: CGPoint(x: 0, y: screen.maxY)))
        var inside = ctx
        inside.clip(to: shape)
        drawEyes(inside, screen: screen, s: s, squeeze: squeeze, isLarge: isLarge)
        guard isLarge else { return }
        // Развёртка и блик — «настоящий» маленький LCD
        for y in stride(from: screen.minY + 1, to: screen.maxY, by: 2.5) {
            inside.fill(Path(CGRect(x: screen.minX, y: y, width: screen.width, height: 0.9)), with: .color(.black.opacity(0.22)))
        }
        var glare = Path()
        glare.move(to: CGPoint(x: screen.minX + screen.width * 0.55, y: screen.minY))
        glare.addLine(to: CGPoint(x: screen.minX + screen.width * 0.80, y: screen.minY))
        glare.addLine(to: CGPoint(x: screen.minX + screen.width * 0.45, y: screen.maxY))
        glare.addLine(to: CGPoint(x: screen.minX + screen.width * 0.20, y: screen.maxY))
        glare.closeSubpath()
        inside.fill(glare, with: .color(.white.opacity(0.04)))
    }

    private func drawEyes(_ ctx: GraphicsContext, screen: CGRect, s: CGFloat, squeeze: CGFloat, isLarge: Bool) {
        let yaw = CGFloat(frame.yaw)
        let center = CGPoint(
            x: screen.midX + yaw * screen.width * eyeTravelX,
            y: screen.midY - CGFloat(frame.pitch) * screen.height * eyeTravelY
        )
        let eyes = frame.isPetted ? MascotEyes.happy : style.eyes
        let color = Color(style.color)
        for side: CGFloat in [-1, 1] {
            // Поворот вправо — правый глаз дальше и чуть меньше
            let scale = 1 - side * yaw * eyePerspective
            let eyeCenter = CGPoint(x: center.x + side * screen.width * eyeSpacing * squeeze / 2, y: center.y)
            let width = screen.width * eyeWidth * scale
            let height = screen.height * eyeHeight * scale
            // Свечение пикселя — тот же глаз, крупнее и прозрачнее, под ним: без фильтров, у маленького маскота не нужно
            if isLarge {
                drawEye(ctx, eyes, at: eyeCenter, width: width * 1.5, height: height * 1.25, color: color.opacity(0.22))
            }
            drawEye(ctx, eyes, at: eyeCenter, width: width, height: height, color: color)
        }
    }

    private func drawEye(_ ctx: GraphicsContext, _ eyes: MascotEyes, at c: CGPoint, width w: CGFloat, height h: CGFloat, color: Color) {
        let openness = CGFloat(frame.eyeOpenness)
        switch eyes {
        case .open:
            ctx.fill(pixelEye(at: c, width: w, height: max(h * openness, w * 0.3)), with: .color(color))
        case .wide:
            ctx.fill(pixelEye(at: c, width: w * 1.18, height: max(h * 1.12 * openness, w * 0.3)), with: .color(color))
        case .tired:
            let lidded = max(h * 0.42 * openness, w * 0.3)
            ctx.fill(pixelEye(at: CGPoint(x: c.x, y: c.y + h * 0.14), width: w, height: lidded), with: .color(color))
        case .flat:
            ctx.fill(pixelEye(at: c, width: w * 1.3, height: max(h * 0.2, w * 0.3)), with: .color(color))
        case .happy:
            var arc = Path()
            arc.move(to: CGPoint(x: c.x - w * 0.62, y: c.y + h * 0.14))
            arc.addLine(to: CGPoint(x: c.x, y: c.y - h * 0.2))
            arc.addLine(to: CGPoint(x: c.x + w * 0.62, y: c.y + h * 0.14))
            ctx.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: w * 0.42, lineCap: .round, lineJoin: .round))
        }
    }

    /** Глаз-«пиксель»: почти квадратные углы, как у точки на LCD. */
    private func pixelEye(at c: CGPoint, width w: CGFloat, height h: CGFloat) -> Path {
        rounded(CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h), min(w * 0.28, h / 2))
    }

    private func drawChinLight(_ ctx: GraphicsContext, front: CGRect, screen: CGRect, s: CGFloat) {
        let y = (screen.maxY + front.maxY) / 2
        let r = s * 0.012
        ctx.fill(Path(ellipseIn: CGRect(x: front.midX - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(Color(style.color).opacity(0.85)))
    }

    private func drawBadge(_ ctx: GraphicsContext, _ badge: MascotBadge, front: CGRect, s: CGFloat) {
        let r = s * 0.11
        let c = CGPoint(x: front.maxX - s * 0.02, y: front.minY + s * 0.01)
        let circle = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        ctx.fill(circle, with: .color(Color(style.color)))
        ctx.stroke(circle, with: .color(.black), lineWidth: s * 0.02)
        let ink = Color.black.opacity(0.8)
        switch badge {
        case .exclamation:
            ctx.draw(Text("!").font(.system(size: r * 1.4, weight: .black, design: .rounded)).foregroundColor(ink), at: c)
        case .dots:
            // Бегущие точки: работает
            for index in 0..<3 {
                let alpha = 0.3 + 0.7 * max(0, sin(frame.time * 6 - Double(index) * 0.9))
                let x = c.x + CGFloat(index - 1) * r * 0.55
                let dot = r * 0.18
                ctx.fill(Path(ellipseIn: CGRect(x: x - dot, y: c.y - dot, width: 2 * dot, height: 2 * dot)), with: .color(ink.opacity(alpha)))
            }
        case .envelope:
            var envelope = ctx.resolve(Image(systemName: "envelope.fill"))
            envelope.shading = .color(ink)
            ctx.draw(envelope, in: CGRect(x: c.x - r * 0.6, y: c.y - r * 0.45, width: r * 1.2, height: r * 0.9))
        }
    }

    private func rounded(_ rect: CGRect, _ radius: CGFloat) -> Path {
        Path(roundedRect: rect, cornerRadius: max(0, min(radius, rect.width / 2, rect.height / 2)), style: .continuous)
    }
}

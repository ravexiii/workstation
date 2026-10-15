import SwiftUI
import WorkStationKit

// Кошечка-трудяга из макета: всё в его единицах (y вниз), край острова — y = 2, середина — x = 13.
// Холст больше макета: подпрыгнувшая голова, опущенный во сне подбородок и хвост не обрезаются
let catViewMinX: CGFloat = -8
let catViewMinY: CGFloat = -3
let catViewWidth: CGFloat = 42
let catViewHeight: CGFloat = 24
/** Где лапки держатся за остров, в единицах макета. */
let catAnchorUnit = CGPoint(x: 13, y: 2)

private let ink = Color(Rgb(hex: 0x3A302B))
private let fur = Color(Rgb(hex: 0xFFFAF3))
private let ginger = Color(Rgb(hex: 0xF2A65A))
private let blush = Color(Rgb(hex: 0xF7A8B3))
private let pupil = Color(Rgb(hex: 0x2A211D))
private let nose = Color(Rgb(hex: 0xF08AA0))
private let mouthInside = Color(Rgb(hex: 0x9B3443))
private let helmet = Color(Rgb(hex: 0xF6C52C))
private let helmetBand = Color(Rgb(hex: 0xD99E0E))
private let helmetRidge = Color(Rgb(hex: 0xE3AD14))
private let helmetShine = Color(Rgb(hex: 0xFFF2A6))
private let earHole = Color(Rgb(hex: 0x5C3F06))
private let innerEar = Color(Rgb(hex: 0xF7B4BF))
private let claws = Color(Rgb(hex: 0xFF6FA5))
private let alertStroke = Color(Rgb(hex: 0xFF7A1A))
private let dream = Color(Rgb(hex: 0xB9CDFA))
private let leftEye = CGPoint(x: 8.6, y: 11)
private let rightEye = CGPoint(x: 17.4, y: 11)
private let arcSteps = 12

/**
 * Рисует кадр кошечки на холсте size (catViewWidth × catViewHeight единиц). Внешность — только здесь.
 * [isHeadOnly] — внутри тонкого острова: голова в каске, без лапок и хвоста.
 */
struct CatPainter {
    let frame: CatFrame
    var isHeadOnly = false

    func draw(in context: GraphicsContext, size: CGSize) {
        let scale = size.width / catViewWidth
        guard scale > 0 else { return }
        var ctx = context
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -catViewMinX, y: -catViewMinY)
        // Раскачивается вокруг лапок: они держатся за край и остаются на месте
        ctx.translateBy(x: catAnchorUnit.x, y: catAnchorUnit.y)
        ctx.rotate(by: .degrees(frame.swing))
        ctx.translateBy(x: -catAnchorUnit.x, y: -catAnchorUnit.y)
        if !isHeadOnly {
            drawTail(ctx)
            drawArms(ctx)
        }
        var head = ctx
        head.translateBy(x: 0, y: frame.headDy)
        drawHead(head)
        var face = head
        face.translateBy(x: frame.faceDx, y: 0)
        drawFace(face)
        drawHelmet(head)
        drawEar(head, at: CGPoint(x: 9, y: 3.3), angle: -22 + frame.earAngle, isGinger: true)
        drawEar(head, at: CGPoint(x: 17, y: 3.3), angle: 22 - frame.earAngle + frame.earTwitch, isGinger: false)
        if frame.isAlertFlash { drawAlert(head) }
        if !isHeadOnly { drawPaws(ctx) }
        drawZs(ctx)
    }

    // MARK: - Тело

    private func drawTail(_ ctx: GraphicsContext) {
        var tail = ctx
        tail.translateBy(x: 19.5, y: 16.6)
        tail.rotate(by: .degrees(frame.tailAngle))
        tail.translateBy(x: -19.5, y: -16.6)
        let width: CGFloat = frame.isTailPuffed ? 2.8 : 1.75
        var whole = Path()
        whole.move(to: p(19.5, 16.6))
        whole.addCurve(to: p(27.8, 11.6), control1: p(25, 18), control2: p(28.4, 15.6))
        whole.addCurve(to: p(29.8, 9.0), control1: p(27.5, 9.6), control2: p(28.8, 8.4))
        var tip = Path()
        tip.move(to: p(27.8, 11.6))
        tip.addCurve(to: p(29.8, 9.0), control1: p(27.5, 9.6), control2: p(28.8, 8.4))
        tail.stroke(whole, with: .color(ink), style: roundStroke(width + 0.95))
        tail.stroke(whole, with: .color(fur), style: roundStroke(width))
        tail.stroke(tip, with: .color(ginger), style: roundStroke(width))
    }

    private func drawArms(_ ctx: GraphicsContext) {
        var arms = Path()
        arms.move(to: p(-0.4, 3.0))
        arms.addLine(to: p(4.6, 10.0))
        arms.move(to: p(26.4, 3.0))
        arms.addLine(to: p(21.4, 10.0))
        ctx.stroke(arms, with: .color(ink), style: roundStroke(3.1))
        ctx.stroke(arms, with: .color(fur), style: roundStroke(2.1))
    }

    private func drawHead(_ ctx: GraphicsContext) {
        var head = Path()
        head.move(to: p(13, 4.8))
        head.addCurve(to: p(22.6, 11.8), control1: p(19.5, 4.8), control2: p(22.6, 8.2))
        head.addCurve(to: p(22.5, 12.9), control1: p(22.6, 12.2), control2: p(22.6, 12.5))
        // Щёчки зубчиками; addLines здесь нельзя — он начинает новый контур, и голова закрасилась бы клиньями
        for point in [p(23.4, 13.6), p(22.4, 14.4), p(23.0, 15.4), p(21.6, 15.6)] { head.addLine(to: point) }
        head.addCurve(to: p(13, 17.8), control1: p(20.6, 17.2), control2: p(17.4, 17.8))
        head.addCurve(to: p(4.4, 15.6), control1: p(8.6, 17.8), control2: p(5.4, 17.2))
        for point in [p(3.0, 15.4), p(3.6, 14.4), p(2.6, 13.6), p(3.5, 12.9)] { head.addLine(to: point) }
        head.addCurve(to: p(3.4, 11.8), control1: p(3.4, 12.5), control2: p(3.4, 12.2))
        head.addCurve(to: p(13, 4.8), control1: p(3.4, 8.2), control2: p(6.5, 4.8))
        head.closeSubpath()
        ctx.fill(head, with: .color(fur))
        ctx.stroke(head, with: .color(ink), style: StrokeStyle(lineWidth: 0.5, lineJoin: .round))
        for x in [6.3, 19.7] {
            ctx.fill(ellipse(CGPoint(x: x, y: 14.1), 1.3, 0.72), with: .color(blush.opacity(0.75)))
        }
    }

    private func drawFace(_ ctx: GraphicsContext) {
        var whiskers = Path()
        for (from, to) in [(p(4.4, 13.1), p(1.3, 12.3)), (p(4.4, 14.3), p(1.4, 14.7)), (p(21.6, 13.1), p(24.7, 12.3)), (p(21.6, 14.3), p(24.6, 14.7))] {
            whiskers.move(to: from)
            whiskers.addLine(to: to)
        }
        ctx.stroke(whiskers, with: .color(ink.opacity(0.85)), style: roundStroke(0.28))
        var eyes = ctx
        eyes.translateBy(x: frame.eyesDx, y: frame.eyesDy)
        CatEyesPainter(eyes: frame.eyes, isAngry: frame.isAngry).draw(eyes)
        drawMouth(ctx)
        if frame.bubbleRadius > 0 {
            let bubble = ellipse(CGPoint(x: 15.6, y: 13.2), frame.bubbleRadius, frame.bubbleRadius)
            ctx.fill(bubble, with: .color(dream.opacity(0.3)))
            ctx.stroke(bubble, with: .color(dream), lineWidth: 0.25)
        }
    }

    private func drawMouth(_ ctx: GraphicsContext) {
        var nosePath = Path()
        nosePath.move(to: p(12.15, 13.0))
        nosePath.addQuadCurve(to: p(13.85, 13.0), control: p(13, 12.7))
        nosePath.addQuadCurve(to: p(13, 13.95), control: p(13.7, 13.55))
        nosePath.addQuadCurve(to: p(12.15, 13.0), control: p(12.3, 13.55))
        nosePath.closeSubpath()
        ctx.fill(nosePath, with: .color(nose))
        ctx.stroke(nosePath, with: .color(ink), style: StrokeStyle(lineWidth: 0.28, lineJoin: .round))
        if frame.mouth == .o {
            let open = ellipse(CGPoint(x: 13, y: 15.0), 0.7, 0.85)
            ctx.fill(open, with: .color(mouthInside))
            ctx.stroke(open, with: .color(ink), lineWidth: 0.3)
        }
        if frame.mouth == .smirk {
            var fang = Path()
            fang.addLines([p(13.65, 14.55), p(14.3, 14.48), p(14.02, 15.2)])
            fang.closeSubpath()
            ctx.fill(fang, with: .color(.white))
            ctx.stroke(fang, with: .color(ink), style: StrokeStyle(lineWidth: 0.22, lineJoin: .round))
        }
        ctx.stroke(mouthLine(frame.mouth), with: .color(ink), style: roundStroke(0.36))
    }

    private func mouthLine(_ mouth: CatMouth) -> Path {
        var path = Path()
        let philtrumEnd: CGFloat = mouth == .o ? 14.2 : (mouth == .flat ? 14.4 : (mouth == .cute || mouth == .focus ? 14.35 : 14.3))
        path.move(to: p(13, 13.95))
        path.addLine(to: p(13, philtrumEnd))
        // Губки — две дуги от середины к уголкам
        func lips(_ left: CGPoint, _ leftControl: CGPoint, _ middle: CGPoint, _ rightControl: CGPoint, _ right: CGPoint) {
            path.move(to: left)
            path.addQuadCurve(to: middle, control: leftControl)
            path.addQuadCurve(to: right, control: rightControl)
        }
        switch mouth {
        case .cute: lips(p(11.5, 14.25), p(12.25, 15.2), p(13, 14.35), p(13.75, 15.2), p(14.5, 14.25))
        case .focus: lips(p(11.95, 14.4), p(12.48, 14.9), p(13, 14.35), p(13.52, 14.9), p(14.05, 14.4))
        case .flat: lips(p(11.7, 14.9), p(12.35, 14.45), p(13, 14.9), p(13.65, 15.35), p(14.3, 14.9))
        case .sleep: lips(p(12.0, 14.3), p(12.5, 14.75), p(13, 14.3), p(13.5, 14.75), p(14.0, 14.3))
        case .smirk: lips(p(11.6, 14.55), p(12.5, 14.95), p(13, 14.3), p(13.9, 14.85), p(15.0, 13.85))
        case .o: break
        }
        return path
    }

    // MARK: - Каска и ушки

    private func drawHelmet(_ ctx: GraphicsContext) {
        var dome = Path()
        dome.move(to: p(6.4, 7.0))
        dome.addCurve(to: p(13, 2.3), control1: p(6.4, 3.6), control2: p(9.2, 2.3))
        dome.addCurve(to: p(19.6, 7.0), control1: p(16.8, 2.3), control2: p(19.6, 3.6))
        dome.closeSubpath()
        ctx.fill(dome, with: .color(helmet))
        ctx.stroke(dome, with: .color(ink), style: StrokeStyle(lineWidth: 0.5, lineJoin: .round))
        ctx.fill(Path(CGRect(x: 6.75, y: 5.75, width: 12.5, height: 1.1)), with: .color(helmetBand))
        ctx.fill(Path(roundedRect: CGRect(x: 12.15, y: 2.55, width: 1.7, height: 4.3), cornerRadius: 0.5), with: .color(helmetRidge))
        let brim = Path(roundedRect: CGRect(x: 4.6, y: 6.4, width: 16.8, height: 1.6), cornerRadius: 0.8)
        ctx.fill(brim, with: .color(helmet))
        ctx.stroke(brim, with: .color(ink), lineWidth: 0.5)
        var shine = Path()
        shine.move(to: p(7.3, 5.5))
        shine.addCurve(to: p(8.1, 4.1), control1: p(7.4, 4.8), control2: p(7.7, 4.4))
        ctx.stroke(shine, with: .color(helmetShine), style: roundStroke(0.55))
    }

    /** Ушко торчит из дырки в каске: сама дырка, ушко, ободок дырки поверх. Левое — рыжее. */
    private func drawEar(_ ctx: GraphicsContext, at base: CGPoint, angle: Double, isGinger: Bool) {
        var ear = ctx
        ear.translateBy(x: base.x, y: base.y)
        ear.rotate(by: .degrees(angle))
        ear.fill(ellipse(CGPoint(x: 0, y: 0.05), 1.8, 0.62), with: .color(earHole))
        let shift: CGFloat = isGinger ? 0 : -0.2
        var outer = Path()
        outer.move(to: p(-1.5, 0.05))
        outer.addQuadCurve(to: p(-0.25 + shift, -3.6), control: p(-1.15 - (isGinger ? 0 : 0.05), -2.4))
        outer.addQuadCurve(to: p(0.45 + shift, -3.6), control: p(0.1 + shift, -4.0))
        outer.addQuadCurve(to: p(1.5, 0.05), control: p(1.2 - (isGinger ? 0 : 0.05), -2.4))
        outer.addQuadCurve(to: p(-1.5, 0.05), control: p(0, 0.5))
        outer.closeSubpath()
        ear.fill(outer, with: .color(isGinger ? ginger : fur))
        ear.stroke(outer, with: .color(ink), style: StrokeStyle(lineWidth: 0.5, lineJoin: .round))
        let innerShift: CGFloat = isGinger ? 0 : -0.05
        var inner = Path()
        inner.move(to: p(-0.8 + innerShift, -0.15))
        inner.addQuadCurve(to: p(0.05 + innerShift * 2, -2.85), control: p(-0.6 - (isGinger ? 0 : 0.1), -1.9))
        inner.addQuadCurve(to: p(0.85 + innerShift, -0.15), control: p(0.7 + innerShift * 2, -1.9))
        inner.addQuadCurve(to: p(-0.8 + innerShift, -0.15), control: p(0, 0.15))
        inner.closeSubpath()
        ear.fill(inner, with: .color(innerEar))
        // Ободок — нижние половинки двух эллипсов: внешнего и внутреннего
        var rim = Path()
        rim.move(to: p(-1.95, 0.05))
        addLowerArc(&rim, center: p(0, 0.05), rx: 1.95, ry: 0.82, leftToRight: true)
        rim.addLine(to: p(1.78, 0.05))
        addLowerArc(&rim, center: p(0, 0.05), rx: 1.78, ry: 0.6, leftToRight: false)
        rim.closeSubpath()
        ear.fill(rim, with: .color(helmet))
        ear.stroke(rim, with: .color(ink), style: StrokeStyle(lineWidth: 0.3, lineJoin: .round))
    }

    private func drawAlert(_ ctx: GraphicsContext) {
        var strokes = Path()
        for (from, to) in [(p(6.3, 2.9), p(4.7, 1.7)), (p(11.5, 2.2), p(11.1, 0.6)), (p(13, 1.8), p(13, -0.1)), (p(14.5, 2.2), p(14.9, 0.6)), (p(19.7, 2.9), p(21.3, 1.7))] {
            strokes.move(to: from)
            strokes.addLine(to: to)
        }
        ctx.stroke(strokes, with: .color(alertStroke), style: roundStroke(0.55))
    }

    // MARK: - Лапки и сон

    private func drawPaws(_ ctx: GraphicsContext) {
        if frame.hasClaws {
            // Розовые коготки впиваются в край острова — «за работой»
            var clawPath = Path()
            let tips: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (-2.27, 1.2, -2.25, 0.25, -1.73, -0.15, -1.9, 0.5), (-0.72, 0.8, -0.7, -0.15, -0.18, -0.55, -0.35, 0.1),
                (0.83, 1.2, 0.85, 0.25, 1.37, -0.15, 1.2, 0.5), (28.27, 1.2, 28.25, 0.25, 27.73, -0.15, 27.9, 0.5),
                (26.72, 0.8, 26.7, -0.15, 26.18, -0.55, 26.35, 0.1), (25.17, 1.2, 25.15, 0.25, 24.63, -0.15, 24.8, 0.5),
            ]
            for (x0, y0, c1x, c1y, tx, ty, c2x, c2y) in tips {
                clawPath.move(to: p(x0, y0))
                clawPath.addQuadCurve(to: p(tx, ty), control: p(c1x, c1y))
                clawPath.addQuadCurve(to: p(x0 + (x0 < 13 ? 0.64 : -0.64), y0), control: p(c2x, c2y))
                clawPath.closeSubpath()
            }
            ctx.fill(clawPath, with: .color(claws))
            ctx.stroke(clawPath, with: .color(ink), style: StrokeStyle(lineWidth: 0.18, lineJoin: .round))
        }
        for x in [-0.4, 26.4] {
            let paw = ellipse(CGPoint(x: x, y: 2.15), 2.3, 1.6)
            ctx.fill(paw, with: .color(fur))
            ctx.stroke(paw, with: .color(ink), lineWidth: 0.5)
        }
        var toes = Path()
        for x in [-1.2, 0.4, 25.6, 27.2] {
            toes.move(to: p(x, 0.75))
            toes.addLine(to: p(x, 1.55))
        }
        ctx.stroke(toes, with: .color(ink), style: roundStroke(0.35))
    }

    private func drawZs(_ ctx: GraphicsContext) {
        for z in frame.zs {
            var letter = Path()
            letter.move(to: p(z.x, z.y))
            letter.addLine(to: p(z.x + z.size, z.y))
            letter.addLine(to: p(z.x, z.y + z.size))
            letter.addLine(to: p(z.x + z.size, z.y + z.size))
            ctx.stroke(letter, with: .color(dream.opacity(z.opacity)), style: StrokeStyle(lineWidth: 0.42, lineCap: .round, lineJoin: .round))
        }
    }
}

/** Глаза кошечки — у каждого состояния свои: открытые с бликами, прищур, полуприкрытые, закрытые дугами. */
private struct CatEyesPainter {
    let eyes: CatEyes
    let isAngry: Bool

    func draw(_ ctx: GraphicsContext) {
        switch eyes {
        case .open: drawRound(ctx, rx: 1.45, ry: 1.8, dy: 0, big: (0.5, -0.65, 0.55), small: (-0.5, 0.7, 0.25))
        case .focus: drawRound(ctx, rx: 1.4, ry: 1.45, dy: 0.2, big: (0.45, -0.45, 0.45), small: (-0.45, 0.6, 0.2))
        case .wide: drawRound(ctx, rx: 1.75, ry: 2.15, dy: -0.1, big: (0.6, -0.8, 0.68), small: (-0.6, 0.85, 0.3))
        case .grit: drawGrit(ctx)
        case .half: drawHalf(ctx)
        case .closed: drawArcs(ctx, y: 11.35, control: 11.8)
        case .sleep: drawArcs(ctx, y: 11.1, control: 12.7)
        }
        if eyes == .focus { drawBrows(ctx, [(p(7.3, 8.85), p(9.8, 9.4)), (p(18.7, 8.85), p(16.2, 9.4))], width: 0.42) }
        // Сердитые бровки «за работой» — и когда моргает
        if isAngry { drawBrows(ctx, [(p(6.85, 8.65), p(10.1, 9.85)), (p(19.15, 8.65), p(15.9, 9.85))], width: 0.65) }
    }

    private func drawRound(_ ctx: GraphicsContext, rx: CGFloat, ry: CGFloat, dy: CGFloat, big: (CGFloat, CGFloat, CGFloat), small: (CGFloat, CGFloat, CGFloat)) {
        for center in [leftEye, rightEye] {
            let c = CGPoint(x: center.x, y: center.y + dy)
            ctx.fill(ellipse(c, rx, ry), with: .color(pupil))
            highlight(ctx, CGPoint(x: c.x + big.0, y: c.y + big.1), big.2)
            highlight(ctx, CGPoint(x: c.x + small.0, y: c.y + small.1), small.2)
        }
    }

    private func drawGrit(_ ctx: GraphicsContext) {
        var fill = Path()
        fill.addLines([p(7.15, 10.45), p(10.05, 11.05), p(10.05, 11.2)])
        addLowerArc(&fill, center: p(8.6, 11.2), rx: 1.45, ry: 1.45, leftToRight: false)
        fill.closeSubpath()
        fill.move(to: p(18.85, 10.45))
        fill.addLine(to: p(15.95, 11.05))
        fill.addLine(to: p(15.95, 11.2))
        addLowerArc(&fill, center: p(17.4, 11.2), rx: 1.45, ry: 1.45, leftToRight: true)
        fill.closeSubpath()
        ctx.fill(fill, with: .color(pupil))
        var lids = Path()
        lids.move(to: p(6.9, 10.38))
        lids.addLine(to: p(10.25, 11.08))
        lids.move(to: p(19.1, 10.38))
        lids.addLine(to: p(15.75, 11.08))
        ctx.stroke(lids, with: .color(pupil), style: roundStroke(0.5))
        for (x, y, r) in [(9.05, 11.6, 0.42), (8.1, 12.05, 0.18), (17.85, 11.6, 0.42), (16.9, 12.05, 0.18)] as [(CGFloat, CGFloat, CGFloat)] {
            highlight(ctx, p(x, y), r)
        }
    }

    private func drawHalf(_ ctx: GraphicsContext) {
        let y: CGFloat = 11.3
        var fill = Path()
        var lids = Path()
        for center in [leftEye, rightEye] {
            fill.move(to: p(center.x - 1.45, y))
            addLowerArc(&fill, center: p(center.x, y), rx: 1.45, ry: 1.55, leftToRight: true)
            fill.closeSubpath()
            lids.move(to: p(center.x - 1.75, y))
            lids.addLine(to: p(center.x + 1.75, y))
        }
        ctx.fill(fill, with: .color(pupil))
        ctx.stroke(lids, with: .color(pupil), style: roundStroke(0.5))
        for center in [leftEye, rightEye] { highlight(ctx, p(center.x + 0.5, y + 0.65), 0.3) }
    }

    private func drawArcs(_ ctx: GraphicsContext, y: CGFloat, control: CGFloat) {
        var lids = Path()
        for center in [leftEye, rightEye] {
            lids.move(to: p(center.x - 1.55, y))
            lids.addQuadCurve(to: p(center.x + 1.55, y), control: p(center.x, control))
        }
        ctx.stroke(lids, with: .color(pupil), style: roundStroke(0.5))
    }

    private func drawBrows(_ ctx: GraphicsContext, _ lines: [(CGPoint, CGPoint)], width: CGFloat) {
        var brows = Path()
        for (from, to) in lines {
            brows.move(to: from)
            brows.addLine(to: to)
        }
        ctx.stroke(brows, with: .color(ink), style: roundStroke(width))
    }

    private func highlight(_ ctx: GraphicsContext, _ center: CGPoint, _ radius: CGFloat) {
        ctx.fill(ellipse(center, radius, radius), with: .color(.white))
    }
}

// MARK: - Помощники

private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    CGPoint(x: x, y: y)
}

private func roundStroke(_ width: CGFloat) -> StrokeStyle {
    StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
}

private func ellipse(_ center: CGPoint, _ rx: CGFloat, _ ry: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: center.x - rx, y: center.y - ry, width: 2 * rx, height: 2 * ry))
}

/** Нижняя половина эллипса (y вниз) — отрезками; [leftToRight] — откуда куда идёт дуга. */
private func addLowerArc(_ path: inout Path, center: CGPoint, rx: CGFloat, ry: CGFloat, leftToRight: Bool) {
    for step in 1...arcSteps {
        let fraction = CGFloat(step) / CGFloat(arcSteps)
        let angle = CGFloat.pi * (leftToRight ? 1 - fraction : fraction)
        path.addLine(to: CGPoint(x: center.x + rx * cos(angle), y: center.y + ry * sin(angle)))
    }
}

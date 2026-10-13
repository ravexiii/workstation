import CoreGraphics
import CoreText
import Foundation

enum TextAlign { case left, center, right }

/** Аналог android.graphics.Paint для текста: шрифт, цвет, трекинг и выравнивание. */
struct TextStyle {
    let font: CTFont
    let color: CGColor
    let align: TextAlign
    private let kern: CGFloat

    init(size: CGFloat, color: CGColor, bold: Bool = false, letterSpacing: CGFloat = 0, align: TextAlign = .left) {
        font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        self.color = color
        self.align = align
        // letterSpacing у Paint задаётся в em, kern у CoreText — в пунктах
        kern = letterSpacing * size
    }

    var ascent: CGFloat { CTFontGetAscent(font) }

    /** Высота заглавных и цифр — по ней строку центруют по вертикали. */
    var capHeight: CGFloat { CTFontGetCapHeight(font) }

    /** Как Paint.fontSpacing: рекомендуемое расстояние между базовыми линиями. */
    var lineHeight: CGFloat { CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font) }

    func measure(_ text: String) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line(text), nil, nil, nil))
    }

    /** Одна строка не шире [maxWidth]; лишнее обрезается многоточием. */
    func fit(_ text: String, maxWidth: CGFloat) -> String {
        wrapText(text, maxWidth: maxWidth, maxLines: 1, measure: measure).first ?? ""
    }

    /** Рисует строку с базовой линией [baseline]; [x] — точка привязки согласно [align]. */
    func draw(_ text: String, x: CGFloat, baseline: CGFloat, in context: CGContext) {
        let ctLine = line(text)
        let width = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
        let left: CGFloat
        switch align {
        case .left: left = x
        case .center: left = x - width / 2
        case .right: left = x - width
        }
        context.textPosition = CGPoint(x: left, y: baseline)
        CTLineDraw(ctLine, context)
    }

    private func line(_ text: String) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): kern,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }
}

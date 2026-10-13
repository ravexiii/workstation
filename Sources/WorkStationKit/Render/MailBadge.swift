import CoreGraphics
import Foundation

private let badgeHeight: CGFloat = 44
private let horizontalPadding: CGFloat = 14
private let iconWidth: CGFloat = 30
private let iconHeight: CGFloat = 21
private let iconLineWidth: CGFloat = 2.5
private let iconCornerRadius: CGFloat = 3
// Где сходятся линии клапана конверта — чуть ниже середины
private let iconFlapDepth: CGFloat = 0.55
private let iconTextSpacing: CGFloat = 10
// Больше двух цифр в углу не поместится, а «99+» и так значит «пора разобрать почту»
private let maxShownCount = 99

private let loginRequiredText = "вход"
private let unavailableText = "—"

/**
 * Значок почты в правом верхнем углу каждой страницы: конверт и число непрочитанных писем без Jira.
 * Есть непрочитанные — значок цвета компании, как бейдж уведомлений; нет — тональный серый.
 */
struct MailBadge {
    private let textSize: CGFloat = 26
    let palette: LcdPalette

    static func text(_ status: MailStatus) -> String {
        switch status {
        case .unread(let count): return count > maxShownCount ? "\(maxShownCount)+" : "\(count)"
        case .loginRequired: return loginRequiredText
        case .unavailable: return unavailableText
        }
    }

    /** Рисует значок, прижатый к [right] и отцентрованный по высоте на [centerY]. */
    func draw(_ status: MailStatus, right: CGFloat, centerY: CGFloat, in context: CGContext) {
        let (fill, foreground) = colors(status)
        let style = TextStyle(size: textSize, color: foreground, bold: true)
        let text = Self.text(status)
        let width = horizontalPadding * 2 + iconWidth + iconTextSpacing + style.measure(text)
        let badge = CGRect(x: right - width, y: centerY - badgeHeight / 2, width: width, height: badgeHeight)
        context.addPath(CGPath(roundedRect: badge, cornerWidth: badgeHeight / 2, cornerHeight: badgeHeight / 2, transform: nil))
        context.setFillColor(fill)
        context.fillPath()

        let icon = CGRect(x: badge.minX + horizontalPadding, y: centerY - iconHeight / 2, width: iconWidth, height: iconHeight)
        drawEnvelope(icon, color: foreground, in: context)
        style.draw(text, x: icon.maxX + iconTextSpacing, baseline: centerY + style.capHeight / 2, in: context)
    }

    private func drawEnvelope(_ rect: CGRect, color: CGColor, in context: CGContext) {
        let body = rect.insetBy(dx: iconLineWidth / 2, dy: iconLineWidth / 2)
        context.setStrokeColor(color)
        context.setLineWidth(iconLineWidth)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.addPath(CGPath(roundedRect: body, cornerWidth: iconCornerRadius, cornerHeight: iconCornerRadius, transform: nil))
        context.move(to: CGPoint(x: body.minX, y: body.minY))
        context.addLine(to: CGPoint(x: body.midX, y: body.minY + body.height * iconFlapDepth))
        context.addLine(to: CGPoint(x: body.maxX, y: body.minY))
        context.strokePath()
    }

    private func colors(_ status: MailStatus) -> (fill: CGColor, foreground: CGColor) {
        switch status {
        case .unread(let count) where count > 0: return (palette.accent, palette.onAccent)
        case .unread: return (palette.card, palette.textSecondary)
        case .loginRequired: return (palette.card, palette.warning)
        case .unavailable: return (palette.card, palette.idle)
        }
    }
}

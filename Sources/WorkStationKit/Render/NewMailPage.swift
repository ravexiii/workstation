import CoreGraphics
import Foundation

private let title = "Новое письмо"
private let noSubject = "(без темы)"
private let senderMaxLines = 2
private let subjectMaxLines = 3
private let headerGap: CGFloat = 24
private let dividerHeight: CGFloat = 2
private let sectionGap: CGFloat = 28
private let footerHeight: CGFloat = 72
private let contentWidth = CGFloat(pageWidth) - 2 * pagePadding
// Письмо — в карточке Material 3: большое скругление (16) × 1.5 под размер LCD
private let cardPadding: CGFloat = 24
private let cardRadius: CGFloat = 24
private let cardBottomGap: CGFloat = 8
private let innerLeft = pagePadding + cardPadding
private let innerWidth = contentWidth - 2 * cardPadding
// Аватар с первой буквой отправителя — как в почтовых клиентах
private let avatarSize: CGFloat = 64
private let avatarGap: CGFloat = 16

/**
 * Всплывашка о новом письме — на весь экран, пока LCD не вернётся к доске: от кого, когда, тема и начало текста.
 * Шапка как у доски, со значком почты в углу.
 */
struct NewMailPage {
    private let palette: LcdPalette
    private let mailBadge: MailBadge
    private var titleStyle: TextStyle { TextStyle(size: 44, color: palette.textPrimary, bold: true) }
    private var senderStyle: TextStyle { TextStyle(size: 34, color: palette.textPrimary, bold: true) }
    private var timeStyle: TextStyle { TextStyle(size: 24, color: palette.textSecondary) }
    private var subjectStyle: TextStyle { TextStyle(size: 38, color: palette.textPrimary, bold: true) }
    private var previewStyle: TextStyle { TextStyle(size: 30, color: palette.textSecondary) }
    private var footerStyle: TextStyle { TextStyle(size: 22, color: palette.textSecondary) }

    init(seed: Rgb = defaultSeedColor) {
        palette = LcdPalette(theme: MaterialTheme(seed: seed))
        mailBadge = MailBadge(palette: palette)
    }

    /** [shownFor] — сколько секунд всплывашка на экране, для подписи внизу. */
    func render(_ mail: NewMail, status: MailStatus?, shownFor seconds: Int, now: Date = Date()) throws -> Data {
        let context = try makePageCanvas(background: palette.background)
        let cardTop = drawHeader(status, in: context)
        let cardBottom = CGFloat(pageHeight) - footerHeight - cardBottomGap
        let card = CGRect(x: pagePadding, y: cardTop, width: contentWidth, height: cardBottom - cardTop)
        context.addPath(CGPath(roundedRect: card, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil))
        context.setFillColor(palette.card)
        context.fillPath()

        var top = drawSender(mail, now: now, top: cardTop + cardPadding, in: context) + sectionGap
        let subject = mail.subject.isEmpty ? noSubject : mail.subject
        top = drawLines(wrap(subject, style: subjectStyle, width: innerWidth, maxLines: subjectMaxLines), style: subjectStyle, left: innerLeft, top: top, in: context) + sectionGap
        let previewLines = Int((cardBottom - cardPadding - top) / previewStyle.lineHeight)
        if let preview = mail.preview, previewLines > 0 {
            drawLines(wrap(preview, style: previewStyle, width: innerWidth, maxLines: previewLines), style: previewStyle, left: innerLeft, top: top, in: context)
        }
        footerStyle.draw("Через \(seconds) с — снова доска", x: pagePadding, baseline: CGFloat(pageHeight) - pagePadding, in: context)

        guard let image = context.makeImage() else { throw RenderError.contextUnavailable }
        return try encodePng(image)
    }

    /** @return верх содержимого под шапкой */
    private func drawHeader(_ status: MailStatus?, in context: CGContext) -> CGFloat {
        titleStyle.draw(title, x: pagePadding, baseline: pagePadding + titleStyle.ascent, in: context)
        if let status {
            let centerY = pagePadding + titleStyle.ascent - titleStyle.capHeight / 2
            mailBadge.draw(status, right: CGFloat(pageWidth) - pagePadding, centerY: centerY, in: context)
        }
        let dividerTop = pagePadding + titleStyle.lineHeight + headerGap / 2
        context.setFillColor(palette.divider)
        context.fill(CGRect(x: pagePadding, y: dividerTop, width: contentWidth, height: dividerHeight))
        return dividerTop + dividerHeight + headerGap / 2
    }

    /** Аватар с буквой и справа от него — отправитель и время. @return низ блока */
    private func drawSender(_ mail: NewMail, now: Date, top: CGFloat, in context: CGContext) -> CGFloat {
        let avatar = CGRect(x: innerLeft, y: top, width: avatarSize, height: avatarSize)
        context.setFillColor(palette.chip)
        context.fillEllipse(in: avatar)
        let initial = mail.sender.first.map { String($0).uppercased() } ?? "?"
        let initialStyle = TextStyle(size: 30, color: palette.onChip, bold: true, align: .center)
        initialStyle.draw(initial, x: avatar.midX, baseline: avatar.midY + initialStyle.capHeight / 2, in: context)

        let textLeft = innerLeft + avatarSize + avatarGap
        let textWidth = innerWidth - avatarSize - avatarGap
        var lineTop = drawLines(wrap(mail.sender, style: senderStyle, width: textWidth, maxLines: senderMaxLines), style: senderStyle, left: textLeft, top: top, in: context)
        lineTop = drawLines([receivedText(mail.receivedAt, now: now)], style: timeStyle, left: textLeft, top: lineTop, in: context)
        return max(lineTop, avatar.maxY)
    }

    /** «19:42» сегодня, «8 октября, 19:42» — раньше. */
    private func receivedText(_ date: Date, now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "HH:mm" : "d MMMM, HH:mm"
        return formatter.string(from: date)
    }

    private func wrap(_ text: String, style: TextStyle, width: CGFloat, maxLines: Int) -> [String] {
        wrapText(text, maxWidth: width, maxLines: maxLines, measure: style.measure)
    }

    /** @return верх следующей строки */
    @discardableResult
    private func drawLines(_ lines: [String], style: TextStyle, left: CGFloat, top: CGFloat, in context: CGContext) -> CGFloat {
        var lineTop = top
        for line in lines {
            style.draw(line, x: left, baseline: lineTop + style.ascent, in: context)
            lineTop += style.lineHeight
        }
        return lineTop
    }
}

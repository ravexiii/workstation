import CoreGraphics
import Foundation

private let cardPadding: CGFloat = 16
// Большое скругление Material 3 (16) × 1.5 под размер LCD
private let cornerRadius: CGFloat = 24
private let sectionGap: CGFloat = 12
private let gaugeColumns = 3
private let gaugeSpacing: CGFloat = 16
private let barGap: CGFloat = 6
private let barHeight: CGFloat = 8
private let noteGap: CGFloat = 4
private let dotRadius: CGFloat = 6
private let dotSpacing: CGFloat = 8
private let labelValueSpacing: CGFloat = 12
// Пороги цвета полос: как светофор, жёлтый — пора притормозить, красный — лимит/контекст почти кончились
private let warningPercent = 70
private let criticalPercent = 90

private let title = "Claude"
private let serviceLabel = "Claude Code"
private let missingValue = "нет данных"

/**
 * Карточка Claude внизу каждой страницы: состояние сессий в заголовке, лимиты 5 ч / неделя и контекст —
 * три мини-шкалы в одну строку, ниже статус Claude Code со status.claude.com.
 * Шкалы без данных не рисуются: лимиты Claude Code знает только при входе через подписку claude.ai,
 * а контекста нет без живой сессии. Нет ни одной — строки шкал нет совсем.
 */
struct ClaudeCard {
    private struct Gauge {
        let label: String
        let percent: Int
        let note: String?
    }

    private var titleStyle: TextStyle { TextStyle(size: 26, color: palette.claude, bold: true) }
    private var stateStyle: TextStyle { TextStyle(size: 20, color: palette.textPrimary, align: .right) }
    private var labelStyle: TextStyle { TextStyle(size: 20, color: palette.textSecondary) }
    private var percentStyle: TextStyle { TextStyle(size: 20, color: palette.textPrimary, bold: true, align: .right) }
    private var gaugeNoteStyle: TextStyle { TextStyle(size: 17, color: palette.textSecondary) }
    private var valueStyle: TextStyle { TextStyle(size: 20, color: palette.textPrimary, bold: true, align: .right) }
    private var missingStyle: TextStyle { TextStyle(size: 20, color: palette.textSecondary, align: .right) }
    private var incidentStyle: TextStyle { TextStyle(size: 17, color: palette.textSecondary) }
    private let timeFormatter = makeFormatter("HH:mm")
    private let dayTimeFormatter = makeFormatter("EE HH:mm")

    let left: CGFloat
    let width: CGFloat
    let palette: LcdPalette

    func height(_ status: ClaudeStatus) -> CGFloat {
        let gaugesHeight = gauges(status).isEmpty ? 0 : gaugeHeight + sectionGap
        let incidentHeight = status.service?.incident == nil ? 0 : noteGap + incidentStyle.lineHeight
        return cardPadding * 2 + titleStyle.lineHeight + sectionGap + gaugesHeight + labelStyle.lineHeight + incidentHeight
    }

    func draw(_ status: ClaudeStatus, top: CGFloat, in context: CGContext) {
        let card = CGRect(x: left, y: top, width: width, height: height(status))
        context.addPath(CGPath(roundedRect: card, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        context.setFillColor(palette.card)
        context.fillPath()

        let innerLeft = left + cardPadding
        let innerRight = left + width - cardPadding
        var rowTop = top + cardPadding
        drawHeader(status.activity, top: rowTop, left: innerLeft, right: innerRight, in: context)
        rowTop += titleStyle.lineHeight + sectionGap

        let gauges = gauges(status)
        if !gauges.isEmpty {
            let columnWidth = (innerRight - innerLeft - gaugeSpacing * CGFloat(gaugeColumns - 1)) / CGFloat(gaugeColumns)
            for (index, gauge) in gauges.enumerated() {
                let columnLeft = innerLeft + CGFloat(index) * (columnWidth + gaugeSpacing)
                draw(gauge, top: rowTop, left: columnLeft, right: columnLeft + columnWidth, in: context)
            }
            rowTop += gaugeHeight + sectionGap
        }

        drawService(status.service, top: rowTop, left: innerLeft, right: innerRight, in: context)
        if let incident = status.service?.incident {
            let baseline = rowTop + labelStyle.lineHeight + noteGap + incidentStyle.ascent
            incidentStyle.draw(incidentStyle.fit(incident, maxWidth: innerRight - innerLeft), x: innerLeft, baseline: baseline, in: context)
        }
    }

    private var gaugeHeight: CGFloat {
        labelStyle.lineHeight + barGap + barHeight + noteGap + gaugeNoteStyle.lineHeight
    }

    private func gauges(_ status: ClaudeStatus) -> [Gauge] {
        [
            status.fiveHourLimit.map { Gauge(label: "5 часов", percent: $0.usedPercent, note: resetText($0)) },
            status.weeklyLimit.map { Gauge(label: "Неделя", percent: $0.usedPercent, note: resetText($0)) },
            status.context.map { Gauge(label: "Контекст", percent: $0.usedPercent, note: $0.model) },
        ].compactMap { $0 }
    }

    private func drawHeader(_ activity: ClaudeActivity?, top: CGFloat, left: CGFloat, right: CGFloat, in context: CGContext) {
        titleStyle.draw(title, x: left, baseline: top + titleStyle.ascent, in: context)
        let (text, dot) = activityText(activity)
        let maxWidth = right - left - titleStyle.measure(title) - labelValueSpacing - dotRadius * 2 - dotSpacing
        drawValue(stateStyle.fit(text, maxWidth: maxWidth), style: stateStyle, dot: dot,
                  right: right, top: top + (titleStyle.lineHeight - stateStyle.lineHeight) / 2, in: context)
    }

    private func draw(_ gauge: Gauge, top: CGFloat, left: CGFloat, right: CGFloat, in context: CGContext) {
        let percent = "\(gauge.percent)%"
        percentStyle.draw(percent, x: right, baseline: top + percentStyle.ascent, in: context)
        let labelWidth = right - left - percentStyle.measure(percent) - labelValueSpacing / 2
        labelStyle.draw(labelStyle.fit(gauge.label, maxWidth: labelWidth), x: left, baseline: top + labelStyle.ascent, in: context)

        let barTop = top + labelStyle.lineHeight + barGap
        drawBar(percent: gauge.percent, top: barTop, left: left, right: right, in: context)
        if let note = gauge.note {
            let baseline = barTop + barHeight + noteGap + gaugeNoteStyle.ascent
            gaugeNoteStyle.draw(gaugeNoteStyle.fit(note, maxWidth: right - left), x: left, baseline: baseline, in: context)
        }
    }

    private func drawService(_ service: ServiceStatus?, top: CGFloat, left: CGFloat, right: CGFloat, in context: CGContext) {
        labelStyle.draw(serviceLabel, x: left, baseline: top + labelStyle.ascent, in: context)
        let (text, dot) = serviceText(service)
        let style = text == nil ? missingStyle : valueStyle
        let dotWidth = dot == nil ? 0 : dotRadius * 2 + dotSpacing
        let maxWidth = right - left - labelStyle.measure(serviceLabel) - labelValueSpacing - dotWidth
        drawValue(style.fit(text ?? missingValue, maxWidth: maxWidth), style: style, dot: dot, right: right, top: top, in: context)
    }

    /** Значение, прижатое вправо, с цветной точкой-индикатором перед ним. */
    private func drawValue(_ text: String, style: TextStyle, dot: CGColor?, right: CGFloat, top: CGFloat, in context: CGContext) {
        style.draw(text, x: right, baseline: top + style.ascent, in: context)
        guard let dot else { return }
        let centerX = right - style.measure(text) - dotSpacing - dotRadius
        let centerY = top + style.lineHeight / 2
        context.setFillColor(dot)
        context.fillEllipse(in: CGRect(x: centerX - dotRadius, y: centerY - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
    }

    private func drawBar(percent: Int, top: CGFloat, left: CGFloat, right: CGFloat, in context: CGContext) {
        let track = CGRect(x: left, y: top, width: right - left, height: barHeight)
        fillRounded(track, color: palette.track, in: context)
        guard percent > 0 else { return }
        let filled = CGRect(x: left, y: top, width: track.width * CGFloat(min(percent, 100)) / 100, height: barHeight)
        fillRounded(filled, color: levelColor(percent), in: context)
    }

    private func fillRounded(_ rect: CGRect, color: CGColor, in context: CGContext) {
        let radius = min(barHeight, rect.width) / 2
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(color)
        context.fillPath()
    }

    private func resetText(_ limit: UsageLimit) -> String {
        let formatter = Calendar.current.isDateInToday(limit.resetsAt) ? timeFormatter : dayTimeFormatter
        return "сброс \(formatter.string(from: limit.resetsAt))"
    }

    private func activityText(_ activity: ClaudeActivity?) -> (String, CGColor) {
        guard let activity else { return ("Нет сессий", palette.idle) }
        let (text, color): (String, CGColor)
        switch activity.state {
        case .working: (text, color) = ("Работает", palette.good)
        case .waiting: (text, color) = ("Ждёт тебя", palette.warning)
        case .attention: (text, color) = ("Нужно разрешение", palette.bad)
        }
        let others = activity.otherSessions > 0 ? "ещё \(activity.otherSessions)" : nil
        return ([text, activity.project, others].compactMap { $0 }.joined(separator: " · "), color)
    }

    private func serviceText(_ service: ServiceStatus?) -> (String?, CGColor?) {
        switch service?.level {
        case nil: return (nil, nil)
        case .operational: return ("Работает штатно", palette.good)
        case .maintenance: return ("Техработы", palette.warning)
        case .degraded: return ("Работает с задержками", palette.warning)
        case .partialOutage: return ("Частичный сбой", palette.bad)
        case .majorOutage: return ("Не работает", palette.bad)
        }
    }

    private func levelColor(_ percent: Int) -> CGColor {
        if percent >= criticalPercent { return palette.bad }
        if percent >= warningPercent { return palette.warning }
        return palette.good
    }
}

private func makeFormatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ru_RU")
    formatter.dateFormat = format
    return formatter
}

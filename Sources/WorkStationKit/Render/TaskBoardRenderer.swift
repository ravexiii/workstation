import CoreGraphics
import Foundation

private let width = pageWidth
private let height = pageHeight
private let padding = pagePadding
private let contentWidth = CGFloat(width) - 2 * padding
private let footerHeight: CGFloat = 72
private let headerGap: CGFloat = 24
private let dividerHeight: CGFloat = 2
private let columnHeaderGap: CGFloat = 8
private let columnGap: CGFloat = 12
private let taskGap: CGFloat = 20
private let metaSpacing: CGFloat = 16
private let summaryMaxLines = 2
private let emptyHeight: CGFloat = 120
// Чип колонки: малое скругление Material 3 (8) × 1.5 под размер LCD
private let chipPadding: CGFloat = 14
private let chipRadius: CGFloat = 12

private let emptyText = "Задач нет"

public enum RenderError: LocalizedError {
    case contextUnavailable
    case pngEncodingFailed

    public var errorDescription: String? {
        switch self {
        case .contextUnavailable: return "Не удалось создать холст для картинки"
        case .pngEncodingFailed: return "Не удалось закодировать PNG"
        }
    }
}

/** Что и где рисовать на странице. Раскладка отделена от отрисовки, чтобы её можно было проверить без пикселей. */
struct PageItem: Equatable {
    enum Kind: Equatable {
        case columnHeader(name: String, taskCount: Int)
        case task(JiraTask, summaryLines: [String])
        case empty
        case claude(ClaudeStatus)
    }

    let kind: Kind
    let top: CGFloat
    let height: CGFloat

    var isTask: Bool {
        if case .task = kind { return true }
        return false
    }

    var isColumnHeader: Bool {
        if case .columnHeader = kind { return true }
        return false
    }
}

/**
 * Рисует доску в PNG под LCD: то, что не влезло, уходит на следующие страницы (их по очереди листает LcdSession);
 * «+N ещё» — только если не хватило и [maxLcdPages] страниц. Карточка Claude — внизу каждой страницы, на одном месте,
 * задачи занимают место над ней. Значок почты — в углу шапки каждой страницы, места у задач не отнимает.
 * Координаты как на Android: начало в левом верхнем углу, y растёт вниз.
 */
public final class TaskBoardRenderer {
    private let palette: LcdPalette
    private let title: String
    private let claudeCard: ClaudeCard
    private let mailBadge: MailBadge
    private lazy var titleStyle = TextStyle(size: 44, color: palette.textPrimary, bold: true)
    private lazy var subtitleStyle = TextStyle(size: 24, color: palette.textSecondary)
    private lazy var columnStyle = TextStyle(size: 22, color: palette.onChip, bold: true, letterSpacing: 0.08)
    private lazy var keyStyle = TextStyle(size: 28, color: palette.accent, bold: true)
    private lazy var metaStyle = TextStyle(size: 22, color: palette.textSecondary)
    private lazy var summaryStyle = TextStyle(size: 30, color: palette.textPrimary)
    private lazy var footerStyle = TextStyle(size: 22, color: palette.textSecondary)
    private lazy var footerNoteStyle = TextStyle(size: 22, color: palette.accent, bold: true, align: .right)
    private lazy var emptyStyle = TextStyle(size: 36, color: palette.textSecondary, align: .center)
    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    /** [seed] — цвет компании (Material 3 строит из него схему), [title] — заголовок страниц. */
    public init(seed: Rgb = defaultSeedColor, title: String = CompanyProfile.neutral.texts.boardTitle) {
        palette = LcdPalette(theme: MaterialTheme(seed: seed))
        self.title = title
        claudeCard = ClaudeCard(left: padding, width: contentWidth, palette: palette)
        mailBadge = MailBadge(palette: palette)
    }

    /** @return PNG страниц, не больше [maxLcdPages]; задачи сверх лимита считаются в футере последней страницы */
    public func renderPages(
        _ board: TaskBoard,
        claude: ClaudeStatus? = nil,
        mail: MailStatus? = nil,
        updatedAt: Date
    ) throws -> [Data] {
        let pages = layOut(board, claude: claude)
        let hiddenCount = board.taskCount - pages.joined().filter(\.isTask).count

        return try pages.indices.map { index in
            let note = footerNote(page: index, pageCount: pages.count, hiddenCount: hiddenCount)
            return try encodePng(render(board, items: pages[index], mail: mail, footerNote: note, updatedAt: updatedAt))
        }
    }

    /** Страницы с задачами, не больше [maxLcdPages]; карточка Claude, если есть, — последним элементом каждой. */
    func layOut(_ board: TaskBoard, claude: ClaudeStatus? = nil) -> [[PageItem]] {
        guard let claude else { return Array(layOutTasks(board, bottom: contentBottom).prefix(maxLcdPages)) }
        let cardHeight = claudeCard.height(claude)
        let card = PageItem(kind: .claude(claude), top: contentBottom - cardHeight, height: cardHeight)
        return layOutTasks(board, bottom: card.top - columnGap).prefix(maxLcdPages).map { $0 + [card] }
    }

    /**
     * Раскладывает задачи по страницам. Заголовок колонки не остаётся внизу страницы без задач,
     * а на странице-продолжении повторяется, чтобы было видно, из какой колонки задачи.
     */
    private func layOutTasks(_ board: TaskBoard, bottom: CGFloat) -> [[PageItem]] {
        let columnHeaderHeight = columnStyle.lineHeight + columnHeaderGap
        var pages: [[PageItem]] = []
        var page: [PageItem] = []
        var top = contentTop

        for column in board.columns {
            for (index, task) in column.tasks.enumerated() {
                let summaryLines = wrapSummary(task)
                let height = taskHeight(summaryLines)
                var needsHeader = index == 0
                if !page.isEmpty && top + (needsHeader ? columnHeaderHeight : 0) + height > bottom {
                    pages.append(page)
                    // Остальные задачи всё равно не покажутся — их считает футер; раскладывать их незачем
                    if pages.count == maxLcdPages { return pages }
                    page = []
                    top = contentTop
                    needsHeader = true
                }
                if needsHeader {
                    let header = PageItem.Kind.columnHeader(name: column.name, taskCount: column.tasks.count)
                    page.append(PageItem(kind: header, top: top, height: columnHeaderHeight))
                    top += columnHeaderHeight
                }
                page.append(PageItem(kind: .task(task, summaryLines: summaryLines), top: top, height: height))
                top += height
            }
            top += columnGap
        }
        if !page.isEmpty { pages.append(page) }
        return pages.isEmpty ? [[PageItem(kind: .empty, top: contentTop, height: emptyHeight)]] : pages
    }

    func render(_ board: TaskBoard, items: [PageItem], mail: MailStatus?, footerNote: String?, updatedAt: Date) throws -> CGImage {
        let context = try makePageCanvas(background: palette.background)
        drawHeader(board, mail: mail, in: context)
        for item in items {
            draw(item, in: context)
        }
        drawFooter(updatedAt: updatedAt, note: footerNote, in: context)

        guard let image = context.makeImage() else { throw RenderError.contextUnavailable }
        return image
    }

    private var contentTop: CGFloat {
        padding + titleStyle.lineHeight + subtitleStyle.lineHeight + headerGap + dividerHeight
    }

    var contentBottom: CGFloat { CGFloat(height) - footerHeight }

    private func drawHeader(_ board: TaskBoard, mail: MailStatus?, in context: CGContext) {
        let subtitle = [board.sprintName, "задач: \(board.taskCount)"].compactMap { $0 }.joined(separator: " · ")
        let top = drawTextLine(title, top: padding, style: titleStyle, in: context)
        if let mail {
            // На одной линии с заголовком: по середине его заглавных букв
            let centerY = padding + titleStyle.ascent - titleStyle.capHeight / 2
            mailBadge.draw(mail, right: CGFloat(width) - padding, centerY: centerY, in: context)
        }
        drawTextLine(subtitleStyle.fit(subtitle, maxWidth: contentWidth), top: top, style: subtitleStyle, in: context)
        context.setFillColor(palette.divider)
        context.fill(CGRect(x: padding, y: contentTop - headerGap / 2 - dividerHeight, width: contentWidth, height: dividerHeight))
    }

    private func draw(_ item: PageItem, in context: CGContext) {
        switch item.kind {
        case .columnHeader(let name, let taskCount):
            drawColumnChip("\(name.uppercased()) · \(taskCount)", top: item.top, in: context)
        case .task(let task, let summaryLines):
            drawTask(task, summaryLines: summaryLines, top: item.top, in: context)
        case .empty:
            let baseline = item.top + (item.height + emptyStyle.ascent) / 2
            emptyStyle.draw(emptyText, x: CGFloat(width) / 2, baseline: baseline, in: context)
        case .claude(let status):
            claudeCard.draw(status, top: item.top, in: context)
        }
    }

    /** Заголовок колонки — тональный чип Material 3: та же строка, что и раньше, на подложке. */
    private func drawColumnChip(_ text: String, top: CGFloat, in context: CGContext) {
        let label = columnStyle.fit(text, maxWidth: contentWidth - 2 * chipPadding)
        let chip = CGRect(x: padding, y: top, width: columnStyle.measure(label) + 2 * chipPadding, height: columnStyle.lineHeight)
        context.addPath(CGPath(roundedRect: chip, cornerWidth: chipRadius, cornerHeight: chipRadius, transform: nil))
        context.setFillColor(palette.chip)
        context.fillPath()
        columnStyle.draw(label, x: padding + chipPadding, baseline: top + columnStyle.ascent, in: context)
    }

    private func drawTask(_ task: JiraTask, summaryLines: [String], top: CGFloat, in context: CGContext) {
        let baseline = top + keyStyle.ascent
        keyStyle.draw(task.key, x: padding, baseline: baseline, in: context)

        let meta = [task.type, task.priority].compactMap { $0 }.joined(separator: " · ")
        if !meta.isEmpty {
            let metaX = padding + keyStyle.measure(task.key) + metaSpacing
            metaStyle.draw(metaStyle.fit(meta, maxWidth: CGFloat(width) - padding - metaX), x: metaX, baseline: baseline, in: context)
        }

        var lineTop = top + keyStyle.lineHeight
        for line in summaryLines {
            lineTop = drawTextLine(line, top: lineTop, style: summaryStyle, in: context)
        }
    }

    private func drawFooter(updatedAt: Date, note: String?, in context: CGContext) {
        let baseline = CGFloat(height) - padding
        footerStyle.draw("Обновлено \(timeFormatter.string(from: updatedAt))", x: padding, baseline: baseline, in: context)
        if let note {
            footerNoteStyle.draw(note, x: CGFloat(width) - padding, baseline: baseline, in: context)
        }
    }

    /** «2/3» — номер страницы; «+N ещё» — задачи, не влезшие даже в [maxLcdPages] страниц. */
    private func footerNote(page: Int, pageCount: Int, hiddenCount: Int) -> String? {
        var parts: [String] = []
        if pageCount > 1 { parts.append("\(page + 1)/\(pageCount)") }
        if hiddenCount > 0 && page == pageCount - 1 { parts.append("+\(hiddenCount) ещё") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func wrapSummary(_ task: JiraTask) -> [String] {
        wrapText(task.summary, maxWidth: contentWidth, maxLines: summaryMaxLines, measure: summaryStyle.measure)
    }

    private func taskHeight(_ summaryLines: [String]) -> CGFloat {
        keyStyle.lineHeight + CGFloat(summaryLines.count) * summaryStyle.lineHeight + taskGap
    }

    /** Рисует строку так, чтобы [top] был её верхней границей. @return верх следующей строки */
    @discardableResult
    private func drawTextLine(_ text: String, top: CGFloat, style: TextStyle, in context: CGContext) -> CGFloat {
        style.draw(text, x: padding, baseline: top + style.ascent, in: context)
        return top + style.lineHeight
    }
}

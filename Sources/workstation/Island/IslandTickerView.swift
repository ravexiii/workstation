import AppKit
import SwiftUI
import WorkStationKit

private let primaryText = Color.white.opacity(0.92)
private let secondaryText = Color.white.opacity(0.55)
private let turnAnimation = Animation.easeInOut(duration: 0.35)
private let titleSize: CGFloat = 11
private let detailSize: CGFloat = 9.5
private let singleLineSize: CGFloat = 10
private let iconSize: CGFloat = 9
// Значок и зазор до текста: глиф SF Symbols чуть шире кегля
private let iconAndGap: CGFloat = 16

/**
 * Лента в левом крыле тонкого острова — прямо над висящей кошечкой: свежее письмо и задачи в работе, по строке,
 * каждые шесть секунд следующая. Что листать — islandTickerItems.
 */
struct IslandTickerView: View {
    @ObservedObject var model: AppModel
    /** Полоса без выреза низкая — в одну строку. */
    let isSingleLine: Bool
    let isReduceMotion: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: islandTickerInterval)) { timeline in
            let items = islandTickerItems(board: model.taskBoard, newMail: model.lastNewMail, now: timeline.date)
            let index = islandTickerIndex(count: items.count, time: timeline.date.timeIntervalSinceReferenceDate)
            ZStack(alignment: .leading) {
                if items.indices.contains(index) {
                    TickerRow(item: items[index], isSingleLine: isSingleLine)
                        .id(index)
                        .transition(isReduceMotion ? .opacity : turnTransition)
                }
            }
            // Вплотную к вырезу: короткая строка прижимается к нему, а не к внешнему краю
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .animation(turnAnimation, value: index)
        }
        .clipped()
    }

    /** Новая строка въезжает снизу, старая уходит вверх — как перелистывание. */
    private var turnTransition: AnyTransition {
        .asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .move(edge: .top).combined(with: .opacity)
        )
    }
}

private struct TickerRow: View {
    let item: IslandTickerItem
    let isSingleLine: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: item.kind == .mail ? "envelope.fill" : "checklist")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(secondaryText)
            if isSingleLine {
                Text(item.detail).font(.system(size: singleLineSize, weight: .medium)).foregroundStyle(primaryText)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: titleSize, weight: .semibold)).foregroundStyle(primaryText)
                    Text(item.detail).font(.system(size: detailSize)).foregroundStyle(secondaryText)
                }
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
    }
}

/**
 * Сколько ленте нужно под её самую длинную строку — тем же шрифтом, что в TickerRow. Ширина одна на весь круг:
 * остров не дёргается на каждой смене строки. 0 — листать нечего.
 */
func islandTickerContentWidth(_ items: [IslandTickerItem], isSingleLine: Bool) -> CGFloat {
    let widest = items.map { item in
        isSingleLine
            ? textWidth(item.detail, .systemFont(ofSize: singleLineSize, weight: .medium))
            : max(textWidth(item.title, .systemFont(ofSize: titleSize, weight: .semibold)), textWidth(item.detail, .systemFont(ofSize: detailSize)))
    }.max() ?? 0
    return widest > 0 ? ceil(widest + iconAndGap) : 0
}

private func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
    NSAttributedString(string: text, attributes: [.font: font]).size().width
}

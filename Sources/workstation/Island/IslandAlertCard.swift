import SwiftUI
import WorkStationKit

private let primaryText = Color.white.opacity(0.95)
private let secondaryText = Color.white.opacity(0.62)
private let hintText = Color.white.opacity(0.4)
private let statusDotSize: CGFloat = 8

/** Карточка оповещения справа от маскота: что случилось и что даст щелчок. */
struct IslandAlertCard: View {
    let alert: IslandAlert
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(dotColor).frame(width: statusDotSize, height: statusDotSize)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(primaryText)
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(secondaryText)
                }
                Text(hint).font(.system(size: 11)).foregroundStyle(hintText)
            }
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /** Цвета точки — из макета капсулы: оранжевый — нужен ответ, зелёный — готово, жёлтый — каска, письмо. */
    private var dotColor: Color {
        switch alert.kind {
        case .permission: return Color(Rgb(hex: 0xFF7A1A))
        case .finished: return Color(Rgb(hex: 0x5FD38D))
        case .newMail: return Color(Rgb(hex: 0xF6C52C))
        }
    }

    private var title: String {
        let activity = model.claude?.activity
        switch alert.kind {
        // Разрешения ждёт сессия в фокусе острова; закончить могла и другая — её агента помнит activity
        case .permission: return "\((activity?.focus?.agent ?? .claude).displayName) ждёт разрешения"
        case .finished: return "\((activity?.lastFinishedAgent ?? .claude).displayName) закончил"
        case .newMail: return model.lastNewMail?.sender ?? "Новое письмо"
        }
    }

    private var detail: String? {
        switch alert.kind {
        case .permission, .finished:
            guard let activity = model.claude?.activity else { return nil }
            let others = activity.otherSessions > 0 ? " · ещё сессий: \(activity.otherSessions)" : ""
            return (activity.project ?? "сессия \(activity.agent == .claude ? "Claude Code" : "Codex")") + others
        case .newMail:
            return model.lastNewMail?.subject
        }
    }

    private var hint: String {
        switch alert.kind {
        case .permission: return "Ответьте в исходной сессии · щелчок — скрыть"
        case .finished: return "Щелчок — скрыть"
        case .newMail: return model.isMailConnected ? "Щелчок — открыть почту" : "Щелчок — скрыть"
        }
    }
}

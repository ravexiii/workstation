import SwiftUI
import WorkStationKit

// Письмо старше этого в сводке уже не «новое»
private let recentMailWindow: TimeInterval = 30 * 60
private let maxCounter = 99
private let primaryText = Color.white.opacity(0.92)
private let secondaryText = Color.white.opacity(0.55)
private let rowIconWidth: CGFloat = 18

/** Правое ушко тонкого острова: точка состояния Claude и непрочитанные письма (а нет их — задачи). */
struct IslandCounters: View {
    let claude: ClaudeStatus?
    let status: AgentStatus
    let scheme: MaterialScheme

    var body: some View {
        HStack(spacing: 6) {
            if let state = claude?.activity?.state {
                Circle().fill(Color(activityColor(state, scheme))).frame(width: 7, height: 7)
            }
            if let counter {
                HStack(spacing: 3) {
                    Image(systemName: counter.symbol).font(.system(size: 9, weight: .semibold))
                    Text(counterText(counter.value))
                }
            }
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .foregroundStyle(primaryText)
        .lineLimit(1)
    }

    private var counter: (symbol: String, value: Int)? {
        if case .status(.unread(let count)) = status.mail, count > 0 { return ("envelope.fill", count) }
        if case .shown(let count, _) = status.board { return ("checklist", count) }
        return nil
    }

    private func counterText(_ value: Int) -> String {
        value > maxCounter ? "\(maxCounter)+" : "\(value)"
    }
}

/** Раскрытый остров: Claude, почта, доска — по строке; короткий щелчок показывает детали в острове. */
struct IslandSummary: View {
    @ObservedObject var model: AppModel
    let actions: IslandActions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SummaryRow(symbol: "sparkle", title: "Claude", value: claudeText, detail: limitsText, action: actions.openClaude)
            SummaryRow(symbol: "envelope", title: "Почта", value: model.status.mailText, detail: recentMailText,
                       action: { actions.preview(.mail) }, hold: { actions.open(.mail) })
            SummaryRow(symbol: "checklist", title: "Доска", value: model.status.boardText, detail: model.taskBoard?.sprintName,
                       action: { actions.preview(.board) }, hold: { actions.open(.board) })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var claudeText: String {
        guard model.isClaudeConnected || model.isCodexConnected || model.claude?.activity != nil else { return "не подключён" }
        guard let activity = model.claude?.activity else { return "нет открытых сессий" }
        let others = activity.otherSessions > 0 ? " +\(activity.otherSessions)" : ""
        return [activityText(activity.state), activity.place].compactMap { $0 }.joined(separator: " · ") + others
    }

    private var limitsText: String? {
        guard let claude = model.claude else { return nil }
        let parts = [
            claude.fiveHourLimit.map { "5 ч \($0.usedPercent)%" },
            claude.weeklyLimit.map { "неделя \($0.usedPercent)%" },
            claude.context.map { "контекст \($0.usedPercent)%" },
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var recentMailText: String? {
        guard let mail = model.inboxPreview, Date().timeIntervalSince(mail.receivedAt) < recentMailWindow else { return nil }
        let sender = mail.sender.isEmpty ? "Неизвестный отправитель" : mail.sender
        let subject = mail.subject.isEmpty ? "Без темы" : mail.subject
        return "\(sender) — \(subject)"
    }
}

private struct SummaryRow: View {
    let symbol: String
    let title: String
    let value: String
    let detail: String?
    let action: () -> Void
    var hold: (() -> Void)? = nil
    @State private var hovered = false

    var body: some View {
        if let hold {
            label
                .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(hovered ? 0.09 : 0)).padding(.horizontal, -6))
                .onHover { hovered = $0 }
                .previewPress(onTap: action, onHold: hold)
                .help("Щёлкните для просмотра. Удерживайте, чтобы открыть.")
        } else {
            Button(action: action) { label }.buttonStyle(.plain)
        }
    }

    private var label: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(secondaryText)
                .frame(width: rowIconWidth)
            VStack(alignment: .leading, spacing: 2) {
                (Text(title + "  ").foregroundColor(secondaryText) + Text(value).foregroundColor(primaryText))
                    .font(.system(size: 13, weight: .medium))
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(secondaryText)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(secondaryText)
        }
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .contentShape(Rectangle())
    }
}

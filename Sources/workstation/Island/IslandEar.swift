import SwiftUI
import WorkStationKit

// Цвета капсулы из макета: жёлтый — каска и «работаю», оранжевый — нужен ответ, зелёный — готово
private let workingDot = Color(Rgb(hex: 0xF6C52C))
private let idleDot = Color(Rgb(hex: 0x4A4F58))
private let attentionDot = Color(Rgb(hex: 0xFF7A1A))
private let waitingDot = Color(Rgb(hex: 0x5FD38D))
private let ringGood = Color(Rgb(hex: 0x5FD38D))
private let ringWarning = Color(Rgb(hex: 0xF0B45A))
private let ringCritical = Color(Rgb(hex: 0xFF5F57))
private let ringTrack = Color.white.opacity(0.14)
private let primaryText = Color.white.opacity(0.95)
private let secondaryText = Color.white.opacity(0.55)
// Пороги — как у полос на карточке Claude
private let warningPercent = 70
private let criticalPercent = 90
// Бегущие точки «работаю» — шаг как в макете
private let dotsStep: TimeInterval = 0.3
private let ringSize: CGFloat = 17
private let ringWidth: CGFloat = 2.2
private let maxCounter = 99

/**
 * Правое ушко тонкого острова. Пока Claude Code или Codex занят — «живое»: что с ним, таймер хода, что он делает,
 * кольца лимита 5 часов его подписки и контекста сессии, письма. Иначе — только счётчики.
 */
struct IslandEar: View {
    @ObservedObject var model: AppModel
    let isLive: Bool
    /** Полоса без выреза низкая — всё в одну строку. */
    let isSingleLine: Bool

    var body: some View {
        if isLive, let focus = model.claude?.activity?.focus {
            LiveEar(focus: focus, mail: unreadMail, isSingleLine: isSingleLine)
        } else {
            // Вплотную к вырезу, а не посередине ушка
            IslandCounters(claude: model.claude, status: model.status, scheme: model.theme.dark)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private var unreadMail: Int? {
        guard case .status(.unread(let count)) = model.status.mail, count > 0 else { return nil }
        return count
    }
}

private struct LiveEar: View {
    let focus: ClaudeFocus
    let mail: Int?
    let isSingleLine: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isSingleLine {
                HStack(spacing: 5) {
                    StateIndicator(state: focus.state)
                    detailText
                    Spacer(minLength: 2)
                    timer
                }
                .lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        StateIndicator(state: focus.state)
                        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(primaryText)
                        Spacer(minLength: 2)
                        timer
                    }
                    detailText
                }
                .lineLimit(1)
            }
            LimitRings(fiveHour: focus.fiveHourLimit?.usedPercent, context: focus.context?.usedPercent)
            if let mail {
                HStack(spacing: 2) {
                    Image(systemName: "envelope.fill").font(.system(size: 8, weight: .semibold))
                    Text(mail > maxCounter ? "\(maxCounter)+" : "\(mail)").font(.system(size: 10, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(primaryText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var timer: some View {
        if let started = focus.turnStartedAt, focus.state != .waiting {
            Text(started, style: .timer)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(secondaryText)
        }
    }

    private var detailText: some View {
        Text(detail)
            .font(.system(size: isSingleLine ? 10 : 9.5, design: .monospaced))
            .foregroundStyle(isSingleLine ? primaryText : secondaryText)
            .truncationMode(.middle)
    }

    private var title: String {
        switch focus.state {
        case .working: return "Работаю"
        case .attention: return "Разрешение"
        case .waiting: return "Жду ввода"
        }
    }

    /** Claude — по умолчанию; Codex назван в начале строки, чтобы было видно, чей это ход. */
    private var detail: String {
        let shown: String
        switch focus.state {
        case .working, .attention: shown = focus.action ?? focus.project ?? focus.agent.displayName
        case .waiting: shown = [focus.project, "ваш ход"].compactMap { $0 }.joined(separator: " · ")
        }
        return focus.agent == .claude || shown == focus.agent.displayName ? shown : "\(focus.agent.displayName) · \(shown)"
    }
}

/** «Работаю» — три бегущие точки, как в макете; иначе одна точка цвета состояния. */
private struct StateIndicator: View {
    let state: SessionState

    var body: some View {
        switch state {
        case .working:
            TimelineView(.periodic(from: .now, by: dotsStep)) { timeline in
                let step = Int(timeline.date.timeIntervalSinceReferenceDate / dotsStep) % 3
                HStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle().fill(index == step ? workingDot : idleDot).frame(width: 4, height: 4)
                    }
                }
            }
        case .attention:
            Circle().fill(attentionDot).frame(width: 6, height: 6)
        case .waiting:
            Circle().fill(waitingDot).frame(width: 6, height: 6)
        }
    }
}

/** Два кольца: снаружи — лимит 5 часов, внутри — контекст; зелёное, с 70% жёлтое, с 90% красное. */
private struct LimitRings: View {
    let fiveHour: Int?
    let context: Int?

    var body: some View {
        if fiveHour != nil || context != nil {
            ZStack {
                if let fiveHour { ring(fiveHour, size: ringSize) }
                if let context { ring(context, size: ringSize - 2 * (ringWidth + 1.2)) }
            }
            .frame(width: ringSize, height: ringSize)
            .help(helpText)
        }
    }

    private func ring(_ percent: Int, size: CGFloat) -> some View {
        ZStack {
            Circle().stroke(ringTrack, lineWidth: ringWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(percent, 0), 100)) / 100)
                .stroke(color(percent), style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }

    private func color(_ percent: Int) -> Color {
        percent >= criticalPercent ? ringCritical : (percent >= warningPercent ? ringWarning : ringGood)
    }

    private var helpText: String {
        [fiveHour.map { "5 часов: \($0)%" }, context.map { "контекст: \($0)%" }].compactMap { $0 }.joined(separator: " · ")
    }
}

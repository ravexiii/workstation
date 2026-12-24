import SwiftUI
import WorkStationKit

private let cardMinWidth: CGFloat = 320

/** Обзор: что требует внимания, и по карточке на доску, почту, Claude и LCD. */
struct OverviewScreen: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: "Обзор", subtitle: model.profile.name.map { "Профиль: \($0)" })
            banners
            if !model.isBoardConfigured {
                WelcomeCard(model: model)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: cardMinWidth), spacing: 16, alignment: .top)], spacing: 16) {
                BoardSummaryCard(model: model)
                MailSummaryCard(model: model)
                ClaudeSummaryCard(model: model)
                LcdSummaryCard(model: model)
            }
        }
    }

    @ViewBuilder private var banners: some View {
        if model.status.board == .notConfigured, let board = model.boardSettings {
            MBanner(systemImage: "key", text: "Для подключения к \(board.serverName) нужен токен Jira.", tone: .error, actionTitle: "Ввести") {
                model.section = .settings
            }
        }
        if model.status.board == .tokenRejected {
            MBanner(systemImage: "key", text: "Jira не приняла токен — нужен новый.", tone: .error, actionTitle: "Ввести") {
                model.section = .settings
            }
        }
        if model.status.mail == .status(.loginRequired) {
            MBanner(systemImage: "envelope.badge", text: "Почта ждёт входа: пароль сменился или не подошёл.", tone: .error, actionTitle: "Войти") {
                model.section = .mail
            }
        }
    }
}

/** Первый запуск: по шагам, каждый ведёт в свой раздел. */
private struct WelcomeCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        MCard(style: .elevated) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Начнём").font(M3Font.titleLarge).foregroundStyle(Color(m3.onSurface))
                step(1, "Профиль компании — если коллеги дали файл: адреса и цвет подставятся сами", "Настройки") { model.section = .settings }
                step(2, "Доска Jira — ссылка из браузера и токен", "Настроить доску") { model.section = .settings }
                step(3, "Почта Exchange — по желанию", "Почта") { model.section = .mail }
                step(4, "Claude Code и Codex — по желанию", "Claude") { model.section = .claude }
            }
        }
    }

    private func step(_ number: Int, _ text: String, _ action: String, _ perform: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(M3Font.labelLarge)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color(m3.primaryContainer)))
                .foregroundStyle(Color(m3.onPrimaryContainer))
            Text(text).font(M3Font.bodyMedium).foregroundStyle(Color(m3.onSurface))
            Spacer(minLength: 8)
            Button(action, action: perform).buttonStyle(.tonal)
        }
    }
}

private struct BoardSummaryCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        MCard {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Доска", systemImage: "checklist") {
                    if let sprint = model.taskBoard?.sprintName { MChip(text: sprint) }
                }
                if let board = model.taskBoard {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(board.taskCount)").font(M3Font.displaySmall).foregroundStyle(Color(m3.onSurface))
                        Text(taskWord(board.taskCount)).font(M3Font.bodyLarge).foregroundStyle(Color(m3.onSurfaceVariant))
                    }
                    FlowChips(items: board.columns.map { "\($0.name) · \($0.tasks.count)" })
                }
                Text(model.status.boardText).font(M3Font.bodySmall).foregroundStyle(Color(m3.onSurfaceVariant))
                HStack {
                    Button("Все задачи") { model.section = .board }.buttonStyle(.tonal).disabled(model.taskBoard == nil)
                    Button("Открыть в Jira", action: model.openBoardInBrowser).buttonStyle(.textOnly).disabled(!model.isBoardConfigured)
                }
            }
        }
    }
}

private struct MailSummaryCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        MCard {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Почта", systemImage: "envelope")
                if case .status(.unread(let count)) = model.status.mail {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(count)").font(M3Font.displaySmall).foregroundStyle(Color(count > 0 ? m3.brand : m3.onSurface))
                        Text("непрочитанных").font(M3Font.bodyLarge).foregroundStyle(Color(m3.onSurfaceVariant))
                    }
                } else {
                    Text(model.status.mailText).font(M3Font.bodyLarge).foregroundStyle(Color(m3.onSurfaceVariant))
                }
                if let mail = model.lastNewMail {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Последнее: \(mail.sender)").font(M3Font.labelLarge).foregroundStyle(Color(m3.onSurface)).lineLimit(1)
                        Text(mail.subject).font(M3Font.bodyMedium).foregroundStyle(Color(m3.onSurfaceVariant)).lineLimit(2)
                    }
                }
                HStack {
                    Button(model.isMailConnected ? "Почта" : "Подключить") { model.section = .mail }.buttonStyle(.tonal)
                    Button("Открыть Outlook", action: model.openMailInBrowser).buttonStyle(.textOnly)
                        .disabled(model.mailServer == nil)
                }
            }
        }
    }
}

private struct ClaudeSummaryCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        MCard {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Claude Code", systemImage: "sparkle") {
                    if let activity = model.claude?.activity {
                        HStack(spacing: 6) {
                            StatusDot(color: activityColor(activity.state, m3))
                            Text(activityText(activity.state)).font(M3Font.labelMedium).foregroundStyle(Color(m3.onSurfaceVariant))
                        }
                    }
                }
                if let claude = model.claude {
                    ClaudeGauges(status: claude)
                    if let project = claude.activity?.place {
                        Text("Проект: \(project)").font(M3Font.bodySmall).foregroundStyle(Color(m3.onSurfaceVariant))
                    }
                } else {
                    Text("Нет данных").font(M3Font.bodyMedium).foregroundStyle(Color(m3.onSurfaceVariant))
                }
                Button(model.isClaudeConnected ? "Подробнее" : "Подключить") { model.section = .claude }.buttonStyle(.tonal)
            }
        }
    }
}

private struct LcdSummaryCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        MCard {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "LCD", systemImage: "display") {
                    HStack(spacing: 6) {
                        StatusDot(color: model.lcd == .connected ? m3.good : m3.outline)
                        Text(lcdText(model.lcd)).font(M3Font.labelMedium).foregroundStyle(Color(m3.onSurfaceVariant))
                    }
                }
                if let page = model.lcdPages.first {
                    Image(nsImage: page)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: M3Shape.small))
                }
                Button("Превью и настройки") { model.section = .lcd }.buttonStyle(.tonal)
            }
        }
    }
}

/** Чипы, которые переносятся на следующую строку, если не влезли. */
struct FlowChips: View {
    let items: [String]

    var body: some View {
        // Без Layout (macOS 13+ есть, но ViewThatFits проще): до трёх в строку — на карточке обзора этого хватает
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(stride(from: 0, to: items.count, by: 3)), id: \.self) { start in
                HStack(spacing: 6) {
                    ForEach(items[start..<min(start + 3, items.count)], id: \.self) { MChip(text: $0) }
                }
            }
        }
    }
}

func taskWord(_ count: Int) -> String {
    let lastTwo = count % 100
    let last = count % 10
    if (11...14).contains(lastTwo) { return "задач" }
    if last == 1 { return "задача" }
    if (2...4).contains(last) { return "задачи" }
    return "задач"
}

func lcdText(_ connection: LcdConnection) -> String {
    switch connection {
    case .searching: return "ищу…"
    case .connected: return "подключён"
    case .failed(let message): return message
    }
}

func activityText(_ state: SessionState) -> String {
    switch state {
    case .working: return "работает"
    case .waiting: return "ждёт вас"
    case .attention: return "нужно разрешение"
    }
}

func activityColor(_ state: SessionState, _ m3: MaterialScheme) -> Rgb {
    switch state {
    case .working: return m3.good
    case .waiting: return m3.warning
    case .attention: return m3.error
    }
}

import SwiftUI
import WorkStationKit

enum IslandPreview { case board, mail }

private let openDelay = 0.6
private let blue = Color(red: 0.45, green: 0.73, blue: 1)
private let amber = Color(red: 1, green: 0.79, blue: 0.36)
private let muted = Color.white.opacity(0.65)

extension View {
    /// Взаимоисключающие жесты: отпускание после перехода не открывает ещё и превью.
    func previewPress(onTap: @escaping () -> Void, onHold: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .gesture(
                LongPressGesture(minimumDuration: openDelay, maximumDistance: 10)
                    .exclusively(before: TapGesture())
                    .onEnded { result in
                        switch result {
                        case .first: onHold()
                        case .second: onTap()
                        }
                    }
            )
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, onTap)
            .accessibilityAction(named: "Открыть", onHold)
    }
}

/// Превью живёт в той же панели и показывает только уже загруженное.
struct IslandPreviewCard: View {
    let destination: IslandPreview
    @ObservedObject var model: AppModel
    let actions: IslandActions
    @State private var pressing = false

    private var accent: Color { destination == .board ? blue : amber }
    private var destinationName: String {
        switch destination {
        case .board: return model.isBoardConfigured || model.taskBoard != nil ? "Jira" : "Настройки"
        case .mail: return model.isMailConnected || model.lastNewMail != nil ? "Outlook" : "Настройки"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { actions.preview(nil) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 25, height: 25)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Назад к сводке")
                .help("Назад к сводке")
                Text(destination == .board ? "Доска Jira" : "Почта")
                    .font(.system(size: 14, weight: .semibold))
                    .fixedSize()
                Text(caption)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(muted)
                    .lineLimit(1)
                Spacer(minLength: 0)
                openControl
            }
            switch destination {
            case .board: board
            case .mail: mail
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var caption: String {
        switch destination {
        case .board:
            guard let board = model.taskBoard else { return "" }
            if case .shown = model.status.board { return board.sprintName ?? "Задач \(board.taskCount)" }
            return "Данные устарели"
        case .mail:
            if case .status(.unread(let n)) = model.status.mail { return "Непрочитанных \(n)" }
            return ""
        }
    }

    private var openControl: some View {
        HStack(spacing: 5) {
            Text("Удерживайте · \(destinationName)")
            Image(systemName: "arrow.up.right")
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(accent)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .fixedSize()
        .background {
            GeometryReader { geo in
                accent.opacity(0.13)
                    .overlay(alignment: .leading) {
                        accent.opacity(0.27).frame(width: pressing ? geo.size.width : 0)
                    }
            }
        }
        .clipShape(Capsule())
        .contentShape(Capsule())
        .onLongPressGesture(minimumDuration: openDelay, maximumDistance: 10, pressing: { down in
            withAnimation(down ? .linear(duration: openDelay) : .easeOut(duration: 0.12)) { pressing = down }
        }, perform: { actions.open(destination) })
        .help("Удерживайте, чтобы открыть \(destinationName)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { actions.open(destination) }
    }

    @ViewBuilder private var board: some View {
        if let board = model.taskBoard, board.taskCount > 0 {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(board.columns.indices, id: \.self) { index in
                        let column = board.columns[index]
                        ForEach(column.tasks, id: \.key) { task in
                            PreviewTaskRow(task: task, status: column.name, isFirstColumn: index == 0) {
                                actions.openTask(task.key)
                            }
                        }
                    }
                }
            }
            .id(model.boardSettings?.baseUrl)
        } else {
            placeholder("checklist", model.taskBoard == nil ? model.status.boardText : "На доске пока нет задач")
        }
    }

    @ViewBuilder private var mail: some View {
        if case .status(.unread(let count)) = model.status.mail {
            if let item = model.inboxPreview {
                PreviewMailCard(item: item, open: actions.openMessage)
                    .id(item.link)
            } else {
                placeholder("envelope.open", count == 0 ? "Нет непрочитанных писем" : "Сведения о письме недоступны")
            }
        } else {
            placeholder("envelope", model.status.mailText)
        }
    }

    private func placeholder(_ icon: String, _ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 23)).foregroundStyle(accent)
            Text(text).font(.system(size: 13)).foregroundStyle(muted)
                .lineLimit(4).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct PreviewMailCard: View {
    let item: NewMail
    let open: (MailMessageLink) -> Void
    @State private var hovered = false

    var body: some View {
        if let link = item.link {
            Button { open(link) } label: {
                content.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .accessibilityHint("Открыть письмо в Outlook")
            .help("Открыть письмо в Outlook")
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "envelope.fill")
                    .foregroundStyle(amber)
                    .frame(width: 26, height: 26)
                    .background(amber.opacity(0.14), in: Circle())
                Text(item.sender.isEmpty ? "Неизвестный отправитель" : item.sender)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(item.receivedAt, style: .time)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(muted)
                if item.link != nil {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hovered ? amber : muted)
                        .accessibilityHidden(true)
                }
            }
            Text(item.subject.isEmpty ? "Без темы" : item.subject)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(2)
            ScrollView {
                Text(item.preview ?? "Текст письма доступен в Outlook.")
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .foregroundStyle(.white.opacity(0.76))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .multilineTextAlignment(.leading)
        .background(hovered ? amber.opacity(0.15) : .white.opacity(0.075), in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct PreviewTaskRow: View {
    let task: JiraTask
    let status: String
    let isFirstColumn: Bool
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Text(task.key)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(blue)
                    .lineLimit(1)
                    .frame(width: 76, alignment: .leading)
                Text(task.summary)
                    .font(.system(size: 12, weight: .medium))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 3)
                Text(status)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .foregroundStyle(isFirstColumn ? blue : muted)
                    .background((isFirstColumn ? blue : Color.white).opacity(0.12), in: Capsule())
                    .frame(maxWidth: 88, alignment: .trailing)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovered ? blue : muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 37)
            .background(hovered ? blue.opacity(0.17) : .white.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityHint("Открыть задачу в Jira")
        .help("Открыть \(task.key) в Jira · \(status)\n\(task.summary)")
    }
}

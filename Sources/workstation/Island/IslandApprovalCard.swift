import SwiftUI
import WorkStationKit

private let primaryText = Color.white.opacity(0.95)
private let secondaryText = Color.white.opacity(0.6)
private let attention = Color(Rgb(hex: 0xFF7A1A))
private let danger = Color(Rgb(hex: 0xFF5F57))
private let codeBackground = Color.white.opacity(0.07)
private let added = Color(Rgb(hex: 0x5FD38D))
private let removed = Color(Rgb(hex: 0xFF8A80))
// Карточка всплывает под курсором: щелчок, начатый до её появления, не должен стать ответом
private let armDelay: Duration = .milliseconds(600)
// Опасное разрешают удержанием кнопки — по привычке так не нажать
private let holdDuration: Double = 1.2

/**
 * Запрос разрешения Claude Code или Codex с кнопками. Разрешить можно только то, что видно целиком; опасное — удержанием;
 * «Всегда» показывает правило, которое добавится. Запрос можно вернуть агенту.
 */
struct IslandApprovalCard: View {
    let item: PendingApproval
    let queued: Int
    let answer: (ApprovalDecision) -> Void
    @State private var isArmed = false

    @State private var page = 0
    private var request: ApprovalRequest { item.request }

    var body: some View {
        let lines = approvalDetailLines(request.detail)
        let start = page * approvalVisibleLines
        VStack(alignment: .leading, spacing: 7) {
            header
            HStack(spacing: 6) {
                Tag(text: request.tool, color: primaryText.opacity(0.18))
                if let risk = request.risk { Tag(text: "⚠ \(risk)", color: danger.opacity(0.85)) }
                if let change = request.change {
                    Text(change).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(secondaryText)
                }
            }
            // Ровно те строки, по которым решено, что видно всё: длинные — с явным переносом «↪», без многоточий
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(lines.dropFirst(start).prefix(approvalVisibleLines).enumerated()), id: \.offset) { _, line in
                    DetailLine(line: line)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(codeBackground))
            if let rule = request.alwaysRule, request.canAlwaysAllow {
                // «Всегда» — не вслепую: какое правило и куда добавится в настройки Claude Code
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(approvalDetailLines(approvalAlwaysCaption(rule)).enumerated()), id: \.offset) { _, line in
                        Text(line.text).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(secondaryText).lineLimit(1)
                    }
                }
            }
            buttons
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Новый запрос — новая карточка: защита от случайного щелчка начинается заново с первого кадра
        .id(request.id)
        .task(id: request.id) {
            isArmed = false
            do {
                try await Task.sleep(for: armDelay)
                isArmed = true
            } catch { return }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle().fill(attention).frame(width: 7, height: 7)
            Text("\(request.agentKind.displayName) просит разрешения").font(.system(size: 13, weight: .semibold)).foregroundStyle(primaryText)
            if let project = request.project {
                Text("· \(project)").font(.system(size: 12)).foregroundStyle(secondaryText)
            }
            Spacer(minLength: 4)
            if queued > 0 {
                Text("ещё \(queued)").font(.system(size: 11, weight: .medium)).foregroundStyle(secondaryText)
            }
            // Сколько осталось до того, как вопрос вернётся агенту
            Text(item.deadline, style: .timer)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(secondaryText)
                .help("Затем запрос вернётся в исходную сессию")
        }
        .lineLimit(1)
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            CardButton(title: "Запретить", style: .plain) { answer(.deny) }
            CardButton(title: request.agentKind == .codex ? "Ответить в Codex" : "Ответить в Claude", style: .plain) { answer(.terminal) }
                .fixedSize()
                .help("Вернуть запрос в исходную сессию без разрешения или отказа")
            Spacer(minLength: 4)
            if request.canPage == true {
                let last = (approvalDetailLines(request.detail).count - 1) / approvalVisibleLines
                if page > 0 {
                    CardButton(title: "‹", style: .plain) { page -= 1 }
                        .help("Предыдущая страница")
                }
                Text("\(page + 1)/\(last + 1)").font(.system(size: 11)).foregroundStyle(secondaryText)
                if page < last {
                    CardButton(title: "Далее ›", style: .plain) { page += 1 }
                        .help("Прочитайте все страницы, чтобы разрешить")
                } else {
                    HoldButton(title: "Разрешить") { answer(.allow) }
                        .help("Удерживайте для разового разрешения")
                }
            } else if !request.isComplete {
                Text("Запрос показан частично")
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
            } else if request.risk != nil {
                HoldButton(title: "Удержать для разрешения") { answer(.allow) }
            } else {
                if request.canAlwaysAllow {
                    CardButton(title: "Всегда", style: .plain) { answer(.always) }
                }
                CardButton(title: "Разрешить", style: .primary) { answer(.allow) }
            }
        }
        .disabled(!isArmed)
        .opacity(isArmed ? 1 : 0.55)
        .animation(.easeOut(duration: 0.15), value: isArmed)
    }
}

/** Строка вызова: продолжение длинной — со стрелкой; строки правки — цветом «−» и «+». */
private struct DetailLine: View {
    let line: ApprovalLine

    var body: some View {
        HStack(spacing: 2) {
            if line.isContinuation {
                Text("↪").foregroundStyle(secondaryText)
            }
            Text(line.text.isEmpty ? " " : line.text).foregroundStyle(color)
        }
        .font(.system(size: 11, design: .monospaced))
        .lineLimit(1)
    }

    private var color: Color {
        if line.isContinuation { return primaryText }
        if line.text.hasPrefix("+ ") { return added }
        if line.text.hasPrefix("− ") { return removed }
        return primaryText
    }
}

private struct Tag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.white)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color))
    }
}

private struct CardButton: View {
    enum Style {
        case plain
        case primary
    }

    let title: String
    let style: Style
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(style == .primary ? Color.black : primaryText)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Capsule().fill(style == .primary ? Color.white : Color.white.opacity(0.13)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/** Кнопка, которую надо подержать: полоса заполняется, отпустили раньше — ничего не произошло. */
private struct HoldButton: View {
    let title: String
    let action: () -> Void
    @State private var isPressing = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(danger.opacity(0.3))
                        Capsule().fill(danger).frame(width: isPressing ? geometry.size.width : 0)
                    }
                }
            )
            .clipShape(Capsule())
            .contentShape(Capsule())
            .onLongPressGesture(minimumDuration: holdDuration, maximumDistance: 30, pressing: { pressing in
                withAnimation(pressing ? .linear(duration: holdDuration) : .easeOut(duration: 0.15)) {
                    isPressing = pressing && isEnabled
                }
            }, perform: {
                guard isEnabled else { return }
                action()
            })
    }
}

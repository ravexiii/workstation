import SwiftUI
import WorkStationKit

/** Все задачи доски — без лимита страниц LCD; чипы сверху оставляют нужные колонки; щелчок — задача в браузере. */
struct BoardScreen: View {
    @ObservedObject var model: AppModel
    @State private var hiddenColumns: Set<String> = []
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                ScreenHeader(title: model.profile.texts.boardTitle, subtitle: subtitle)
                Button("Обновить", action: model.refreshNow).buttonStyle(.tonal)
                Button("Открыть в Jira", action: model.openBoardInBrowser).buttonStyle(.textOnly).disabled(!model.isBoardConfigured)
            }
            if let board = model.taskBoard {
                HStack(spacing: 8) {
                    ForEach(board.columns, id: \.name) { column in
                        MChip(text: "\(column.name) · \(column.tasks.count)", isSelected: !hiddenColumns.contains(column.name)) {
                            toggle(column.name)
                        }
                    }
                }
                ForEach(board.columns.filter { !hiddenColumns.contains($0.name) }, id: \.name) { column in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(column.name.uppercased())
                            .font(M3Font.labelMedium)
                            .tracking(0.8)
                            .foregroundStyle(Color(m3.onSurfaceVariant))
                        VStack(spacing: 0) {
                            ForEach(Array(column.tasks.enumerated()), id: \.element.key) { index, task in
                                TaskRow(task: task) { model.openTask(task.key) }
                                if index < column.tasks.count - 1 {
                                    Divider().overlay(Color(m3.outlineVariant))
                                }
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: M3Shape.medium).fill(Color(m3.surfaceContainerLow)))
                        .clipShape(RoundedRectangle(cornerRadius: M3Shape.medium))
                    }
                }
            } else {
                MCard(style: .outlined) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(model.status.boardText).font(M3Font.bodyLarge).foregroundStyle(Color(m3.onSurfaceVariant))
                        if !model.isBoardConfigured {
                            Button("Настроить доску") { model.section = .settings }.buttonStyle(.filled)
                        }
                    }
                }
            }
        }
    }

    private var subtitle: String {
        [model.taskBoard?.sprintName, model.boardSettings?.summary].compactMap { $0 }.joined(separator: " · ")
    }

    private func toggle(_ column: String) {
        if hiddenColumns.contains(column) {
            hiddenColumns.remove(column)
        } else {
            hiddenColumns.insert(column)
        }
    }
}

private struct TaskRow: View {
    let task: JiraTask
    let open: () -> Void
    @State private var isHovered = false
    @Environment(\.m3) private var m3

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(task.key)
                    .font(M3Font.labelLarge.monospacedDigit())
                    .foregroundStyle(Color(m3.brand))
                    .frame(width: 110, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    Text(task.summary).font(M3Font.bodyLarge).foregroundStyle(Color(m3.onSurface))
                        .multilineTextAlignment(.leading)
                    let meta = [task.type, task.priority].compactMap { $0 }
                    if !meta.isEmpty {
                        HStack(spacing: 6) { ForEach(meta, id: \.self) { MChip(text: $0) } }
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(m3.onSurfaceVariant))
                    .opacity(isHovered ? 1 : 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(m3.onSurface).opacity(isHovered ? 0.06 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Открыть \(task.key) в Jira")
    }
}

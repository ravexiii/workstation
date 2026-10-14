#if DEBUG
import AppKit
import SwiftUI
import WorkStationKit

/**
 * Только в отладочной сборке: рисует разделы окна с примерами данных в PNG — проверить вёрстку без экрана, LCD
 * и настоящих серверов. HOME — временная папка: настройки и связка ключей не трогаются.
 */
enum DebugSnapshot {
    /** Синхронно на главном потоке — SwiftUI рисует только там. */
    static func run(to path: String, paths: AppPaths) -> Never {
        MainActor.assumeIsolated {
            do {
                for isDark in [false, true] { try render(to: URL(fileURLWithPath: path), paths: paths, isDark: isDark) }
                exit(0)
            } catch {
                print("Ошибка: \(error.localizedDescription)")
                exit(1)
            }
        }
    }

    @MainActor
    static func render(to directory: URL, paths: AppPaths, isDark: Bool) throws {
        _ = NSApplication.shared
        let store = LcdContentStore()
        let model = AppModel(
            paths: paths,
            mail: MailMonitor(paths: paths, log: { _ in }),
            board: BoardControl(config: nil),
            store: store
        )
        let board = sampleBoard
        let claude = sampleClaude
        store.update(.pages(try TaskBoardRenderer(seed: model.theme.seed).renderPages(board, claude: claude, mail: .unread(6), updatedAt: Date())))
        model.show(board: .shown(taskCount: board.taskCount, updatedAt: Date()))
        model.show(taskBoard: board)
        model.show(claude: claude)
        model.show(mail: .unread(6))
        model.show(newMail: NewMail(sender: "Иванов Пётр", subject: "Отчёт за квартал", receivedAt: Date(), preview: "Коллеги, добрый день! Во вложении отчёт."))
        model.updateLocalState()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for section in AppSection.allCases {
            model.section = section
            let png = try snapshot(MainView(model: model), isDark: isDark)
            try png.write(to: directory.appendingPathComponent("\(section.rawValue)-\(isDark ? "dark" : "light").png"))
        }
    }

    @MainActor
    private static func snapshot(_ view: MainView, isDark: Bool) throws -> Data {
        let size = NSSize(width: 1000, height: 700)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        hosting.display()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { throw RenderError.contextUnavailable }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw RenderError.pngEncodingFailed }
        return png
    }

    static let sampleBoard = TaskBoard(sprintName: "Спринт 42", columns: [
        TaskColumn(name: "In Progress", tasks: [
            JiraTask(key: "PAY-1287", summary: "Отмена операции после таймаута терминала: повторить запрос статуса", type: "Задача", priority: "High"),
            JiraTask(key: "PAY-1301", summary: "Чек при частичной выдаче", type: "Ошибка", priority: "Highest"),
        ]),
        TaskColumn(name: "To Do", tasks: [
            JiraTask(key: "PAY-1310", summary: "Логирование ошибок принтера", type: "Задача", priority: "Medium"),
            JiraTask(key: "PAY-1322", summary: "Обновить SDK вендора до новой версии", type: "История", priority: nil),
        ]),
    ])

    /** Claude в разгаре дня: идёт сессия, лимиты и контекст. */
    private static let sampleClaude = ClaudeStatus(
        activity: ClaudeActivity(state: .working, project: "checkout-app", otherSessions: 1),
        fiveHourLimit: UsageLimit(usedPercent: 38, resetsAt: Date().addingTimeInterval(2 * 3600)),
        weeklyLimit: UsageLimit(usedPercent: 21, resetsAt: Date().addingTimeInterval(4 * 86400)),
        context: ContextUsage(usedPercent: 27, model: "Opus 5.5"),
        service: nil
    )
}
#endif

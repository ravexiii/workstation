#if DEBUG
import AppKit
import SwiftUI
import WorkStationKit

// Демо листает настроения раз в столько секунд
private let demoStepInterval: TimeInterval = 4
private let demoReportDelay: TimeInterval = 0.6
private let snapshotSize = NSSize(width: islandPanelSize.width, height: islandPanelSize.height)
// Взгляд на снимках: чуть вправо и вниз — видно и поворот, и глаза
private let snapshotLook = CGPoint(x: 0.5, y: -0.3)
private let catSheetScale: CGFloat = 8
// Момент для снимка: прыжок со штрихами, кивок, подскок от письма
private let snapshotElapsed: [MascotMood: TimeInterval] = [.attention: 0.1, .tired: 2.0, .newMail: 0.15]
private let wallpaper = Color(red: 0.36, green: 0.42, blue: 0.52)
// Полоска строки меню для снимка значка: рядом системный символ — сравнить размер
private let menuBarStrip = NSSize(width: 120, height: 24)
private let menuBarScale: CGFloat = 4

/**
 * Только в отладочной сборке. `snapshot-island <папка>` — остров в PNG для каждого настроения: тонкий и раскрытый,
 * у выреза и без него. `island-demo` — живой остров на экране с примерами данных: настроения сменяются сами.
 * HOME — временная папка: настройки, связка ключей и установленный агент не трогаются.
 */
enum DebugIsland {
    static func snapshot(to path: String) -> Never {
        MainActor.assumeIsolated {
            do {
                try render(to: URL(fileURLWithPath: path))
                exit(0)
            } catch {
                print("Ошибка: \(error.localizedDescription)")
                exit(1)
            }
        }
    }

    static func runDemo() -> Never {
        MainActor.assumeIsolated {
            NSApplication.shared.setActivationPolicy(.accessory)
            let model = makeModel()
            let island = IslandController(model: model, window: nil, approvalSocket: nil)
            var step = 0
            let timer = Timer(timeInterval: demoStepInterval, repeats: true) { _ in
                MainActor.assumeIsolated {
                    step += 1
                    let scene = demoScenes[step % demoScenes.count]
                    scene.apply(model)
                    if scene.title == demoApprovalScene { island.showDemoApproval(demoApprovals[step % demoApprovals.count]) }
                    // Режим — когда остров успел отозваться на сцену
                    DispatchQueue.main.asyncAfter(deadline: .now() + demoReportDelay) {
                        print("Остров: \(scene.title) → \(island.mode)")
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            demoScenes[0].apply(model)
            print("Остров: \(demoScenes[0].title). Ctrl+C — выход")
            withExtendedLifetime((island, timer)) { NSApplication.shared.run() }
        }
        exit(0)
    }

    @MainActor
    private static func render(to directory: URL) throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let model = makeModel()
        demoScenes[0].apply(model)
        let notched = IslandGeometry(screenWidth: 1728, safeAreaTop: 38, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5, menuBarHeight: 38)
        let external = IslandGeometry(screenWidth: 1920, safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil, menuBarHeight: 25)
        for mood in MascotMood.allCases {
            for (name, geometry, mode) in [("notch-compact", notched, IslandMode.compact), ("notch-expanded", notched, .expanded), ("bar-compact", external, .compact)] {
                let state = IslandState(geometry: geometry)
                state.tickerWidth = islandTickerContentWidth(
                    islandTickerItems(board: model.taskBoard, newMail: model.lastNewMail, now: Date()), isSingleLine: !geometry.hasNotch
                )
                state.mode = mode
                state.isEarLive = true
                state.mood = mood
                state.mascot.show(stillFrame(mood: mood))
                let png = try snapshot(IslandView(state: state, model: model, actions: noActions))
                try png.write(to: directory.appendingPathComponent("\(mood)-\(name).png"))
            }
            // Крупно, как в макете, — сверять рисунок
            let cat = MascotModel()
            cat.show(stillFrame(mood: mood))
            let big = try snapshot(MascotView(mascot: cat).frame(width: catViewWidth * catSheetScale, height: catViewHeight * catSheetScale))
            try big.write(to: directory.appendingPathComponent("cat-\(mood).png"))
        }
        // Живое ушко в каждом состоянии Claude и работающий Codex
        let ears: [(SessionState, MascotMood, AgentKind)] = [
            (.working, .working, .claude), (.attention, .attention, .claude), (.waiting, .idle, .claude), (.working, .working, .codex),
        ]
        for (claudeState, mood, agent) in ears {
            model.show(claude: claudeSample(claudeState, fiveHour: 74, agent: agent))
            let prefix = agent == .claude ? "ear" : "ear-\(agent.rawValue)"
            for (name, geometry) in [("notch", notched), ("bar", external)] {
                let state = IslandState(geometry: geometry)
                state.tickerWidth = islandTickerContentWidth(
                    islandTickerItems(board: model.taskBoard, newMail: model.lastNewMail, now: Date()), isSingleLine: !geometry.hasNotch
                )
                state.mode = .compact
                state.isEarLive = true
                state.mood = mood
                state.mascot.show(stillFrame(mood: mood))
                let png = try snapshot(IslandView(state: state, model: model, actions: noActions))
                try png.write(to: directory.appendingPathComponent("\(prefix)-\(claudeState)-\(name).png"))
            }
        }
        model.show(claude: claudeSample(.attention, fiveHour: 42))
        model.show(newMail: NewMail(sender: "Иванов Пётр", subject: "Отчёт за квартал", receivedAt: Date(), preview: nil))
        let alerts: [(IslandAlertKind, MascotMood)] = [(.permission, .attention), (.finished, .finished), (.newMail, .newMail)]
        for (kind, mood) in alerts {
            for (name, geometry) in [("notch", notched), ("bar", external)] {
                let state = IslandState(geometry: geometry)
                state.tickerWidth = islandTickerContentWidth(
                    islandTickerItems(board: model.taskBoard, newMail: model.lastNewMail, now: Date()), isSingleLine: !geometry.hasNotch
                )
                state.mode = .alert
                state.alert = IslandAlert(kind: kind, startedAt: 0)
                state.mood = mood
                state.mascot.show(stillFrame(mood: mood))
                let png = try snapshot(IslandView(state: state, model: model, actions: noActions))
                try png.write(to: directory.appendingPathComponent("alert-\(kind)-\(name).png"))
            }
        }
        let previewBoard = TaskBoard(sprintName: "Спринт 42", columns: [
            TaskColumn(name: "В работе", tasks: [
                JiraTask(key: "APP-1287", summary: "Добавить поиск по проектам", type: "Задача", priority: "High"),
                JiraTask(key: "APP-1301", summary: "Исправить отступы в списке задач", type: "Ошибка", priority: "Medium"),
            ]),
            TaskColumn(name: "В планах", tasks: [
                JiraTask(key: "APP-1310", summary: "Настроить тёмную тему", type: "Задача", priority: nil),
                JiraTask(key: "APP-1322", summary: "Обновить экран профиля", type: "Задача", priority: nil),
            ]),
        ])
        model.show(taskBoard: previewBoard)
        let mailbox = MailSettings(serverUrl: URL(string: "https://mail.example/")!, login: "demo")
        model.show(newMail: NewMail(sender: "Анна Белова", subject: "Макеты для новой версии",
                                    receivedAt: Date(), preview: "Обновила экраны доски и собрала все комментарии в одном файле. Посмотрите, пожалуйста, до нашей встречи.",
                                    link: mailbox.messageLink(itemId: "AAMkDemo")))
        for (name, geometry) in [("notch", notched), ("bar", external)] {
            for destination in [IslandPreview.board, .mail] {
                let state = IslandState(geometry: geometry)
                state.mode = .expanded
                state.preview = destination
                state.mascot.show(stillFrame(mood: .idle))
                let png = try snapshot(IslandView(state: state, model: model, actions: noActions))
                try png.write(to: directory.appendingPathComponent("preview-\(destination)-\(name).png"))
            }
        }
        model.show(taskBoard: DebugSnapshot.sampleBoard)
        for (index, request) in demoApprovals.enumerated() {
            for (name, geometry) in [("notch", notched), ("bar", external)] {
                let state = IslandState(geometry: geometry)
                state.tickerWidth = islandTickerContentWidth(
                    islandTickerItems(board: model.taskBoard, newMail: model.lastNewMail, now: Date()), isSingleLine: !geometry.hasNotch
                )
                state.mode = .approval
                state.approval = PendingApproval(request: request, deadline: Date().addingTimeInterval(42))
                state.queuedApprovals = index
                state.mood = .attention
                state.mascot.show(stillFrame(mood: .attention))
                let png = try snapshot(IslandView(state: state, model: model, actions: noActions))
                try png.write(to: directory.appendingPathComponent("approval-\(index)-\(name).png"))
            }
        }
        try renderMenuBarIcons(to: directory)
        print("Готово: \(directory.path)")
    }

    /** Значок в строке меню — обычный и «нужно войти», на светлой и тёмной строке, крупно. */
    @MainActor
    private static func renderMenuBarIcons(to directory: URL) throws {
        for needsAttention in [false, true] {
            for isDark in [false, true] {
                let strip = HStack(spacing: 12) {
                    Image(systemName: "wifi")
                    Image(nsImage: menuBarIcon(needsAttention: needsAttention))
                    Image(systemName: "battery.75percent")
                }
                .font(.system(size: 14))
                .foregroundStyle(isDark ? Color.white : Color.black)
                .frame(width: menuBarStrip.width, height: menuBarStrip.height)
                .background(isDark ? Color(white: 0.16) : Color(white: 0.93))
                let renderer = ImageRenderer(content: strip)
                renderer.scale = menuBarScale
                guard let image = renderer.cgImage, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                    throw RenderError.pngEncodingFailed
                }
                let name = "menubar-\(needsAttention ? "attention" : "normal")-\(isDark ? "dark" : "light").png"
                try png.write(to: directory.appendingPathComponent(name))
            }
        }
    }

    @MainActor
    private static func snapshot(_ view: some View) throws -> Data {
        let hosting = NSHostingView(rootView: ZStack(alignment: .top) {
            wallpaper
            view
        }.frame(width: snapshotSize.width, height: snapshotSize.height))
        hosting.frame = NSRect(origin: .zero, size: snapshotSize)
        let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        hosting.display()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { throw RenderError.contextUnavailable }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw RenderError.pngEncodingFailed }
        return png
    }

    @MainActor
    private static func makeModel() -> AppModel {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("workstation-island-demo")
        let paths = AppPaths(home: home)
        let model = AppModel(paths: paths, mail: MailMonitor(paths: paths, log: { _ in }), board: BoardControl(config: nil), store: LcdContentStore())
        let board = DebugSnapshot.sampleBoard
        model.show(board: .shown(taskCount: board.taskCount, updatedAt: Date()))
        model.show(taskBoard: board)
        model.show(mail: .unread(6))
        return model
    }

    /** Неподвижный кадр для снимка: взгляд snapshotLook, у подвижных состояний — самый выразительный момент. */
    private static func stillFrame(mood: MascotMood) -> CatFrame {
        catFrame(CatInput(mood: mood, elapsed: snapshotElapsed[mood] ?? 1, time: 1.2, look: snapshotLook, eyeOpenness: 1, isReduceMotion: false))
    }

    private static let noActions = IslandActions(
        tap: {}, openClaude: {}, preview: { _ in }, open: { _ in }, openTask: { _ in }, openMessage: { _ in }, answer: { _, _ in }
    )
}

/** Шаг демо: что поменять в модели, чтобы маскот сменил настроение. */
private struct DemoScene {
    let title: String
    let apply: @MainActor (AppModel) -> Void
}

private let demoApprovalScene = "Claude ждёт разрешения"
// Обычный запрос, опасный и такой длинный, что разрешить можно только в терминале
private let demoApprovals = [
    ApprovalRequest(
        id: "demo-1", tool: "Bash", detail: "./gradlew testDebugUnitTest --tests '*Checkout*'", isComplete: true,
        project: "jira-lcd", alwaysRule: "Bash(./gradlew testDebugUnitTest:*)", summary: "Bash · gradlew testDebugUnitTest"
    ),
    ApprovalRequest(
        id: "demo-2", tool: "Bash", detail: "rm -rf build/ .gradle/caches", isComplete: true, project: "jira-lcd",
        alwaysRule: "Bash(rm:*)", risk: "удаляет рекурсивно", summary: "Bash · rm"
    ),
    ApprovalRequest(
        id: "demo-3", tool: "Edit",
        detail: "Sources/CheckoutViewModel.kt\n− private val paymentTimeout = 30.seconds\n+ private val paymentTimeout = 60.seconds\n+ private val retryCount = 3",
        isComplete: true,
        project: "jira-lcd", change: "+2 −1", summary: "Edit · CheckoutViewModel.kt"
    ),
    ApprovalRequest(
        id: "demo-4", tool: "apply_patch",
        detail: "Sources/IslandEar.swift\n@@ struct LiveEar\n−     let claude: ClaudeStatus?\n+     let focus: ClaudeFocus",
        isComplete: true, project: "jira-lcd", change: "+1 −1", summary: "apply_patch · IslandEar.swift", agent: .codex
    ),
]

private let demoScenes: [DemoScene] = [
    DemoScene(title: "покой") { model in
        model.show(board: .shown(taskCount: DebugSnapshot.sampleBoard.taskCount, updatedAt: Date()))
        model.show(claude: claudeSample(.waiting, fiveHour: 34))
    },
    DemoScene(title: "Claude работает") { $0.show(claude: claudeSample(.working, fiveHour: 41)) },
    DemoScene(title: "Codex работает") { $0.show(claude: claudeSample(.working, fiveHour: 12, agent: .codex)) },
    DemoScene(title: "Claude закончил") { $0.show(claude: claudeSample(.waiting, fiveHour: 42)) },
    DemoScene(title: "Claude ждёт разрешения") { $0.show(claude: claudeSample(.attention, fiveHour: 42)) },
    DemoScene(title: "новое письмо") { model in
        model.show(claude: claudeSample(.waiting, fiveHour: 42))
        model.show(mail: .unread(7))
        model.show(newMail: NewMail(sender: "Иванов Пётр", subject: "Отчёт за квартал", receivedAt: Date(), preview: nil))
    },
    DemoScene(title: "лимит почти кончился") { $0.show(claude: claudeSample(.working, fiveHour: 93)) },
    DemoScene(title: "Jira не приняла токен") { model in
        model.show(claude: claudeSample(.waiting, fiveHour: 34))
        model.show(board: .tokenRejected)
    },
]

private func claudeSample(_ state: SessionState, fiveHour: Int, agent: AgentKind = .claude) -> ClaudeStatus {
    let action = state == .attention ? "Bash · ./gradlew testDebugUnitTest" : "Edit · CheckoutViewModelTest.kt"
    let limit = UsageLimit(usedPercent: fiveHour, resetsAt: Date().addingTimeInterval(2 * 3600))
    let context = ContextUsage(usedPercent: 27, model: agent == .claude ? "Opus 5.5" : "gpt-5.5")
    let focus = ClaudeFocus(
        state: state, project: "jira-lcd", action: action,
        turnStartedAt: Date().addingTimeInterval(-102), changedAt: Date(), agent: agent, fiveHourLimit: limit, context: context
    )
    return ClaudeStatus(
        activity: ClaudeActivity(
            state: state, project: "jira-lcd", otherSessions: 1, focus: focus, agent: agent,
            lastFinishedAgent: state == .waiting ? agent : nil
        ),
        fiveHourLimit: limit,
        weeklyLimit: UsageLimit(usedPercent: 18, resetsAt: Date().addingTimeInterval(4 * 86400)),
        context: context,
        service: nil
    )
}
#endif

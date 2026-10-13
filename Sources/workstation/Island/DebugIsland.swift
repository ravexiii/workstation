#if DEBUG
import AppKit
import SwiftUI
import WorkStationKit

// Демо листает настроения раз в столько секунд
private let demoStepInterval: TimeInterval = 4
private let snapshotSize = NSSize(width: 520, height: 240)
// Взгляд на снимках: чуть вправо и вниз — видно и поворот, и глаза
private let snapshotLook = CGPoint(x: 0.5, y: -0.3)
private let wallpaper = Color(red: 0.36, green: 0.42, blue: 0.52)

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
            let island = IslandController(model: model, window: nil)
            var step = 0
            let timer = Timer(timeInterval: demoStepInterval, repeats: true) { _ in
                MainActor.assumeIsolated {
                    step += 1
                    let scene = demoScenes[step % demoScenes.count]
                    print("Остров: \(scene.title), режим \(island.mode)")
                    scene.apply(model)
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
                state.mode = mode
                state.mood = mood
                state.mascot.show(stillFrame(mood: mood, isExpanded: mode == .expanded))
                let png = try snapshot(IslandView(state: state, model: model, actions: noActions))
                try png.write(to: directory.appendingPathComponent("\(mood)-\(name).png"))
            }
        }
        print("Готово: \(directory.path)")
    }

    @MainActor
    private static func snapshot(_ view: IslandView) throws -> Data {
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

    /** Неподвижный кадр для снимка: взгляд snapshotLook, тело в середине прыжка, если оно прыгает. */
    private static func stillFrame(mood: MascotMood, isExpanded: Bool) -> MascotFrame {
        let motion = isMoodMoving(mood, elapsed: 0.2) ? moodMotion(mood, elapsed: 0.2, time: 0.3) : .still
        return MascotFrame(
            yaw: Double(snapshotLook.x) * 0.62,
            pitch: Double(snapshotLook.y) * 0.5,
            eyeOpenness: 1,
            isPetted: false,
            mood: mood,
            lift: motion.lift,
            scaleX: motion.scaleX,
            scaleY: motion.scaleY,
            time: isExpanded ? 0.3 : 0
        )
    }

    private static let noActions = IslandActions(expand: {}, openClaude: {}, openMail: {}, openBoard: {})
}

/** Шаг демо: что поменять в модели, чтобы маскот сменил настроение. */
private struct DemoScene {
    let title: String
    let apply: @MainActor (AppModel) -> Void
}

private let demoScenes: [DemoScene] = [
    DemoScene(title: "покой") { model in
        model.show(board: .shown(taskCount: DebugSnapshot.sampleBoard.taskCount, updatedAt: Date()))
        model.show(claude: claudeSample(.waiting, fiveHour: 34))
    },
    DemoScene(title: "Claude работает") { $0.show(claude: claudeSample(.working, fiveHour: 41)) },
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

private func claudeSample(_ state: SessionState, fiveHour: Int) -> ClaudeStatus {
    ClaudeStatus(
        activity: ClaudeActivity(state: state, project: "jira-lcd", otherSessions: 1),
        fiveHourLimit: UsageLimit(usedPercent: fiveHour, resetsAt: Date().addingTimeInterval(2 * 3600)),
        weeklyLimit: UsageLimit(usedPercent: 18, resetsAt: Date().addingTimeInterval(4 * 86400)),
        context: ContextUsage(usedPercent: 27, model: "Opus 5.5"),
        service: nil
    )
}
#endif

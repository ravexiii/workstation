import AppKit
import WorkStationKit

let appVersion = "2.2.1"

private let usage = """
    WorkStation \(appVersion) — доска Jira, почта Exchange, Claude Code и Codex в окне на Mac и на USB-дисплее.
    Установка и настройка — в приложении: откройте WorkStation.app. Команды Терминала:

      workstation open                  открыть окно
      workstation status                что настроено, работает ли и что в логе
      workstation toggle                скрыть доску с LCD (на нём заставка) или вернуть её
      workstation profile import <файл> профиль компании: адреса, домен учёток, цвет, какие письма не считать
      workstation profile export <файл> профиль для коллег — из ваших настроек, без логина и секретов
      workstation profile show | reset  показать профиль или вернуть настройки по умолчанию
      workstation claude-setup [--remove] подключить (или убрать) Claude Code: хуки в ~/.claude/settings.json и в Xcode
      workstation codex-setup [--remove]  подключить (или убрать) Codex: хуки в ~/.codex/hooks.json и в Xcode
      workstation preview <файл.png>    нарисовать страницы LCD в PNG
      workstation uninstall             удалить всё: автозапуск, настройки, секреты, хуки Claude Code и Codex, приложение
    """

@main
struct WorkStationCommand {
    /**
     * Синхронный main: главный поток нужен целиком — агенту под цикл событий AppKit (меню и окно), остальным
     * командам под dispatchMain. Цикл событий, запущенный изнутри задачи главного потока, держал бы его занятым,
     * и ни одна следующая задача главного потока (обновление меню, открытие окна) так и не выполнилась бы.
     */
    static func main() {
        // Иначе при перенаправлении в файл лог копится в буфере и не виден до выхода
        setvbuf(stdout, nil, _IOLBF, 0)
        // Запись в закрытый канал (хук, который Claude Code уже бросил, или setup) — ошибка записи, а не смерть процесса
        signal(SIGPIPE, SIG_IGN)
        let arguments = Array(CommandLine.arguments.dropFirst())
        let paths = AppPaths()
        switch arguments.first {
        case agentCommand?:
            runAgent(paths: paths)
        case nil where AppInstaller.runningApp != nil:
            // Двойной щелчок по приложению: установка, обновление или просто «открыть окно»
            LaunchMode.run(paths: paths)
        case nil:
            // Сборка из исходников (swift run) — сразу агент
            runAgent(paths: paths)
        default:
            break
        }
        #if DEBUG
        if arguments.first == "snapshot-window", arguments.count == 2 { DebugSnapshot.run(to: arguments[1], paths: paths) }
        if arguments.first == "snapshot-island", arguments.count == 2 { DebugIsland.snapshot(to: arguments[1]) }
        if arguments.first == "island-demo" { DebugIsland.runDemo() }
        #endif
        Task {
            do {
                try await perform(arguments, paths: paths)
                exit(0)
            } catch {
                log("Ошибка: \(error.localizedDescription)")
                exit(1)
            }
        }
        dispatchMain()
    }

    /** Агент автозапуска: главный поток — AppKit, доска, почта и LCD — в фоновых задачах и потоке USB. */
    private static func runAgent(paths: AppPaths) -> Never {
        // Без значка в Dock — только строка меню; значок в Dock появляется, пока открыто окно
        NSApplication.shared.setActivationPolicy(.accessory)
        Task {
            do {
                try await RunCommand.run(paths: paths)
                exit(0)
            } catch {
                log("Ошибка: \(error.localizedDescription)")
                exit(1)
            }
        }
        NSApplication.shared.run()
        exit(0)
    }

    private static func perform(_ arguments: [String], paths: AppPaths) async throws {
        switch arguments.first {
        case "preview" where arguments.count == 2:
            try await RunCommand.preview(to: URL(fileURLWithPath: arguments[1]), paths: paths)
        case openWindowCommand:
            try Lifecycle.openWindow(paths: paths)
        case "toggle":
            try Lifecycle.toggle(paths: paths)
        case "status":
            Lifecycle.status(paths: paths)
        case "uninstall":
            try Lifecycle.uninstall(paths: paths)
            print("\(paths.product.displayName) удалён: автозапуск, настройки, секреты из связки ключей, хуки Claude Code и Codex, лог и приложение.")
        case "profile":
            try ProfileCommands.run(arguments: Array(arguments.dropFirst()), paths: paths)
        case "claude-setup":
            try ClaudeCommands.setup(arguments: Array(arguments.dropFirst()), paths: paths)
        case "claude-hook":
            ClaudeCommands.hook(event: arguments.dropFirst().first, paths: paths)
        case "claude-statusline":
            ClaudeCommands.statusLine(paths: paths)
        case "codex-setup":
            try CodexCommands.setup(arguments: Array(arguments.dropFirst()), paths: paths)
        case "codex-hook":
            CodexCommands.hook(event: arguments.dropFirst().first, paths: paths)
        case "render-icon" where arguments.count == 2:
            // Для scripts/package.sh: значок приложения из тех же цветов, что окно
            try writeAppIcns(to: URL(fileURLWithPath: arguments[1]))
        case "--version", "version":
            print(appVersion)
        case "--help", "-h", "help":
            print(usage)
        default:
            print(usage)
            exit(2)
        }
    }
}

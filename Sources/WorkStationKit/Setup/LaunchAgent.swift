import Foundation

// Если агент упадёт, launchd поднимет его снова, но не чаще раза в 30 с
private let restartThrottle = 30
// Сразу после bootout launchd ещё убирает старый агент, и bootstrap отвечает «Input/output error»
private let bootstrapAttempts = 3
private let bootstrapRetryDelay: TimeInterval = 1
private let launchctl = URL(fileURLWithPath: "/bin/launchctl")

public enum LaunchAgentError: LocalizedError, Equatable {
    case launchctl(String)
    case cannotClearLog

    public var errorDescription: String? {
        switch self {
        case .launchctl(let output): return "launchctl не запустил агент: \(output)"
        case .cannotClearLog: return "Не удалось безопасно очистить журнал WorkStation. Проверьте права на файл в ~/Library/Logs."
        }
    }
}

/**
 * Агент автозапуска: стартует при входе в систему и перезапускается после падения. Выход с кодом 0
 * (выключили из меню или «Завершить») не перезапускается — его запускают снова вход в систему или приложение.
 */
func launchAgentPlist(label: String, arguments: [String], logFile: URL) throws -> Data {
    let plist: [String: Any] = [
        "Label": label,
        "ProgramArguments": arguments,
        "RunAtLoad": true,
        "KeepAlive": ["SuccessfulExit": false],
        "ThrottleInterval": restartThrottle,
        "Umask": 0o077,
        "StandardOutPath": logFile.path,
        "StandardErrorPath": logFile.path,
    ]
    return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
}

/** Команда агента: у приложения запуск без аргументов — это двойной щелчок, поэтому агенту нужен «agent». */
func agentArguments(_ paths: AppPaths) -> [String] {
    [paths.installedBinary.path] + (paths.product.installsAsApp ? [agentCommand] : [])
}

/** Режим агента автозапуска у WorkStation.app. */
public let agentCommand = "agent"

public struct LaunchAgent: Sendable {
    private let paths: AppPaths

    public init(paths: AppPaths) {
        self.paths = paths
    }

    /** Ставит агент заново: старый, если был, останавливается — иначе два процесса делили бы один LCD. */
    public func install() throws {
        stop()
        try FileManager.default.createDirectory(at: paths.launchAgentFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: paths.logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try clearLog(paths: paths)
        try launchAgentPlist(label: paths.product.launchAgentLabel, arguments: agentArguments(paths), logFile: paths.logFile).write(to: paths.launchAgentFile, options: .atomic)
        var result = runLaunchctl(["bootstrap", domain, paths.launchAgentFile.path])
        for _ in 1..<bootstrapAttempts where result.status != 0 {
            Thread.sleep(forTimeInterval: bootstrapRetryDelay)
            result = runLaunchctl(["bootstrap", domain, paths.launchAgentFile.path])
        }
        guard result.status == 0 else { throw LaunchAgentError.launchctl(result.output) }
    }

    /**
     * Сначала файл, потом остановка: если удаляет сам агент (кнопка в окне), bootout завершает и его процесс —
     * дальше он ничего не успеет, а автозапуск уже не вернётся при следующем входе.
     */
    public func uninstall() {
        try? FileManager.default.removeItem(at: paths.launchAgentFile)
        stop()
    }

    /** Запускает установленный агент, если он не работает — например, его выключили из меню. Работающий не трогает. */
    public func start() {
        _ = runLaunchctl(["kickstart", "\(domain)/\(paths.product.launchAgentLabel)"])
    }

    public var isRunning: Bool {
        let result = runLaunchctl(["print", "\(domain)/\(paths.product.launchAgentLabel)"])
        return result.status == 0 && isLaunchAgentRunning(printOutput: result.output)
    }

    private func stop() {
        _ = runLaunchctl(["bootout", "\(domain)/\(paths.product.launchAgentLabel)"])
    }

    private var domain: String { "gui/\(getuid())" }
}

/**
 * `launchctl print` отвечает успехом, пока агент просто загружен, — и когда процесс давно вышел. Работает ли он,
 * видно только по строке состояния самого агента (у вложенных разделов отступ больше).
 */
func isLaunchAgentRunning(printOutput: String) -> Bool {
    printOutput.split(separator: "\n").contains { line in
        line.hasPrefix("\t") && !line.hasPrefix("\t\t") && line.trimmingCharacters(in: .whitespaces) == "state = running"
    }
}

private func runLaunchctl(_ arguments: [String]) -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = launchctl
    process.environment = childProcessEnvironment()
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
    } catch {
        return (-1, error.localizedDescription)
    }
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
}

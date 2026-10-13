import Foundation

private let quarantineAttribute = "com.apple.quarantine"

public enum AppInstallerError: LocalizedError {
    case notAnApp(String)
    case cannotReplace(String)

    public var errorDescription: String? {
        switch self {
        case .notAnApp(let path): return "Это не приложение: \(path)"
        case .cannotReplace(let reason): return "Не удалось поставить приложение в ~/Applications: \(reason)"
        }
    }
}

/**
 * Ставит приложение в ~/Applications (без прав администратора): копия во временную папку рядом, потом подмена —
 * в Finder не появится полупустое приложение, а при сбое прежнее остаётся на месте. Карантин с копии снимается:
 * человек уже сам открыл это приложение, а launchd с карантином может молча не запустить агент.
 */
public struct AppInstaller: Sendable {
    private let paths: AppPaths

    public init(paths: AppPaths) {
        self.paths = paths
    }

    /** Приложение, из которого запущена программа; nil — запущена не из .app (сборка из исходников). */
    public static var runningApp: URL? {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        return bundle.pathExtension == "app" ? bundle : nil
    }

    /** Запущена ли именно установленная копия. */
    public func isInstalled(_ app: URL) -> Bool {
        app.resolvingSymlinksInPath().standardizedFileURL.path == paths.installedApp.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /** Версия установленного приложения; nil — не установлено. */
    public var installedVersion: String? {
        Bundle(url: paths.installedApp)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    public func install(from source: URL) throws {
        guard source.pathExtension == "app" else { throw AppInstallerError.notAnApp(source.path) }
        guard !isInstalled(source) else { return }
        let fileManager = FileManager.default
        let target = paths.installedApp
        let folder = target.deletingLastPathComponent()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let fresh = folder.appendingPathComponent(".\(target.lastPathComponent).new")
        let previous = folder.appendingPathComponent(".\(target.lastPathComponent).old")
        try? fileManager.removeItem(at: fresh)
        try? fileManager.removeItem(at: previous)
        try fileManager.copyItem(at: source, to: fresh)
        removeQuarantine(fresh)
        if fileManager.fileExists(atPath: target.path) {
            try fileManager.moveItem(at: target, to: previous)
        }
        do {
            try fileManager.moveItem(at: fresh, to: target)
        } catch {
            // Новое не встало — возвращаем прежнее
            if fileManager.fileExists(atPath: previous.path) { try? fileManager.moveItem(at: previous, to: target) }
            throw AppInstallerError.cannotReplace(error.localizedDescription)
        }
        try? fileManager.removeItem(at: previous)
    }

    public func uninstall() {
        try? FileManager.default.removeItem(at: paths.installedApp)
    }

    private func removeQuarantine(_ app: URL) {
        removexattr(app.path, quarantineAttribute, XATTR_NOFOLLOW)
        let items = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)
        while let item = items?.nextObject() as? URL {
            removexattr(item.path, quarantineAttribute, XATTR_NOFOLLOW)
        }
    }
}

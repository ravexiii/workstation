import Foundation

public enum RunLockError: LocalizedError, Equatable {
    case alreadyRunning
    case cannotOpen(String)

    public var errorDescription: String? {
        switch self {
        case .alreadyRunning:
            return "\(ProductIdentity.current.displayName) уже запущен (автозапуск или другое окно терминала) — второй экземпляр подрался бы с ним за LCD"
        case .cannotOpen(let path):
            return "Не удалось открыть \(path)"
        }
    }
}

/**
 * Не даёт запустить два агента на один LCD. flock снимается сам, когда процесс завершается, даже аварийно,
 * поэтому «зависших» блокировок не бывает.
 */
public final class RunLock {
    private let descriptor: Int32

    public init(file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        descriptor = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw RunLockError.cannotOpen(file.path) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            throw RunLockError.alreadyRunning
        }
    }

    /** Занята ли блокировка — то есть запущен ли уже агент. */
    public static func isHeld(file: URL) -> Bool {
        let descriptor = open(file.path, O_RDWR | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return true }
        flock(descriptor, LOCK_UN)
        return false
    }

    deinit {
        close(descriptor)
    }
}

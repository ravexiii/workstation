import Foundation

public let maxLogBytes = 1_000_000
public let keptLogBytes = 200_000

/**
 * Лог пишет launchd в один файл и сам его не ограничивает. Вырос больше [maxBytes] — остаются последние [keptBytes],
 * с начала строки. Файл тот же: launchd открыл его на дозапись, и агент продолжает писать в него.
 */
public func trimLog(paths: AppPaths, maxBytes: Int = maxLogBytes, keptBytes: Int = keptLogBytes) {
    withOwnItem(paths.logFile, type: S_IFREG, flags: O_RDWR | O_APPEND) { descriptor, info in
        guard keptBytes > 0, keptBytes <= maxBytes, info.st_size > off_t(maxBytes) else { return }
        // log() пишет через print. Не теряем новые строки между чтением хвоста и обнулением файла.
        flockfile(stdout)
        defer { funlockfile(stdout) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        // Захватываем предыдущий байт, чтобы сохранить строку, которая целиком попала в хвост.
        guard (try? file.seek(toOffset: UInt64(info.st_size - off_t(keptBytes) - 1))) != nil,
              let tail = try? file.readToEnd() else { return }
        let lines = tail.firstIndex(of: UInt8(ascii: "\n")).map { tail[tail.index(after: $0)...] } ?? tail.dropFirst()
        guard ftruncate(descriptor, 0) == 0 else { return }
        try? file.write(contentsOf: lines)
    }
}

/** После bootout прежний агент ещё может дописывать лог. Удерживаем его блокировку до конца очистки. */
public func clearLog(paths: AppPaths, timeout: Duration = .seconds(5)) throws {
    try ensurePrivateDirectory(paths.supportDirectory)
    let deadline = ContinuousClock.now + timeout
    while true {
        do {
            let lock = try RunLock(file: paths.lockFile)
            defer { withExtendedLifetime(lock) {} }
            // При первой установке создаём пустой файл. Существующий обнуляем только после проверки владельца и типа.
            var cleared = false
            withOwnItem(paths.logFile, type: S_IFREG, flags: O_RDWR | O_CREAT) { descriptor, _ in
                cleared = fchmod(descriptor, 0o600) == 0 && ftruncate(descriptor, 0) == 0
            }
            guard cleared else { throw LaunchAgentError.cannotClearLog }
            return
        } catch RunLockError.alreadyRunning where ContinuousClock.now < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
}

import Darwin
import Foundation

// Запрос — сотни байт; больше — не наш хук
private let maxRequestBytes = 64 * 1024
private let maxReplyBytes = 4 * 1024
// Хук пишет запрос сразу после подключения; не уложился — не наш
private let requestReadTimeout: TimeInterval = 2
private let writeTimeout: TimeInterval = 2
// Больше висящих запросов не бывает; лишние соединения сразу закрываются
private let maxPending = 16
private let listenBacklog: Int32 = 16
// sun_path — 104 байта вместе с нулём
private let maxSocketPathBytes = 103
// Кончились дескрипторы — перестаём принимать на секунду, а не крутимся в пустом цикле
private let acceptBackoff: TimeInterval = 1

public enum ApprovalSocketError: LocalizedError, Equatable {
    case pathTooLong(String)
    case notASocket(String)
    case system(String)

    public var errorDescription: String? {
        switch self {
        case .pathTooLong(let path): return "Путь к сокету острова слишком длинный: \(path)"
        case .notASocket(let path): return "На месте сокета острова — другой файл: \(path)"
        case .system(let call): return "Сокет острова: \(call) — \(String(cString: strerror(errno)))"
        }
    }
}

/** Ответ агента хуку — на тот же запрос (id). */
struct ApprovalReply: Codable, Equatable {
    let id: String
    let decision: ApprovalDecision
}

/**
 * Агент: принимает запросы хуков на unix-сокете в своей папке (0700, сам сокет — 0600) и держит соединение, пока
 * человек не ответит в острове. Ответ уходит только в то соединение, откуда пришёл запрос; соединения от других
 * пользователей Mac не принимаются. Хук отключился (Esc в Claude Code, таймаут) — onGone, и карточка закрывается.
 */
public final class ApprovalServer: @unchecked Sendable {
    private struct Connection {
        let fd: Int32
        let source: DispatchSourceRead
    }

    private let path: String
    private let listener: Int32
    private let queue = DispatchQueue(label: "workstation.approvals")
    private let queueKey = DispatchSpecificKey<Bool>()
    private let acceptSource: DispatchSourceRead
    private let onRequest: @Sendable (ApprovalRequest) -> Void
    private let onGone: @Sendable (String) -> Void
    // Только на queue
    private var connections: [String: Connection] = [:]
    /** Приняты, но запрос ещё читается: тоже в счёт лимита. */
    private var reading = 0
    private var isAcceptPaused = false
    private var isStopped = false

    /** Колбэки — на внутренней очереди: в интерфейс их переносит сам получатель. */
    public init(
        socket url: URL,
        onRequest: @escaping @Sendable (ApprovalRequest) -> Void,
        onGone: @escaping @Sendable (String) -> Void
    ) throws {
        path = url.path
        guard path.utf8.count <= maxSocketPathBytes else { throw ApprovalSocketError.pathTooLong(path) }
        // Папка сокета — только владельцу: между bind и chmod сокет защищает только она
        let directory = url.deletingLastPathComponent()
        try ensurePrivateDirectory(directory)
        guard chmod(directory.path, 0o700) == 0 else { throw ApprovalSocketError.system("chmod") }
        try removeStaleSocket(path)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ApprovalSocketError.system("socket") }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        guard var address = unixAddress(path) else {
            close(fd)
            throw ApprovalSocketError.pathTooLong(path)
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        // Подключиться к unix-сокету можно только с правом записи на него: 0600 — только владелец
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, listenBacklog) == 0 else {
            let error = ApprovalSocketError.system("bind/listen")
            close(fd)
            unlink(path)
            throw error
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listener = fd
        acceptSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        self.onRequest = onRequest
        self.onGone = onGone
        queue.setSpecific(key: queueKey, value: true)
        acceptSource.setEventHandler { [weak self] in self?.acceptPending() }
        acceptSource.setCancelHandler { close(fd) }
        acceptSource.resume()
    }

    deinit {
        stop()
    }

    /**
     * Ответ человека. [delivered] — дошёл ли он до хука: тот мог уже сдаться (Esc в Claude Code, таймаут), и тогда
     * в журнал писать нечего. Вызывается на внутренней очереди.
     */
    public func reply(_ id: String, _ decision: ApprovalDecision, delivered: (@Sendable (Bool) -> Void)? = nil) {
        queue.async { [self] in
            guard let connection = connections.removeValue(forKey: id) else {
                delivered?(false)
                return
            }
            let isWritten = encodeLine(ApprovalReply(id: id, decision: decision)).map { writeAll(connection.fd, $0) } ?? false
            connection.source.cancel()
            delivered?(isWritten)
        }
    }

    /** Можно звать откуда угодно, в том числе из deinit на собственной очереди. */
    public func stop() {
        if DispatchQueue.getSpecific(key: queueKey) == true {
            teardown()
        } else {
            queue.sync { teardown() }
        }
    }

    private func teardown() {
        guard !isStopped else { return }
        isStopped = true
        connections.values.forEach { $0.source.cancel() }
        connections = [:]
        if isAcceptPaused { acceptSource.resume() }
        acceptSource.cancel()
        unlink(path)
    }

    private func acceptPending() {
        while !isStopped {
            let client = accept(listener, nil, nil)
            guard client >= 0 else {
                if errno == EMFILE || errno == ENFILE { pauseAccepting() }
                return
            }
            guard prepareClient(client) else {
                close(client)
                continue
            }
            reading += 1
            // Запрос читается не на очереди сервера: медленный клиент не задержит остальных. Хуку не верим на
            // слово — запрос проверяется заново (rechecked)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let request = readLine(client, maxBytes: maxRequestBytes, timeout: requestReadTimeout)
                    .flatMap { try? JSONDecoder().decode(ApprovalRequest.self, from: $0) }?
                    .rechecked()
                guard let self else {
                    close(client)
                    return
                }
                self.queue.async { [weak self] in
                    guard let self else {
                        close(client)
                        return
                    }
                    reading -= 1
                    guard let request else {
                        close(client)
                        return
                    }
                    register(request, client)
                }
            }
        }
    }

    private func pauseAccepting() {
        guard !isAcceptPaused else { return }
        isAcceptPaused = true
        acceptSource.suspend()
        queue.asyncAfter(deadline: .now() + acceptBackoff) { [weak self] in
            guard let self, isAcceptPaused, !isStopped else { return }
            isAcceptPaused = false
            acceptSource.resume()
        }
    }

    /** Только процессы этого же пользователя, без SIGPIPE, в обычном (блокирующем) режиме. */
    private func prepareClient(_ fd: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid(), connections.count + reading < maxPending else { return false }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
        noSigPipe(fd)
        setTimeout(fd, SO_SNDTIMEO, writeTimeout)
        return true
    }

    private func register(_ request: ApprovalRequest, _ fd: Int32) {
        guard !isStopped, connections[request.id] == nil, connections.count < maxPending else {
            close(fd)
            return
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.checkGone(request.id, fd) }
        source.setCancelHandler { close(fd) }
        connections[request.id] = Connection(fd: fd, source: source)
        source.resume()
        onRequest(request)
    }

    /** Хук больше ничего не пишет: чтение возможно, только когда он отключился. */
    private func checkGone(_ id: String, _ fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 256)
        let count = recv(fd, &buffer, buffer.count, MSG_DONTWAIT)
        if count > 0 || (count < 0 && (errno == EAGAIN || errno == EINTR)) { return }
        guard let connection = connections.removeValue(forKey: id) else { return }
        connection.source.cancel()
        onGone(id)
    }
}

/**
 * Хук: спрашивает агента и ждёт ответа не дольше [timeout]. nil — агента нет, он не ответил или ответ непонятный:
 * тогда хук промолчит, и Claude Code спросит в терминале как обычно. Агента нет — ответ сразу, без ожидания.
 */
public func askForApproval(_ request: ApprovalRequest, socket url: URL, timeout: TimeInterval) -> ApprovalDecision? {
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    noSigPipe(fd)
    guard connectUnixSocket(fd, path: url.path) else { return nil }
    // Отвечает процесс этой же учётки — не кто-то, подложивший сокет
    var uid: uid_t = 0
    var gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return nil }
    setTimeout(fd, SO_SNDTIMEO, writeTimeout)
    guard let line = encodeLine(request), writeAll(fd, line),
          let answer = readLine(fd, maxBytes: maxReplyBytes, timeout: timeout),
          let reply = try? JSONDecoder().decode(ApprovalReply.self, from: answer),
          reply.id == request.id
    else { return nil }
    return reply.decision
}

/** Подключает [fd] к unix-сокету [path]; false — сокета нет или его никто не слушает. */
func connectUnixSocket(_ fd: Int32, path: String) -> Bool {
    guard var address = unixAddress(path) else { return false }
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    } == 0
}

private func unixAddress(_ path: String) -> sockaddr_un? {
    let bytes = Array(path.utf8)
    guard bytes.count <= maxSocketPathBytes else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
        buffer.copyBytes(from: bytes)
        buffer[bytes.count] = 0
    }
    return address
}

/** Прежний сокет (агент упал) убираем; обычный файл на его месте не трогаем — это не наш. */
private func removeStaleSocket(_ path: String) throws {
    var info = stat()
    guard lstat(path, &info) == 0 else { return }
    guard (info.st_mode & S_IFMT) == S_IFSOCK else { throw ApprovalSocketError.notASocket(path) }
    unlink(path)
}

private func noSigPipe(_ fd: Int32) {
    var one: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
}

private func setTimeout(_ fd: Int32, _ option: Int32, _ seconds: TimeInterval) {
    let clamped = max(0.001, seconds)
    var time = timeval(tv_sec: Int(clamped), tv_usec: Int32((clamped - floor(clamped)) * 1_000_000))
    _ = setsockopt(fd, SOL_SOCKET, option, &time, socklen_t(MemoryLayout<timeval>.size))
}

private func encodeLine<Value: Encodable>(_ value: Value) -> Data? {
    guard let data = try? JSONEncoder().encode(value) else { return nil }
    return data + Data("\n".utf8)
}

private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { buffer in
        var offset = 0
        while offset < buffer.count {
            let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
            if written < 0 && errno == EINTR { continue }
            guard written > 0 else { return false }
            offset += written
        }
        return true
    }
}

/** Строка до \n, не длиннее [maxBytes] и не дольше [timeout]; nil — не дождались, оборвалось или слишком длинно. */
private func readLine(_ fd: Int32, maxBytes: Int, timeout: TimeInterval) -> Data? {
    let deadline = Date().addingTimeInterval(timeout)
    var received = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while received.count <= maxBytes {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { return nil }
        setTimeout(fd, SO_RCVTIMEO, remaining)
        let count = recv(fd, &buffer, buffer.count, 0)
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { return nil }
        received.append(contentsOf: buffer[0..<count])
        if let end = received.firstIndex(of: UInt8(ascii: "\n")) { return received[received.startIndex..<end] }
    }
    return nil
}

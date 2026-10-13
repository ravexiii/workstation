import Foundation

// Файлы хуков и statusLine — сотни байт; больше — не наш файл
private let maxSmallFileBytes = 64 * 1024
// Сессий одновременно — единицы; сотни свежих файлов хватит с запасом, остальное читать незачем
private let maxJsonFiles = 100

/**
 * Небольшой файл, который пишет другая программа (хуки Claude Code): только обычный файл — не ссылка и не FIFO,
 * на чтении которого агент повис бы, — и не больше [maxBytes]; иначе nil.
 */
func readSmallFile(_ url: URL, maxBytes: Int = maxSmallFileBytes) -> Data? {
    let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= maxBytes,
          let data = try? handle.read(upToCount: maxBytes + 1) ?? Data(), data.count <= maxBytes
    else { return nil }
    return data
}

struct JsonFile {
    let url: URL
    let modifiedAt: Date
}

/** *.json в [directory] — обычные файлы, свежие первыми; временные файлы атомарной записи сюда не попадают. */
func jsonFiles(in directory: URL) -> [JsonFile] {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
    let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []
    let found = files.filter { $0.pathExtension == "json" }.compactMap { url -> JsonFile? in
        guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
              let modifiedAt = values.contentModificationDate
        else { return nil }
        return JsonFile(url: url, modifiedAt: modifiedAt)
    }
    return Array(found.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(maxJsonFiles))
}

/**
 * Новая папка — только для владельца: её содержимое другим пользователям Mac не видно, даже если файл создан с 0644.
 * Права уже существующей не меняет — папки старых версий закрывает агент при запуске (restrictSupportFiles).
 */
public func ensurePrivateDirectory(_ directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
}

/** Пишет атомарно и оставляет файл только владельцу. */
func writePrivateFile(_ data: Data, to file: URL) throws {
    try data.write(to: file, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
}

/** Сколько байт отдал stdin, но не больше [maxBytes]; остальное дочитывается и выбрасывается — писатель не повиснет. */
public func readStandardInput(maxBytes: Int) -> Data? {
    let input = FileHandle.standardInput
    var data = Data()
    while let chunk = try? input.read(upToCount: 64 * 1024), !chunk.isEmpty {
        if data.count + chunk.count > maxBytes {
            while let rest = try? input.read(upToCount: 64 * 1024), !rest.isEmpty {}
            return nil
        }
        data.append(chunk)
    }
    return data
}

/**
 * Окружение для дочерних программ (launchctl, iconutil, установленная копия): без переменных с токенами и паролями —
 * JIRA_TOKEN для setup незачем знать launchctl, а из окружения процесса его видно другим программам пользователя.
 */
public func childProcessEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
    environment.filter { name, _ in
        let upper = name.uppercased()
        return !["TOKEN", "PASSWORD", "SECRET"].contains { upper.contains($0) } && !upper.hasSuffix("_KEY")
    }
}

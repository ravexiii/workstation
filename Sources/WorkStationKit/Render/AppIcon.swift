import Foundation

private let iconutil = URL(fileURLWithPath: "/usr/bin/iconutil")
// Размеры, которые macOS берёт из .icns: по два на каждый — обычный и для Retina
private let iconSizes = [16, 32, 128, 256, 512]

public enum AppIconError: LocalizedError {
    case iconutil(String)

    public var errorDescription: String? {
        switch self {
        case .iconutil(let output): return "Не удалось собрать значок приложения: \(output)"
        }
    }
}

/** Собирает .icns из значков всех размеров через iconutil — он есть на любом Mac. [render] — PNG стороной size точек. */
public func writeAppIcns(to file: URL, render: (Int) throws -> Data) throws {
    let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("workstation-\(UUID().uuidString).iconset")
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: iconset) }
    for size in iconSizes {
        try render(size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
        try render(size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
    }
    let process = Process()
    process.executableURL = iconutil
    process.environment = childProcessEnvironment()
    process.arguments = ["-c", "icns", iconset.path, "-o", file.path]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let message = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw AppIconError.iconutil(String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

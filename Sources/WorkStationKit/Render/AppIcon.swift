import CoreGraphics
import Foundation

// Значок рисуется в сетке 1024×1024, как шаблон значков macOS: карточка 824 с отступом 100 и скруглением 185
private let iconGrid: CGFloat = 1024
private let cardInset: CGFloat = 100
private let cardRadius: CGFloat = 185
private let rowTops: [CGFloat] = [330, 480, 630]
private let rowHeight: CGFloat = 64
private let keyLeft: CGFloat = 210
private let keyWidth: CGFloat = 170
private let lineGap: CGFloat = 36
private let lineWidths: [CGFloat] = [400, 320, 360]
private let badge = CGRect(x: 660, y: 150, width: 230, height: 230)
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

/** Значок приложения: тёмная карточка со списком задач и красный значок почты в углу — как доска на LCD. */
public func renderAppIcon(size: Int, seed: Rgb = defaultSeedColor) throws -> Data {
    let palette = LcdPalette(theme: MaterialTheme(seed: seed))
    guard let context = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw RenderError.contextUnavailable }
    let scale = CGFloat(size) / iconGrid
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: scale, y: -scale)

    let card = CGRect(x: cardInset, y: cardInset, width: iconGrid - 2 * cardInset, height: iconGrid - 2 * cardInset)
    fillRounded(card, radius: cardRadius, color: palette.background, in: context)
    for (top, lineWidth) in zip(rowTops, lineWidths) {
        let key = CGRect(x: keyLeft, y: top, width: keyWidth, height: rowHeight)
        fillRounded(key, radius: rowHeight / 2, color: palette.accent, in: context)
        let line = CGRect(x: key.maxX + lineGap, y: top, width: lineWidth - keyWidth, height: rowHeight)
        fillRounded(line, radius: rowHeight / 2, color: palette.textSecondary, in: context)
    }
    context.setFillColor(palette.accent)
    context.fillEllipse(in: badge)

    guard let image = context.makeImage() else { throw RenderError.contextUnavailable }
    return try encodePng(image)
}

/** Собирает .icns из значков всех размеров через iconutil — он есть на любом Mac. */
public func writeAppIcns(to file: URL) throws {
    let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("workstation-\(UUID().uuidString).iconset")
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: iconset) }
    for size in iconSizes {
        try renderAppIcon(size: size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
        try renderAppIcon(size: size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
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

private func fillRounded(_ rect: CGRect, radius: CGFloat, color: CGColor, in context: CGContext) {
    context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.setFillColor(color)
    context.fillPath()
}

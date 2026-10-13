import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Максимум, который принимает LCD для рекламного слота (портрет, как image_lcd.png)
let pageWidth = 600
let pageHeight = 1024
/** Поля страницы — у доски и у всплывашки одинаковые. */
let pagePadding: CGFloat = 32

/**
 * Холст страницы LCD с залитым фоном. Координаты как на Android: начало в левом верхнем углу, y растёт вниз.
 */
func makePageCanvas(background: CGColor) throws -> CGContext {
    guard let context = CGContext(
        data: nil,
        width: pageWidth,
        height: pageHeight,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw RenderError.contextUnavailable }

    context.translateBy(x: 0, y: CGFloat(pageHeight))
    context.scaleBy(x: 1, y: -1)
    // Иначе в перевёрнутой системе координат глифы рисуются вверх ногами
    context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    context.setFillColor(background)
    context.fill(CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight))
    return context
}

func encodePng(_ image: CGImage) throws -> Data {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
        throw RenderError.pngEncodingFailed
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw RenderError.pngEncodingFailed }
    return data as Data
}

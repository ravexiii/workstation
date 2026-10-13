import Foundation

// Белая точка D65 — как у sRGB
private let whiteX = 0.95047
private let whiteY = 1.0
private let whiteZ = 1.08883
private let gamutSearchSteps = 24

/**
 * Цвет в CIE LCh: светлота L* (0 — чёрный, 100 — белый), насыщенность и оттенок в градусах. Тон Material 3 —
 * это и есть L*, поэтому палитры строятся здесь, без HCT: оттенки чуть отличаются, а светлота — та же, что у Material.
 */
public struct Lch: Equatable, Sendable {
    public let lightness: Double
    public let chroma: Double
    public let hue: Double

    public init(lightness: Double, chroma: Double, hue: Double) {
        self.lightness = lightness
        self.chroma = chroma
        let wrapped = hue.truncatingRemainder(dividingBy: 360)
        self.hue = wrapped < 0 ? wrapped + 360 : wrapped
    }

    public init(_ rgb: Rgb) {
        let (r, g, b) = (linear(rgb.red), linear(rgb.green), linear(rgb.blue))
        let x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / whiteX
        let y = (0.2126729 * r + 0.7151522 * g + 0.0721750 * b) / whiteY
        let z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / whiteZ
        let (fx, fy, fz) = (labF(x), labF(y), labF(z))
        let a = 500 * (fx - fy)
        let bValue = 200 * (fy - fz)
        self.init(lightness: 116 * fy - 16, chroma: (a * a + bValue * bValue).squareRoot(), hue: atan2(bValue, a) * 180 / .pi)
    }

    /** sRGB; nil — такого цвета у экрана нет (слишком насыщенный для этой светлоты). */
    public var rgb: Rgb? {
        let fy = (lightness + 16) / 116
        let radians = hue * .pi / 180
        let fx = fy + chroma * cos(radians) / 500
        let fz = fy - chroma * sin(radians) / 200
        let (x, y, z) = (labFInverse(fx) * whiteX, labFInverse(fy) * whiteY, labFInverse(fz) * whiteZ)
        let r = 3.2404542 * x - 1.5371385 * y - 0.4985314 * z
        let g = -0.9692660 * x + 1.8760108 * y + 0.0415560 * z
        let b = 0.0556434 * x - 0.2040259 * y + 1.0572252 * z
        let tolerance = 1e-4
        guard [r, g, b].allSatisfy({ $0 >= -tolerance && $0 <= 1 + tolerance }) else { return nil }
        return Rgb(red: gammaEncoded(max(r, 0)), green: gammaEncoded(max(g, 0)), blue: gammaEncoded(max(b, 0)))
    }
}

private func labF(_ t: Double) -> Double {
    t > 216.0 / 24389 ? cbrt(t) : (24389.0 / 27 * t + 16) / 116
}

private func labFInverse(_ t: Double) -> Double {
    let cube = t * t * t
    return cube > 216.0 / 24389 ? cube : (116 * t - 16) * 27 / 24389
}

/**
 * Тональная палитра Material 3: один оттенок и насыщенность на всех тонах 0…100. Если на каком-то тоне экран
 * такой насыщенности не умеет, она снижается до ближайшей возможной — оттенок и светлота сохраняются.
 */
public struct TonalPalette: Equatable, Sendable {
    public let hue: Double
    public let chroma: Double

    public init(hue: Double, chroma: Double) {
        self.hue = hue
        self.chroma = chroma
    }

    public func tone(_ tone: Double) -> Rgb {
        let lightness = min(max(tone, 0), 100)
        if let exact = Lch(lightness: lightness, chroma: chroma, hue: hue).rgb { return exact }
        // Насыщенность, при которой цвет ещё есть на экране, — делением пополам
        var low = 0.0
        var high = chroma
        for _ in 0..<gamutSearchSteps {
            let middle = (low + high) / 2
            if Lch(lightness: lightness, chroma: middle, hue: hue).rgb != nil { low = middle } else { high = middle }
        }
        return Lch(lightness: lightness, chroma: low, hue: hue).rgb ?? Rgb(red: lightness / 100, green: lightness / 100, blue: lightness / 100)
    }
}

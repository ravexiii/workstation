import XCTest
@testable import WorkStationKit

final class MaterialThemeTests: XCTestCase {
    private let seeds = [defaultSeedColor, Rgb(hex: 0xF14635), Rgb(hex: 0x0052CC), Rgb(hex: 0x808080), Rgb(hex: 0xFFEB3B)]

    func testParsesAndPrintsHexColors() {
        XCTAssertEqual(Rgb(hexString: "#f14635")?.hexString, "#F14635")
        XCTAssertNil(Rgb(hexString: "#F1463"))
        XCTAssertNil(Rgb(hexString: "#GG4635"))
        XCTAssertEqual(Rgb(hex: 0x6750A4).hex, 0x6750A4)
    }

    func testLabRoundTripKeepsColor() {
        for hex: UInt32 in [0x000000, 0xFFFFFF, 0xF14635, 0x3DD68C, 0x6750A4, 0x111214] {
            let color = Rgb(hex: hex)
            XCTAssertEqual(Lch(color).rgb?.hex, hex, String(format: "%06X", hex))
        }
    }

    func testPaletteToneIsLightness() {
        for seed in seeds {
            let color = Lch(seed)
            let palette = TonalPalette(hue: color.hue, chroma: color.chroma)
            for tone in stride(from: 0.0, through: 100, by: 10) {
                XCTAssertEqual(Lch(palette.tone(tone)).lightness, tone, accuracy: 1, "\(seed.hexString) tone \(tone)")
            }
        }
    }

    func testTextOnColorsIsReadableInBothSchemes() {
        for seed in seeds {
            let theme = MaterialTheme(seed: seed)
            for scheme in [theme.light, theme.dark] {
                let pairs: [(String, Rgb, Rgb)] = [
                    ("primary", scheme.onPrimary, scheme.primary),
                    ("primaryContainer", scheme.onPrimaryContainer, scheme.primaryContainer),
                    ("secondaryContainer", scheme.onSecondaryContainer, scheme.secondaryContainer),
                    ("error", scheme.onError, scheme.error),
                    ("surface", scheme.onSurface, scheme.surface),
                    ("surfaceContainerHighest", scheme.onSurfaceVariant, scheme.surfaceContainerHighest),
                ]
                for (name, text, background) in pairs {
                    XCTAssertGreaterThanOrEqual(text.contrast(with: background), 4.5, "\(seed.hexString) dark=\(scheme.isDark) \(name)")
                }
                XCTAssertGreaterThanOrEqual(scheme.brand.contrast(with: scheme.surface), 4.5, "\(seed.hexString) brand")
            }
        }
    }

    func testBrandKeepsCompanyColorWhenItIsReadable() {
        XCTAssertEqual(MaterialTheme(seed: Rgb(hex: 0xF14635)).dark.brand, Rgb(hex: 0xF14635))
        XCTAssertNotEqual(MaterialTheme(seed: Rgb(hex: 0xFFEB3B)).light.brand, Rgb(hex: 0xFFEB3B), "жёлтый на белом не читается")
    }

    func testDarkSchemeIsDarkAndLightIsLight() {
        let theme = MaterialTheme()
        XCTAssertLessThan(theme.dark.surface.luminance, 0.02)
        XCTAssertGreaterThan(theme.light.surface.luminance, 0.9)
        XCTAssertLessThan(theme.dark.surfaceContainerLow.luminance, theme.dark.surfaceContainerHighest.luminance)
    }
}

import Foundation

/** Базовый цвет Material 3 — нейтральный, когда профиль компании свой цвет не задал. */
public let defaultSeedColor = Rgb(hex: 0x6750A4)
// Ошибка — красный Material 3 (#B3261E), от цвета компании не зависит
private let errorSeed = Rgb(hex: 0xB3261E)
private let goodSeed = Rgb(hex: 0x3DD68C)
private let warningSeed = Rgb(hex: 0xF5A623)
/** Цвет Claude — фирменный оранжевый Anthropic, одинаковый в обеих схемах. */
public let claudeColor = Rgb(hex: 0xD97757)
// Серый цвет компании дал бы серую тему — у primary всегда хоть немного цвета
private let minPrimaryChroma = 24.0
private let secondaryChroma = 16.0
private let tertiaryChroma = 24.0
private let tertiaryHueShift = 60.0
private let neutralChroma = 4.0
private let neutralVariantChroma = 8.0
private let statusChroma = 48.0
// Акцент — сам цвет компании, если он читается на фоне: им пишут ключи задач, а текст читается от 4.5
private let minBrandContrast = 4.5

/** Цветовые роли Material 3 для светлой или тёмной темы. */
public struct MaterialScheme: Equatable, Sendable {
    public let isDark: Bool
    public let primary: Rgb
    public let onPrimary: Rgb
    public let primaryContainer: Rgb
    public let onPrimaryContainer: Rgb
    public let secondary: Rgb
    public let onSecondary: Rgb
    public let secondaryContainer: Rgb
    public let onSecondaryContainer: Rgb
    public let tertiary: Rgb
    public let onTertiary: Rgb
    public let tertiaryContainer: Rgb
    public let onTertiaryContainer: Rgb
    public let error: Rgb
    public let onError: Rgb
    public let errorContainer: Rgb
    public let onErrorContainer: Rgb
    public let surface: Rgb
    public let surfaceContainerLowest: Rgb
    public let surfaceContainerLow: Rgb
    public let surfaceContainer: Rgb
    public let surfaceContainerHigh: Rgb
    public let surfaceContainerHighest: Rgb
    public let onSurface: Rgb
    public let onSurfaceVariant: Rgb
    public let outline: Rgb
    public let outlineVariant: Rgb
    public let inverseSurface: Rgb
    public let inverseOnSurface: Rgb
    /** Цвет компании как есть (или ближайший читаемый на surface) — ключи задач, значок почты. */
    public let brand: Rgb
    /** Всё хорошо: сервис работает, лимит далеко. */
    public let good: Rgb
    /** Внимание: лимит близко, нужно разрешение. */
    public let warning: Rgb
    public let claude: Rgb
}

/** Светлая и тёмная схемы из одного цвета компании. */
public struct MaterialTheme: Equatable, Sendable {
    public let seed: Rgb
    public let light: MaterialScheme
    public let dark: MaterialScheme

    public init(seed: Rgb = defaultSeedColor) {
        self.seed = seed
        let palettes = Palettes(seed: seed)
        light = palettes.scheme(isDark: false)
        dark = palettes.scheme(isDark: true)
    }
}

private struct Palettes {
    let seed: Rgb
    let primary: TonalPalette
    let secondary: TonalPalette
    let tertiary: TonalPalette
    let neutral: TonalPalette
    let neutralVariant: TonalPalette
    let error: TonalPalette
    let good: TonalPalette
    let warning: TonalPalette

    init(seed: Rgb) {
        let color = Lch(seed)
        self.seed = seed
        // Цвет компании сохраняет свою насыщенность — бренд не должен выцвести до пастели
        primary = TonalPalette(hue: color.hue, chroma: max(color.chroma, minPrimaryChroma))
        secondary = TonalPalette(hue: color.hue, chroma: secondaryChroma)
        tertiary = TonalPalette(hue: color.hue + tertiaryHueShift, chroma: tertiaryChroma)
        neutral = TonalPalette(hue: color.hue, chroma: neutralChroma)
        neutralVariant = TonalPalette(hue: color.hue, chroma: neutralVariantChroma)
        error = TonalPalette(hue: Lch(errorSeed).hue, chroma: Lch(errorSeed).chroma)
        good = TonalPalette(hue: Lch(goodSeed).hue, chroma: statusChroma)
        warning = TonalPalette(hue: Lch(warningSeed).hue, chroma: statusChroma)
    }

    func scheme(isDark: Bool) -> MaterialScheme {
        // Тоны ролей — как в Material 3: светлая тема на 40/90, тёмная на 80/30
        let (accent, onAccent, container, onContainer) = isDark ? (80.0, 20.0, 30.0, 90.0) : (40.0, 100.0, 90.0, 10.0)
        let surface = isDark ? neutral.tone(6) : neutral.tone(98)
        return MaterialScheme(
            isDark: isDark,
            primary: primary.tone(accent),
            onPrimary: primary.tone(onAccent),
            primaryContainer: primary.tone(container),
            onPrimaryContainer: primary.tone(onContainer),
            secondary: secondary.tone(accent),
            onSecondary: secondary.tone(onAccent),
            secondaryContainer: secondary.tone(container),
            onSecondaryContainer: secondary.tone(onContainer),
            tertiary: tertiary.tone(accent),
            onTertiary: tertiary.tone(onAccent),
            tertiaryContainer: tertiary.tone(container),
            onTertiaryContainer: tertiary.tone(onContainer),
            error: error.tone(accent),
            onError: error.tone(onAccent),
            errorContainer: error.tone(container),
            onErrorContainer: error.tone(onContainer),
            surface: surface,
            surfaceContainerLowest: neutral.tone(isDark ? 4 : 100),
            surfaceContainerLow: neutral.tone(isDark ? 10 : 96),
            surfaceContainer: neutral.tone(isDark ? 12 : 94),
            surfaceContainerHigh: neutral.tone(isDark ? 17 : 92),
            surfaceContainerHighest: neutral.tone(isDark ? 22 : 90),
            onSurface: neutral.tone(isDark ? 90 : 10),
            onSurfaceVariant: neutralVariant.tone(isDark ? 80 : 30),
            outline: neutralVariant.tone(isDark ? 60 : 50),
            outlineVariant: neutralVariant.tone(isDark ? 30 : 80),
            inverseSurface: neutral.tone(isDark ? 90 : 20),
            inverseOnSurface: neutral.tone(isDark ? 20 : 95),
            brand: readableBrand(on: surface, isDark: isDark),
            good: good.tone(isDark ? 80 : 40),
            warning: warning.tone(isDark ? 80 : 40),
            claude: claudeColor
        )
    }

    /** Цвет компании, а если он сливается с фоном — ближайший к нему тон, который читается. */
    private func readableBrand(on surface: Rgb, isDark: Bool) -> Rgb {
        if seed.contrast(with: surface) >= minBrandContrast { return seed }
        let start = Lch(seed).lightness
        let palette = TonalPalette(hue: Lch(seed).hue, chroma: Lch(seed).chroma)
        let tones = stride(from: start, through: isDark ? 100 : 0, by: isDark ? 1 : -1)
        return tones.lazy.map(palette.tone).first { $0.contrast(with: surface) >= minBrandContrast } ?? (isDark ? primary.tone(80) : primary.tone(40))
    }
}

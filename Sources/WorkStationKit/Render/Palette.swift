import CoreGraphics

private let white = Rgb(hex: 0xFFFFFF)
private let black = Rgb(hex: 0x000000)

/**
 * Цвета страниц LCD — тёмная схема Material 3 из цвета компании: тональные поверхности вместо теней, акцент компании
 * у ключей задач и значка почты, оранжевый Claude у карточки Claude.
 */
struct LcdPalette {
    let background: CGColor
    let card: CGColor
    let track: CGColor
    let divider: CGColor
    let textPrimary: CGColor
    let textSecondary: CGColor
    /** Цвет компании — ключи задач, значок почты с непрочитанными. */
    let accent: CGColor
    /** Текст на акценте: белый или чёрный — что читается лучше. */
    let onAccent: CGColor
    /** Тональный чип — заголовки колонок. */
    let chip: CGColor
    let onChip: CGColor
    let claude: CGColor
    let good: CGColor
    let warning: CGColor
    let bad: CGColor
    let idle: CGColor

    init(theme: MaterialTheme = MaterialTheme()) {
        let scheme = theme.dark
        background = scheme.surface.cgColor
        card = scheme.surfaceContainerHigh.cgColor
        track = scheme.surfaceContainerHighest.cgColor
        divider = scheme.outlineVariant.cgColor
        textPrimary = scheme.onSurface.cgColor
        textSecondary = scheme.onSurfaceVariant.cgColor
        accent = scheme.brand.cgColor
        onAccent = (scheme.brand.contrast(with: white) >= scheme.brand.contrast(with: black) ? white : black).cgColor
        chip = scheme.secondaryContainer.cgColor
        onChip = scheme.onSecondaryContainer.cgColor
        claude = scheme.claude.cgColor
        good = scheme.good.cgColor
        warning = scheme.warning.cgColor
        bad = scheme.error.cgColor
        idle = scheme.outline.cgColor
    }
}

extension Rgb {
    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: 1)
    }
}

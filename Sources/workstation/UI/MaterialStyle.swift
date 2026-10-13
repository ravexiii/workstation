import SwiftUI
import WorkStationKit

// Material 3 в SwiftUI без зависимостей: цвета — роли схемы из цвета компании (WorkStationKit/Theme), шрифты —
// шкала Material на системном шрифте, формы — скругления Material.

extension Color {
    init(_ rgb: Rgb) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

private struct MaterialSchemeKey: EnvironmentKey {
    static let defaultValue = MaterialTheme().light
}

extension EnvironmentValues {
    /** Роли цвета для текущей темы macOS (светлая или тёмная). */
    var m3: MaterialScheme {
        get { self[MaterialSchemeKey.self] }
        set { self[MaterialSchemeKey.self] = newValue }
    }
}

/** Отдаёт вложенным видам схему под тему macOS: переключили тёмную — окно перекрашивается само. */
struct MaterialThemed<Content: View>: View {
    let theme: MaterialTheme
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        content().environment(\.m3, colorScheme == .dark ? theme.dark : theme.light)
    }
}

/** Шкала шрифтов Material 3. */
enum M3Font {
    static let displaySmall = Font.system(size: 36)
    static let headlineSmall = Font.system(size: 24)
    static let titleLarge = Font.system(size: 22)
    static let titleMedium = Font.system(size: 16, weight: .semibold)
    static let titleSmall = Font.system(size: 14, weight: .semibold)
    static let bodyLarge = Font.system(size: 15)
    static let bodyMedium = Font.system(size: 13)
    static let bodySmall = Font.system(size: 12)
    static let labelLarge = Font.system(size: 14, weight: .medium)
    static let labelMedium = Font.system(size: 12, weight: .medium)
}

/** Скругления Material 3. */
enum M3Shape {
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let extraSmall: CGFloat = 4
}

// MARK: - Карточка

struct MCard<Content: View>: View {
    enum Style {
        case filled
        case elevated
        case outlined
    }

    var style = Style.filled
    @ViewBuilder let content: () -> Content
    @Environment(\.m3) private var m3

    var body: some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: M3Shape.medium, style: .continuous).fill(Color(fill)))
            .overlay(
                RoundedRectangle(cornerRadius: M3Shape.medium, style: .continuous)
                    .strokeBorder(Color(m3.outlineVariant), lineWidth: style == .outlined ? 1 : 0)
            )
            .shadow(color: .black.opacity(style == .elevated ? 0.15 : 0), radius: 2, y: 1)
    }

    private var fill: Rgb {
        switch style {
        case .filled: return m3.surfaceContainerHighest
        case .elevated: return m3.surfaceContainerLow
        case .outlined: return m3.surface
        }
    }
}

/** Заголовок карточки: значок, название и, справа, что-то короткое — статус или кнопка. */
struct CardHeader<Trailing: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.m3) private var m3

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage).foregroundStyle(Color(m3.primary))
            Text(title).font(M3Font.titleMedium).foregroundStyle(Color(m3.onSurface))
            Spacer(minLength: 8)
            trailing()
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(title: String, systemImage: String) {
        self.init(title: title, systemImage: systemImage) { EmptyView() }
    }
}

// MARK: - Кнопки

struct M3ButtonStyle: ButtonStyle {
    enum Kind {
        case filled
        case tonal
        case outlined
        case text
    }

    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        M3ButtonBody(configuration: configuration, kind: kind)
    }
}

private struct M3ButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: M3ButtonStyle.Kind
    @Environment(\.m3) private var m3
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(M3Font.labelLarge)
            .lineLimit(1)
            .padding(.horizontal, kind == .text ? 12 : 20)
            .frame(minHeight: 36)
            .foregroundStyle(Color(foreground).opacity(isEnabled ? 1 : 0.38))
            .background(Capsule().fill(Color(background).opacity(backgroundOpacity)))
            .overlay(Capsule().strokeBorder(Color(m3.outline).opacity(kind == .outlined ? (isEnabled ? 1 : 0.12) : 0)))
            // Нажатие — полупрозрачный слой цвета текста, как state layer в Material
            .overlay(Capsule().fill(Color(foreground).opacity(configuration.isPressed ? 0.12 : 0)))
            .contentShape(Capsule())
    }

    private var foreground: Rgb {
        guard isEnabled else { return m3.onSurface }
        switch kind {
        case .filled: return m3.onPrimary
        case .tonal: return m3.onSecondaryContainer
        case .outlined, .text: return m3.primary
        }
    }

    private var background: Rgb {
        switch kind {
        case .filled: return isEnabled ? m3.primary : m3.onSurface
        case .tonal: return isEnabled ? m3.secondaryContainer : m3.onSurface
        case .outlined, .text: return m3.surface
        }
    }

    private var backgroundOpacity: Double {
        switch kind {
        case .filled, .tonal: return isEnabled ? 1 : 0.12
        case .outlined, .text: return 0
        }
    }
}

extension ButtonStyle where Self == M3ButtonStyle {
    static var filled: M3ButtonStyle { M3ButtonStyle(kind: .filled) }
    static var tonal: M3ButtonStyle { M3ButtonStyle(kind: .tonal) }
    static var outlined: M3ButtonStyle { M3ButtonStyle(kind: .outlined) }
    static var textOnly: M3ButtonStyle { M3ButtonStyle(kind: .text) }
}

// MARK: - Чип

/** Чип Material 3: фильтр (выбран — тональная подложка с галочкой) или просто метка. */
struct MChip: View {
    let text: String
    var systemImage: String?
    var isSelected = false
    var action: (() -> Void)?
    @Environment(\.m3) private var m3

    var body: some View {
        let label = HStack(spacing: 6) {
            if isSelected {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
            } else if let systemImage {
                Image(systemName: systemImage).font(.system(size: 11))
            }
            Text(text).font(M3Font.labelMedium).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .foregroundStyle(Color(isSelected ? m3.onSecondaryContainer : m3.onSurfaceVariant))
        .background(RoundedRectangle(cornerRadius: M3Shape.small).fill(Color(isSelected ? m3.secondaryContainer : m3.surface).opacity(isSelected ? 1 : 0)))
        .overlay(RoundedRectangle(cornerRadius: M3Shape.small).strokeBorder(Color(m3.outlineVariant), lineWidth: isSelected ? 0 : 1))
        .contentShape(RoundedRectangle(cornerRadius: M3Shape.small))

        if let action {
            Button(action: action) { label }.buttonStyle(.plain)
        } else {
            label
        }
    }
}

// MARK: - Баннер

/** Что-то требует человека: токен не принят, почта ждёт входа. */
struct MBanner: View {
    enum Tone {
        case error
        case info
    }

    let systemImage: String
    let text: String
    var tone = Tone.info
    var actionTitle: String?
    var action: (() -> Void)?
    @Environment(\.m3) private var m3

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).font(.system(size: 18))
            Text(text).font(M3Font.bodyMedium).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.textOnly)
            }
        }
        .foregroundStyle(Color(tone == .error ? m3.onErrorContainer : m3.onSecondaryContainer))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: M3Shape.medium).fill(Color(tone == .error ? m3.errorContainer : m3.secondaryContainer)))
    }
}

// MARK: - Поле ввода

/** Поле Material 3 «outlined»: подпись сверху, рамка, при фокусе — цвет primary. Внутри — обычное поле macOS. */
struct MTextField: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var isSecure = false
    var caption: String?
    @FocusState private var isFocused: Bool
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(M3Font.labelMedium)
                .foregroundStyle(Color(isFocused ? m3.primary : m3.onSurfaceVariant))
            Group {
                if isSecure {
                    SecureField("", text: $text, prompt: Text(prompt))
                } else {
                    TextField("", text: $text, prompt: Text(prompt))
                }
            }
            .textFieldStyle(.plain)
            .font(M3Font.bodyLarge)
            .focused($isFocused)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: M3Shape.extraSmall).fill(Color(m3.surface)))
            .overlay(
                RoundedRectangle(cornerRadius: M3Shape.extraSmall)
                    .strokeBorder(Color(isFocused ? m3.primary : m3.outline), lineWidth: isFocused ? 2 : 1)
            )
            if let caption {
                Text(caption).font(M3Font.bodySmall).foregroundStyle(Color(m3.onSurfaceVariant))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Мелочи

struct StatusDot: View {
    let color: Rgb

    var body: some View {
        Circle().fill(Color(color)).frame(width: 8, height: 8)
    }
}

/** Полоса заполнения: лимиты Claude, контекст. */
struct LinearGauge: View {
    let fraction: Double
    let color: Rgb
    @Environment(\.m3) private var m3

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(m3.surfaceContainerHighest))
                Capsule().fill(Color(color)).frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 6)
    }
}

/** Заголовок раздела окна. */
struct ScreenHeader: View {
    let title: String
    var subtitle: String?
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(M3Font.headlineSmall).foregroundStyle(Color(m3.onSurface))
            if let subtitle {
                Text(subtitle).font(M3Font.bodyMedium).foregroundStyle(Color(m3.onSurfaceVariant))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/** Подпись и значение в строку — как LabeledContent, но в цветах схемы. */
struct InfoRow: View {
    let label: String
    let value: String
    @Environment(\.m3) private var m3

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(M3Font.bodyMedium).foregroundStyle(Color(m3.onSurfaceVariant))
            Spacer(minLength: 12)
            Text(value).font(M3Font.bodyMedium).foregroundStyle(Color(m3.onSurface)).multilineTextAlignment(.trailing)
        }
    }
}

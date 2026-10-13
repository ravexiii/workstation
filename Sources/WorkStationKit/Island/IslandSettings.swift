import Foundation

/** На каком экране остров. */
public enum IslandDisplay: String, Codable, CaseIterable, Sendable {
    /** С вырезом, а нет его (крышка закрыта) — со строкой меню. */
    case notch
    case menuBar
    /** Там, где курсор: переезжает, пока остров не раскрыт. */
    case pointer
}

/** Остров у выреза — в island.json рядом с остальными настройками. */
public struct IslandSettings: Codable, Equatable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case display
        case alerts
    }

    public let isEnabled: Bool
    public let display: IslandDisplay
    /** По каким событиям остров раскрывается сам. */
    public let alerts: Set<IslandAlertKind>

    public static let standard = IslandSettings(isEnabled: true, display: .notch)

    public init(isEnabled: Bool, display: IslandDisplay, alerts: Set<IslandAlertKind> = Set(IslandAlertKind.allCases)) {
        self.isEnabled = isEnabled
        self.display = display
        self.alerts = alerts
    }

    /** Файл правят и руками: незнакомое значение — по умолчанию, а не потеря остальных настроек. */
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? Self.standard.isEnabled
        display = (try? container.decodeIfPresent(IslandDisplay.self, forKey: .display)) ?? Self.standard.display
        let names = (try? container.decodeIfPresent([String].self, forKey: .alerts)) ?? nil
        alerts = names.map { Set($0.compactMap(IslandAlertKind.init(rawValue:))) } ?? Self.standard.alerts
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(display, forKey: .display)
        // Порядок — как в настройках: файл читают и глазами
        try container.encode(IslandAlertKind.allCases.filter(alerts.contains).map(\.rawValue), forKey: .alerts)
    }

    public func with(isEnabled: Bool) -> IslandSettings { IslandSettings(isEnabled: isEnabled, display: display, alerts: alerts) }

    public func with(display: IslandDisplay) -> IslandSettings { IslandSettings(isEnabled: isEnabled, display: display, alerts: alerts) }

    public func with(alert kind: IslandAlertKind, isOn: Bool) -> IslandSettings {
        IslandSettings(isEnabled: isEnabled, display: display, alerts: isOn ? alerts.union([kind]) : alerts.subtracting([kind]))
    }
}

/** Нет файла или он испорчен — остров у выреза. */
public func loadIslandSettings(paths: AppPaths) -> IslandSettings {
    guard let data = readSmallFile(paths.islandSettingsFile),
          let settings = try? JSONDecoder().decode(IslandSettings.self, from: data) else { return .standard }
    return settings
}

public func saveIslandSettings(_ settings: IslandSettings, paths: AppPaths) throws {
    try writeSettings(settings, to: paths.islandSettingsFile, paths: paths)
}

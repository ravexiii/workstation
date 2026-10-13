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
    }

    public let isEnabled: Bool
    public let display: IslandDisplay

    public static let standard = IslandSettings(isEnabled: true, display: .notch)

    public init(isEnabled: Bool, display: IslandDisplay) {
        self.isEnabled = isEnabled
        self.display = display
    }

    /** Файл правят и руками: незнакомое значение — по умолчанию, а не потеря остальных настроек. */
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? Self.standard.isEnabled
        display = (try? container.decodeIfPresent(IslandDisplay.self, forKey: .display)) ?? Self.standard.display
    }

    public func with(isEnabled: Bool) -> IslandSettings { IslandSettings(isEnabled: isEnabled, display: display) }

    public func with(display: IslandDisplay) -> IslandSettings { IslandSettings(isEnabled: isEnabled, display: display) }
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
